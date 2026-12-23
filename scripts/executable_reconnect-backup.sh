#!/usr/bin/env bash
#
# Reconnect a freshly installed host to its backup on the NAS, and restore
# /home from it. The NixOS side is zfs-backup.nix.
#
# A reinstall leaves two things no rebuild can fix:
#   - syncoid has a new SSH key, which the NAS doesn't accept yet. The old key
#     isn't in the backup (only /home is), and couldn't be fetched without a
#     key the NAS accepts anyway, so the new one gets authorized by hand once.
#     Everything after that uses it.
#   - the new /home shares no snapshots with the backup, so syncoid refuses to
#     touch it. The old backup has to be moved aside before a new one starts.
#
# Nothing on the NAS is deleted except this host's old line in
# authorized_keys; the old backup is renamed, never destroyed. Safe to run
# again: on a host whose backup is still connected it changes nothing.

set -euo pipefail

if ! { [ -f /etc/os-release ] && grep -q '^ID=nixos' /etc/os-release; }; then
  echo "This script can only be run on NixOS." >&2
  exit 1
fi

if [ "$(id -u)" -eq 0 ]; then
  echo "Don't run as root; sudo is invoked as needed." >&2
  exit 1
fi

CHECK=false
case "${1:-}" in
  "") ;;
  --check) CHECK=true ;;
  *)
    cat >&2 <<'USAGE'
Usage: reconnect-backup.sh [--check]

  --check   Report whether this host is connected to its backup; change nothing
USAGE
    exit 1
    ;;
esac

HOST=$(hostname)
FLAKE="$HOME/.dotfiles/nixos"
SOURCE="zroot/home"
KEY="/var/lib/syncoid/id_ed25519"
LABEL="syncoid@$HOST"
UNIT="syncoid-zroot-home"

info() { gum log --level info  "$@"; }
warn() { gum log --level warn  "$@"; }
die()  { gum log --level error "$@"; exit 1; }

#region Checks

# user@host:dataset, from the same option syncoid's command line is built from.
info "Reading the backup target from the NixOS config..."
TARGET=$(nix --extra-experimental-features "nix-command flakes" eval --raw \
  "$FLAKE#nixosConfigurations.$HOST.config.services.syncoid.commands.\"$SOURCE\".target") \
  || die "Couldn't read the backup target for $HOST from $FLAKE."
REMOTE="${TARGET%%:*}"
DATASET="${TARGET#*:}"
NAS="${REMOTE#*@}"

sudo test -f "$KEY" \
  || die "No key at $KEY yet. Run 'update' first; the rebuild creates it."
PUBKEY=$(sudo cat "$KEY.pub")
KEY_BLOB=$(awk '{print $2}' <<<"$PUBKEY")

if systemctl is-active --quiet "$UNIT.service"; then
  info "A backup is running right now, so this host is already connected."
  exit 0
fi

timeout 5 bash -c "echo > /dev/tcp/$NAS/22" 2>/dev/null \
  || die "$NAS isn't reachable. Connect to the home network and try again."

SSH_OPTS=(-i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10)
# -n: a command run in a loop or pipeline must not eat this script's stdin.
nas() { sudo ssh -n "${SSH_OPTS[@]}" "$REMOTE" "$@"; }

#endregion

#region Authorize the key

if ! nas true 2>/dev/null; then
  $CHECK && die "$NAS doesn't accept this host's syncoid key."

  gum style --border double --border-foreground 39 --padding "1 4" --margin "1 0" \
    "$NAS doesn't know this install's key yet." \
    "" \
    "In the Unraid UI: Users > root > SSH authorized keys." \
    "Add the line below on a line of its own, then Apply." \
    "Keep the lines that are already there."
  # Printed bare, so it can be copied without the border or line wrapping.
  printf '%s\n\n' "$PUBKEY"

  until nas true 2>/dev/null; do
    gum confirm "Added it?" --affirmative "Test it" --negative "Quit" || exit 1
    nas true || warn "$NAS still refuses the key."
  done
fi
info "$NAS accepts this host's key."

#endregion

#region Compare snapshots

# syncoid can continue a backup only from a snapshot (or a bookmark of one)
# that both sides have. Names can coincide between installs; guids can't.
LOCAL_GUIDS=$(sudo zfs list -H -d 1 -t snapshot,bookmark -o guid "$SOURCE")

STATE=new
SNAPSHOTS=""
if DATASETS=$(nas "zfs list -H -o name -r '${DATASET%/*}'"); then
  if grep -qxF "$DATASET" <<<"$DATASETS"; then
    SNAPSHOTS=$(nas "zfs list -H -p -d 1 -t snapshot -s creation -o guid,creation '$DATASET'")
    if [[ -z "$SNAPSHOTS" ]]; then
      STATE=incomplete
    elif grep -qxFf <(printf '%s\n' "${LOCAL_GUIDS:-none}") <(cut -f1 <<<"$SNAPSHOTS"); then
      STATE=connected
    else
      STATE=old
    fi
  fi
else
  die "${DATASET%/*} doesn't exist on $NAS. Create it first; see zfs-backup.nix."
fi

case "$STATE" in
  connected)  info "The backup on $NAS belongs to this install. Nothing to do." ;;
  incomplete) info "The first backup to $NAS hasn't finished. It resumes on the next run." ;;
  new)        info "$NAS has no backup of $HOST yet." ;;
  old)
    LATEST=$(tail -n1 <<<"$SNAPSHOTS" | cut -f2)
    info "$NAS has a backup from a previous install, last updated $(date -d "@$LATEST" '+%F %H:%M')."
    ;;
esac
if $CHECK || [[ "$STATE" == connected || "$STATE" == incomplete ]]; then
  exit 0
fi

#endregion

#region Restore

# No runs while /home is half restored or the old backup is being moved.
sudo systemctl stop "$UNIT.timer"
trap 'sudo systemctl start "$UNIT.timer"' EXIT

RESTORED=false
if [[ "$STATE" == old ]]; then
  if gum confirm "Restore $HOME from it? Close your apps first. Files that exist in both are overwritten."; then
    MOUNT=$(nas "zfs get -H -o value mountpoint '$DATASET'")
    nas "test -d '$MOUNT/$USER'" || die "$MOUNT/$USER isn't there on $NAS. Is $DATASET mounted?"

    # Not .dotfiles: the fresh clone has this install's files from /etc/nixos.
    # As root because only root can read the key; -a keeps the ownership.
    sudo rsync -aH --numeric-ids --info=progress2 \
      --exclude=/.dotfiles --exclude=/.cache \
      -e "ssh ${SSH_OPTS[*]}" \
      "$REMOTE:$MOUNT/$USER/" "$HOME/" \
      || die "The restore didn't finish. The old backup is untouched; run this again to continue."
    RESTORED=true
    info "Restored $HOME."
  fi

  ASIDE="$DATASET-$(date +%Y%m%d-%H%M%S)"
  gum confirm "Move the old backup aside, to $ASIDE, so new backups can start?" \
    || die "Left the old backup in place. Backups can't run until it's moved."
  nas "zfs rename '$DATASET' '$ASIDE'"
  info "The old backup is now $ASIDE."
fi

#endregion

#region Drop the previous install's key

# The label is only a comment, so match the whole field, and keep the key in
# use. Written to a new file first and checked: a bad write to this file would
# lock every host out of the NAS.
AUTH=/root/.ssh/authorized_keys
OLD_KEYS=$(nas "awk -v l='$LABEL' -v k='$KEY_BLOB' '\$NF == l && \$2 != k' $AUTH" | grep -c . || true)
if (( OLD_KEYS > 0 )) \
  && gum confirm "Remove the previous install's $LABEL key from $NAS?"; then
  nas "set -e; umask 077
    awk -v l='$LABEL' -v k='$KEY_BLOB' '!(\$NF == l && \$2 != k)' $AUTH > $AUTH.new
    grep -qF '$KEY_BLOB' $AUTH.new
    mv $AUTH.new $AUTH"
  info "Removed the old key."
fi

#endregion

if $RESTORED; then
  info "The first new backup starts at the next quarter past."
  if [[ "$STATE" == old ]]; then
    info "Once you're sure nothing is missing, on $NAS: zfs destroy -r $ASIDE"
  fi
  if gum confirm "Reboot now, so everything picks up the restored files?"; then
    sudo systemctl reboot
  fi
else
  sudo systemctl start "$UNIT.service"
  info "Started a backup. Watch it with: journalctl -fu $UNIT"
fi
