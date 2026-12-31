#!/usr/bin/env bash
#
# Reconnect a freshly installed host to its backup on the NAS, and restore SSH
# keys, other saved logins and Claude's sessions from it. The NixOS side is
# zfs-backup.nix.
#
# A reinstall leaves two things no rebuild can fix:
#   - syncoid has a new SSH key, which the NAS doesn't accept yet. The old key
#     isn't in the backup (only /home is), and couldn't be fetched without a
#     key the NAS accepts anyway, so the new one gets authorized by hand once.
#     Everything after that uses it.
#   - the new /home shares no snapshots with the backup, so syncoid refuses to
#     touch it. The old backup has to be moved aside before a new one starts.
#
# The rest of the home directory is left to restore by hand, from the old
# backup; the script prints how. Nothing on the NAS is deleted: the old backup
# is renamed, never destroyed. Safe to run again: on a host whose backup is
# still connected it changes nothing.
#
# --from is for a new machine next to an old one: it copies keys, connections
# and Claude Code sessions from another host's backup. This host's keyring and
# app logins stay as they are, and neither host's backup is changed.

set -euo pipefail

if ! { [ -f /etc/os-release ] && grep -q '^ID=nixos' /etc/os-release; }; then
  echo "This script can only be run on NixOS." >&2
  exit 1
fi

if [ "$(id -u)" -eq 0 ]; then
  echo "Don't run as root; sudo is invoked as needed." >&2
  exit 1
fi

usage() {
  cat >&2 <<'USAGE'
Usage: reconnect-backup.sh [--check | --from <host>]

  --check         Report whether this host is connected to its backup; change nothing
  --from <host>   Only copy SSH and GPG keys, Remmina, Moonlight and Claude Code
                  sessions, from another host's backup, which is left as it is
USAGE
  exit 1
}

CHECK=false
FROM=""
case "${1:-}" in
  "") ;;
  --check) CHECK=true ;;
  --from) FROM="${2:-}"; [[ -n "$FROM" ]] || usage ;;
  *) usage ;;
esac

HOST=$(hostname)
FLAKE="$HOME/.dotfiles/nixos"
[[ "$FROM" != "$HOST" ]] || { echo "That's this host; leave --from out." >&2; exit 1; }
SOURCE="zroot/home"
KEY="/var/lib/syncoid/id_ed25519"
UNIT="syncoid-zroot-home"

# Restored without asking, whichever of them the backup has: fairly small, and
# no rebuild or chezmoi apply can recreate them. The keyrings also hold the keys
# browsers and Electron apps encrypt their logins with, so a profile copied
# back by hand later still opens.
RESTORE=(
  .ssh
  .gnupg
  .local/share/keyrings     # gnome-keyring
  .local/share/kwalletd     # KWallet, on the HTPCs
  .config/sunshine          # web UI login, certificate, paired clients
  ".config/Moonlight Game Streaming Project"
  .config/remmina           # the key its saved passwords are encrypted with
  .local/share/remmina      # saved connections
  .claude                   # Claude Code transcripts, memory, settings
  .claude.json
  .config/Claude            # Claude Desktop: login, Code and Cowork sessions
)

# Left out of the above: logs, caches, what Claude downloads again by itself
# (its VM image and Claude Code binaries), and the lock of the copy of Claude
# that was running when the backup was made.
EXCLUDE=(
  'sunshine.log*'
  /.config/Claude/vm_bundles
  /.config/Claude/claude-code
  /.config/Claude/claude-code-vm
  '/.config/Claude/Singleton*'
  '/.config/Claude/**Cache/'
)

# What --from takes instead. Not the keyrings: they would replace the keys this
# host's browser and apps already encrypted their logins with. Nor Claude's
# login and settings, which can't be read without that host's keyring.
RESTORE_FROM=(
  .ssh
  .gnupg
  ".config/Moonlight Game Streaming Project"
  .config/remmina
  .local/share/remmina
)

# Added to this host's own by --from. Each session is files with a unique name,
# so two hosts' can share a folder, unlike the databases next to them.
SESSIONS=(
  .claude/projects                      # transcripts and memory
  .claude/file-history                  # what rewinding a session restores
  .config/Claude/claude-code-sessions   # Claude Desktop's list of them
)

# gum confirm cuts off a question wider than the terminal, so keep those short and
# put the details in an info line, which wraps.
info() { gum log --level info  "$@"; }
warn() { gum log --level warn  "$@"; }
die()  { gum log --level error "$@"; exit 1; }

#region Checks

# user@host:dataset, from the same option syncoid's command line is built from.
info "Reading the backup target from the NixOS config..."
TARGET=$(nix --extra-experimental-features "nix-command flakes" eval --raw \
  "$FLAKE#nixosConfigurations.${FROM:-$HOST}.config.services.syncoid.commands.\"$SOURCE\".target") \
  || die "Couldn't read the backup target for ${FROM:-$HOST} from $FLAKE."
REMOTE="${TARGET%%:*}"
DATASET="${TARGET#*:}"
NAS="${REMOTE#*@}"

sudo test -f "$KEY" \
  || die "No key at $KEY yet. Run 'update' first; the rebuild creates it."
PUBKEY=$(sudo cat "$KEY.pub")

if [[ -z "$FROM" ]] && systemctl is-active --quiet "$UNIT.service"; then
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

#region Restoring

mountpoint_of() { nas "zfs get -H -o value mountpoint '$1'"; }

# Prints which of the given paths a home directory on the NAS has: rsync fails
# on a source that doesn't exist, and no host has all of them.
in_backup() {
  local from_home="$1"
  shift
  nas "cd '$from_home' && ls -d -- $(printf '%q ' "$@") 2>/dev/null"
}

# It would go on writing to its files while they're replaced.
require_claude_closed() {
  if pgrep -u "$USER" -f lib/claude-desktop/ >/dev/null; then
    die "Claude Desktop is open. Quit it, from the tray too, and run this again."
  fi
}

# Copies everything in RESTORE from a home directory on the NAS.
restore_logins() {
  local from_home="$1"

  mapfile -t FOUND < <(in_backup "$from_home" "${RESTORE[@]}")
  if (( ${#FOUND[@]} > 0 )); then
    if [[ " ${FOUND[*]} " == *" .config/Claude "* ]]; then
      require_claude_closed
    fi

    # "/./" with -R: keep the path from there on, so .config/x lands in .config.
    SOURCES=("${FOUND[@]/#/$REMOTE:$from_home/./}")
    REPLACED="$HOME/replaced-by-restore-$(date +%Y%m%d-%H%M%S)"

    # As root because only root can read the key; -a keeps the ownership.
    # --delete makes each folder what it was in the backup: Claude's databases
    # are sets of files that break if two installs' are mixed. It only reaches
    # inside the folders listed, and whatever this install already had there is
    # moved to $REPLACED, not lost. -c because some of those files always have
    # the same size, so size and time alone could take two for the same.
    sudo rsync -aHRsc --numeric-ids --info=progress2 \
      --delete --backup --backup-dir="$REPLACED" \
      "${EXCLUDE[@]/#/--exclude=}" -e "ssh ${SSH_OPTS[*]}" \
      "${SOURCES[@]}" "$HOME/" \
      || die "The restore didn't finish. The backup is untouched; run this again."
    info "Restored from the backup:"
    printf '  ~/%s\n' "${FOUND[@]}"
    if [[ -d "$REPLACED" ]]; then
      sudo chown -R "$USER:" "$REPLACED"
      info "The files they replaced are in $REPLACED."
    fi
  else
    warn "The backup has none of the files this restores."
  fi
}

# Adds the Claude Code sessions from a home directory on the NAS to this host's.
add_sessions() {
  local from_home="$1" found
  mapfile -t found < <(in_backup "$from_home" "${SESSIONS[@]}")
  if (( ${#found[@]} == 0 )); then
    warn "The backup has no Claude Code sessions."
    return
  fi

  # --ignore-existing: whatever is already here wins, and nothing is deleted.
  # Of Claude Desktop's folder only the sessions themselves: the scheduled tasks
  # next to them would run on both hosts.
  local list=/.config/Claude/claude-code-sessions
  sudo rsync -aHRs --numeric-ids --info=progress2 --ignore-existing \
    --include="$list/**/" --include="$list/**/local_*.json" --exclude="$list/**" \
    -e "ssh ${SSH_OPTS[*]}" "${found[@]/#/$REMOTE:$from_home/./}" "$HOME/" \
    || die "Not all sessions were copied. The backup is untouched; run this again."
  info "Added the backup's Claude Code sessions to this host's."
}

#endregion

#region From another host

if [[ -n "$FROM" ]]; then
  # A snapshot rather than the live copy: that host's next backup could change
  # the files halfway through.
  LATEST=$(nas "zfs list -H -p -d 1 -t snapshot -S creation -o name,creation '$DATASET'" | head -n1) || true
  [[ -n "$LATEST" ]] || die "$NAS has no backup of $FROM."
  FROM_HOME="$(mountpoint_of "$DATASET")/.zfs/snapshot/$(cut -f1 <<<"${LATEST#*@}")/$USER"
  nas "test -d '$FROM_HOME'" || die "$FROM_HOME isn't there on $NAS. Is $DATASET mounted?"
  info "$FROM was last backed up $(date -d "@$(cut -f2 <<<"$LATEST")" '+%F %H:%M')."

  require_claude_closed

  RESTORE=("${RESTORE_FROM[@]}")
  # Moonlight tells PCs apart by an ID kept with Sunshine's pairings.
  info "If $HOST and $FROM both stay in use, Sunshine's pairings are left out: Moonlight would take the two for one PC."
  if gum confirm "Does $HOST replace $FROM?" \
    --affirmative "Replaces it" --negative "Both stay in use"; then
    RESTORE+=(.config/sunshine)
  fi

  info "This replaces this host's SSH and GPG keys, Remmina and Moonlight with $FROM's, and adds its Claude Code sessions."
  info "What's replaced is kept in a folder in your home."
  gum confirm "Copy them from $FROM?" || exit 1
  restore_logins "$FROM_HOME"
  add_sessions "$FROM_HOME"
  info "Log out and back in, so everything picks up the restored files."
  info "Remmina asks for each connection's password once if $FROM kept them in its keyring."
  exit 0
fi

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

# No runs while the old backup is being read and moved.
sudo systemctl stop "$UNIT.timer"
trap 'sudo systemctl start "$UNIT.timer"' EXIT

if [[ "$STATE" == old ]]; then
  OLD_HOME="$(mountpoint_of "$DATASET")/$USER"
  nas "test -d '$OLD_HOME'" || die "$OLD_HOME isn't there on $NAS. Is $DATASET mounted?"

  restore_logins "$OLD_HOME"

  ASIDE="$DATASET-$(date +%Y%m%d-%H%M%S)"
  info "New backups can't start until the old one is moved aside, to $ASIDE."
  gum confirm "Move the old backup aside?" \
    || die "Left the old backup in place. Backups can't run until it's moved."
  nas "zfs rename '$DATASET' '$ASIDE'"
  OLD_HOME="$(mountpoint_of "$ASIDE")/$USER"
fi

#endregion

sudo systemctl start "$UNIT.service"
info "Started a backup. Watch it with: journalctl -fu $UNIT"

if [[ "$STATE" == old ]]; then
  info "Log out and back in, so everything picks up the restored files."
  info "The rest of your old files are on $NAS, in $OLD_HOME. To copy a folder back:"
  printf '\n  sudo rsync -aH --info=progress2 -e "ssh -i %s" %s:%s/Documents ~/\n\n' \
    "$KEY" "$REMOTE" "$OLD_HOME"
fi
