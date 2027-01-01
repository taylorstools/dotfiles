#!/usr/bin/env bash
#
# Set up, check or repair TPM2 + PIN unlock for this host's LUKS root, with a
# recovery key as the fallback. On an HTPC the PIN is itself the fallback, for
# when Clevis can't unlock; Clevis's own keyslot is left alone here.
#
# The NixOS side (modules/components/luks-tpm-pin.nix) is in the repo and builds
# on every install. What no rebuild can produce is the per-install state this
# script makes: the keyslots live in the LUKS header. Until it has run, the
# initrd asks for the install passphrase.
#
# It takes two runs with a reboot between them:
#
#   --enable   adds a recovery key and the TPM keyslot. The install passphrase
#              still opens the disk, so nothing is protected by the TPM yet: a
#              short passphrase can be guessed offline, no TPM needed.
#   --finish   removes the install passphrase, once the PIN has opened the
#              disk at a real boot and the recovery key has been typed in.
#
# The TPM keyslot is bound to PCR 7 when Secure Boot is on, and to no PCRs when
# it is off, where PCR 7 would prove nothing. --reenroll makes it again: after
# Secure Boot is turned on, the TPM is cleared or the board is replaced.
#
# Unlike luks-clevis-autounlock.sh this never backs up the header. A backup
# made before --finish would keep the install passphrase working forever.

set -euo pipefail

if ! { [ -f /etc/os-release ] && grep -q '^ID=nixos' /etc/os-release; }; then
  echo "This script can only be run on NixOS." >&2
  exit 1
fi

if [ "$(id -u)" -eq 0 ]; then
  echo "Don't run as root; sudo is invoked as needed." >&2
  exit 1
fi

# In case one of these leaves the system profile; re-exec under nix-shell once.
if [[ -z "${LTP_NIX_SHELL:-}" ]] \
  && ! { command -v cryptsetup && command -v jq && command -v gum; } >/dev/null 2>&1; then
  export LTP_NIX_SHELL=1
  exec nix-shell -p cryptsetup jq gum --run "$(printf '%q ' "$0" "$@")"
fi

#region Arguments

ACTION=""
DEVICE=""
NOREBUILD=false
MIN_PIN_LENGTH=4

usage() {
  cat >&2 <<'USAGE'
Usage: luks-tpm-pin.sh [options]

  --enable          Add a recovery key and a TPM2 + PIN keyslot, then rebuild.
                    Keeps what is already there and works. Reboot afterwards.
  --finish          Remove the install passphrase. Only after a boot that was
                    unlocked with the PIN. Cannot be undone.
  --reenroll        Replace the TPM2 keyslot, with a new PIN, after turning
                    Secure Boot on, clearing the TPM or replacing the board
  --new-recovery-key
                    Replace the recovery key, and offer to save the new one.
                    The old one is only removed once the new one is confirmed.
  --status          Report what is enrolled; change nothing
  --device <path>   LUKS device (skips the interactive chooser)
  --norebuild       Do not nixos-rebuild at the end of --enable
  --help            Show this

With no action flag, reports status.
USAGE
  exit "${1:-1}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --enable)    ACTION="enable"; shift ;;
    --finish)    ACTION="finish"; shift ;;
    --reenroll)  ACTION="reenroll"; shift ;;
    --new-recovery-key) ACTION="new-recovery-key"; shift ;;
    --status)    ACTION="status"; shift ;;
    --device)    [[ $# -ge 2 ]] || usage; DEVICE="$2"; shift 2 ;;
    --norebuild) NOREBUILD=true; shift ;;
    --help|-h)   usage 0 ;;
    *) echo "Unknown argument: $1" >&2; usage ;;
  esac
done

HOST="$(hostname)"
FLAKE="$HOME/.dotfiles/nixos"
BACKUP_DIR="$HOME/luks-header-backups"
# The boot the TPM keyslot was last made in, so that --finish can tell the
# unlock it sees in the journal was done with this keyslot and not an older one.
MARKER="/var/lib/luks-tpm-pin/enrolled-boot-id"
NIX=(nix --extra-experimental-features "nix-command flakes")

# The recovery key, for as long as systemd-cryptenroll needs it in a file. On
# a tmpfs, and removed on any exit.
KEY_FILE=""
# Where the user had the recovery key saved, if they did.
SAVED_FILE=""
cleanup() {
  [[ -z "$KEY_FILE" ]] || rm -f "$KEY_FILE"
}
trap cleanup EXIT

#endregion

#region Helpers

info()  { gum log --level info  "$@"; }
warn()  { gum log --level warn  "$@"; }
error() { gum log --level error "$@"; }

# One byte of an EFI global variable's payload (the first 4 bytes are its
# attributes), or nothing if the variable is absent.
efivar_byte() {
  local f="/sys/firmware/efi/efivars/$1-8be4df61-93ca-11d2-aa0d-00e098032b8c"
  [[ -r "$f" ]] || return 0
  od -An -t u1 -j4 -N1 "$f" | tr -d ' '
}

secure_boot_ready() {
  [[ "$(efivar_byte SecureBoot)" == 1 && "$(efivar_byte SetupMode)" == 0 ]]
}

# The PCRs a new TPM keyslot should be bound to.
wanted_pcrs() {
  if secure_boot_ready; then echo "7"; fi
}

choose_device() {
  [[ -n "$DEVICE" ]] && { echo "$DEVICE"; return; }

  local -a devices
  mapfile -t devices < <(
    sudo lsblk -o PATH,FSTYPE,SIZE | awk '$2 == "crypto_LUKS" { print $1 " (" $3 ")" }'
  )

  if [[ ${#devices[@]} -eq 0 ]]; then
    error "No LUKS partitions found."
    exit 1
  fi

  # Exactly one candidate is the normal case; do not make it a question.
  if [[ ${#devices[@]} -eq 1 ]]; then
    awk '{print $1}' <<<"${devices[0]}"
    return
  fi

  local selected
  selected=$(printf "%s\n" "${devices[@]}" | gum choose --header "Select a LUKS device:")
  [[ -n "$selected" ]] || { error "No selection made."; exit 1; }
  awk '{print $1}' <<<"$selected"
}

# What the initrd will do, read from the host's NixOS config.
require_config() {
  local opts
  info "Reading $HOST's config from $FLAKE..."
  if ! opts=$("${NIX[@]}" eval --json \
      "$FLAKE#nixosConfigurations.\"$HOST\".config.boot.initrd.luks.devices.cryptroot.crypttabExtraOpts"); then
    error "Could not evaluate nixosConfigurations.$HOST."
    exit 1
  fi
  if ! jq -e 'any(startswith("tpm2-device="))' <<<"$opts" >/dev/null; then
    error "$HOST's config never asks the TPM to unlock, so a PIN would go unused."
    error "Import luks-tpm-pin.nix and set myOptions.luksTpmPin.enable in hosts/$HOST/configuration.nix first."
    exit 1
  fi
}

#endregion

#region LUKS header

HEADER=""
read_header() {
  if ! HEADER=$(sudo cryptsetup luksDump --dump-json-metadata "$DEVICE"); then
    error "Could not read a LUKS2 header from $DEVICE."
    exit 1
  fi
}

# Keyslots claimed by a token of the given type.
token_slots() {
  jq -r --arg type "$1" '
    [.tokens[] | select(.type == $type) | .keyslots[]] | unique | .[]
  ' <<<"$HEADER"
}

# Keyslots no token claims: passphrases, the same way systemd-cryptenroll
# decides what --wipe-slot=password removes.
password_slots() {
  jq -r '
    [.tokens[].keyslots[]] as $claimed | .keyslots | keys - $claimed | .[]
  ' <<<"$HEADER"
}

# TPM keyslots that open the disk without asking for a PIN.
pinless_tpm_slots() {
  jq -r '
    .tokens[] | select(.type == "systemd-tpm2" and .["tpm2-pin"] != true) | .keyslots[]
  ' <<<"$HEADER"
}

# The PCRs the TPM keyslot is bound to, comma-separated; empty for none.
tpm_pcrs() {
  jq -r '
    [.tokens[] | select(.type == "systemd-tpm2") | .["tpm2-pcrs"][]?] | unique | join(",")
  ' <<<"$HEADER"
}

join_slots() { paste -sd, - ; }

has_clevis() { [[ -n "$(token_slots clevis)" ]]; }

#endregion

#region Recovery key

# systemd's recovery keys: eight dash-separated groups of eight modhex letters.
KEY_PATTERN='([cbdefghijklnrtuv]{8}-){7}[cbdefghijklnrtuv]{8}'

# gio, which talks to the same gvfs as Thunar. Not in the system profile, so it
# comes from the flake's own nixpkgs, to match the gvfs that is running.
GIO=""
find_gio() {
  [[ -z "$GIO" ]] || return 0
  GIO=$(command -v gio) && return 0
  GIO=$("${NIX[@]}" build --inputs-from "$FLAKE" --no-link --print-out-paths \
    "nixpkgs#glib.bin")/bin/gio
  [[ -x "$GIO" ]]
}

share_path() {
  "$GIO" info "$1" 2>/dev/null | sed -n 's/^local path: //p'
}

# Turn what was typed for a file or folder into a local path. A share address
# such as smb://tower.lan/taylornas is mounted first, the way Thunar does it.
resolve_path() {
  local place="$1" path
  case "$place" in
    *://*)
      if ! find_gio; then
        error "Could not get gio, which opening $place needs."
        return 1
      fi
      path=$(share_path "$place") || path=""
      if [[ -z "$path" ]]; then
        "$GIO" mount "$place" >&2 || true
        path=$(share_path "$place") || path=""
      fi
      if [[ -z "$path" ]]; then
        error "Could not open $place."
        return 1
      fi
      ;;
    \~)    path="$HOME" ;;
    \~/*)  path="$HOME/${place#\~/}" ;;
    *)     path="$place" ;;
  esac
  printf '%s\n' "$path"
}

# Whether a folder is on this machine: on the encrypted disk, where the key
# would be locked in with what it opens, on that disk's unencrypted /boot, or
# in memory.
on_this_machine() {
  local fstype source disk
  read -r fstype source < <(findmnt -nro FSTYPE,SOURCE -T "$1") || return 0
  case "$fstype" in
    zfs|tmpfs|ramfs|overlay) return 0 ;;
  esac
  disk=$(lsblk -ndo PKNAME "$DEVICE" 2>/dev/null) || disk=""
  [[ -n "$disk" && "$(lsblk -ndo PKNAME "$source" 2>/dev/null)" == "$disk" ]]
}

# Offer to write the key to a file, and read it back to prove it was written.
# Fails if it was not saved.
save_recovery_key() {
  local key="$1" place folder file
  echo
  info "To save it to a file, enter a folder that is not on this machine: a path, or a share such as smb://tower.lan/taylornas"
  while true; do
    read -erp "Folder (empty to skip): " place || return 1
    [[ -n "$place" ]] || return 1
    folder=$(resolve_path "$place") || continue
    if [[ ! -d "$folder" ]]; then
      warn "$place is not a folder."
      continue
    fi
    if on_this_machine "$folder"; then
      warn "$place is on this machine, so the key would be lost along with it. Choose somewhere else."
      continue
    fi

    file="${folder%/}/luks-recovery-key-$HOST-$(date +%Y%m%d-%H%M%S).txt"
    if ! (umask 077; printf 'LUKS recovery key for %s (%s), made %s\n\n%s\n' \
        "$HOST" "$DEVICE" "$(date '+%Y-%m-%d %H:%M')" "$key" > "$file"); then
      warn "Could not write to $place."
      continue
    fi
    if [[ "$(grep -oE "$KEY_PATTERN" "$file")" != "$key" ]]; then
      warn "$file does not read back correctly."
      continue
    fi
    SAVED_FILE="$file"
    return 0
  done
}

# Whether a typed key opens one of the recovery keyslots, or only the slot in
# NEW_SLOT while a key is being replaced. Never the other slots: the point is
# to prove this is the recovery key.
NEW_SLOT=""
recovery_key_opens() {
  local key="$1" slot
  for slot in ${NEW_SLOT:-$(token_slots systemd-recovery)}; do
    if printf '%s' "$key" | sudo cryptsetup open --test-passphrase \
        --disable-external-tokens --key-slot "$slot" --key-file - "$DEVICE" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

accept_recovery_key() {
  info "The recovery key opens $DEVICE."
  if [[ -z "$KEY_FILE" ]]; then
    KEY_FILE=$(mktemp "${XDG_RUNTIME_DIR:?not set}/luks-tpm-pin.XXXXXX")
  fi
  printf '%s' "$1" > "$KEY_FILE"
}

# Ask for the recovery key until it opens the disk, and leave it in KEY_FILE.
# Fails after three wrong ones, or straight away on an empty line.
ask_recovery_key() {
  local key file tries
  # Every sudo prompt out of the way first, so none of them eats the key.
  sudo -v
  for tries in 1 2 3; do
    read -erp "Recovery key with its dashes, or the file it is in (empty to give up): " key || return 1
    [[ -n "$key" ]] || return 1
    if [[ "$key" == */* ]]; then
      if file=$(resolve_path "$key") && [[ -r "$file" && -f "$file" ]]; then
        key=$(grep -m1 -oE "$KEY_PATTERN" "$file") || key=""
      else
        key=""
      fi
      if [[ -z "$key" ]]; then
        warn "No recovery key found there (attempt $tries of 3)."
        continue
      fi
    fi
    key="${key//[[:space:]]/}"
    if recovery_key_opens "$key"; then
      accept_recovery_key "$key"
      return 0
    fi
    warn "That does not open any recovery keyslot (attempt $tries of 3)."
  done
  return 1
}

# Add a recovery key next to whatever is there and confirm it. Fails, with the
# new slot left in NEW_SLOT if there is one, when it was not confirmed.
enroll_recovery_key() {
  local key before
  before=$(token_slots systemd-recovery)
  info "Adding a recovery key. If asked, enter the current LUKS passphrase or recovery key."
  # Only the key itself goes to stdout; the text around it goes to stderr.
  key=$(sudo systemd-cryptenroll --recovery-key "$DEVICE" | tee /dev/tty) || return 1
  read_header
  NEW_SLOT=$(comm -13 <(sort <<<"$before") <(token_slots systemd-recovery | sort))
  if [[ -z "$NEW_SLOT" ]]; then
    error "No new recovery keyslot in the header after enrolling one."
    return 1
  fi

  echo
  warn "Save that key somewhere that is not this machine, such as Bitwarden or on paper."
  warn "It is the only way in if the TPM is cleared or the board is replaced."
  if save_recovery_key "$key"; then
    # Screen and scrollback.
    printf '\033[H\033[2J\033[3J'
    info "Recovery key saved to $SAVED_FILE"
    warn "Anyone who can read that file and has this machine or its disk can open it."
    key=$(grep -m1 -oE "$KEY_PATTERN" "$SAVED_FILE") || key=""
    if ! recovery_key_opens "$key"; then
      error "The key in that file does not open $DEVICE."
      return 1
    fi
    accept_recovery_key "$key"
  else
    read -rp "Press Enter once you have saved it yourself. The screen will be cleared. " _
    # So the key has to come from wherever it was saved.
    printf '\033[H\033[2J\033[3J'

    info "Now type it back from where you saved it."
    ask_recovery_key || return 1
  fi
  NEW_SLOT=""
}

# enroll_recovery_key for --enable, where the passphrase is still there.
require_new_recovery_key() {
  if ! enroll_recovery_key; then
    error "The recovery key was not confirmed, so nothing else was changed."
    error "The current passphrase still works. Run --enable again to try the key again or replace it."
    exit 1
  fi
}

# A confirmed recovery key in KEY_FILE, made now if there is none.
ensure_recovery_key() {
  if [[ -z "$(token_slots systemd-recovery)" ]]; then
    require_new_recovery_key
    return
  fi

  info "A recovery key is already enrolled. Type it in to confirm you still have it."
  ask_recovery_key && return

  # Replacing it takes another way in, and only a passphrase is certain.
  if [[ -z "$(password_slots)" ]]; then
    error "Could not confirm the recovery key, and there is no passphrase to replace it with."
    exit 1
  fi
  gum confirm "Remove the recovery key you can't confirm and make a new one?" || exit 1
  sudo systemd-cryptenroll --wipe-slot=recovery "$DEVICE"
  read_header
  require_new_recovery_key
}

#endregion

#region TPM keyslot

# Ask for a new PIN, twice, into NEWPIN.
ask_new_pin() {
  local again
  while true; do
    read -rsp "New PIN (at least $MIN_PIN_LENGTH characters, letters allowed): " NEWPIN || exit 1
    echo
    if [[ ${#NEWPIN} -lt $MIN_PIN_LENGTH ]]; then
      warn "Too short."
      continue
    fi
    read -rsp "Same PIN again: " again || exit 1
    echo
    [[ "$NEWPIN" == "$again" ]] && return
    warn "They don't match."
  done
}

# Make the TPM keyslot and drop any other one. Needs KEY_FILE. systemd adds
# and test-unseals the new slot before it wipes the old, so a failure part way
# leaves the old one in place.
enroll_tpm() {
  local pcrs
  pcrs=$(wanted_pcrs)
  ask_new_pin
  # Before enrolling, so --finish can't trust an untried PIN if this is cut short.
  sudo install -D -m 0644 /proc/sys/kernel/random/boot_id "$MARKER"
  info "Enrolling the TPM with a PIN, bound to ${pcrs:+PCR }${pcrs:-no PCRs (Secure Boot is off)}..."
  # Through the environment rather than an argument, where ps would show it.
  export NEWPIN
  sudo --preserve-env=NEWPIN systemd-cryptenroll \
    --unlock-key-file="$KEY_FILE" \
    --tpm2-device=auto --tpm2-with-pin=yes --tpm2-pcrs="$pcrs" \
    --wipe-slot=tpm2 "$DEVICE"
  unset NEWPIN

  read_header
  if [[ -z "$(token_slots systemd-tpm2)" || -n "$(pinless_tpm_slots)" ]]; then
    error "The header does not show a TPM2 keyslot with a PIN after enrolling one. Aborting."
    exit 1
  fi
  info "TPM2 + PIN keyslot $(token_slots systemd-tpm2 | join_slots) enrolled."
}

#endregion

#region Status

print_status() {
  local problems=0 tpm recovery password pinless

  tpm=$(token_slots systemd-tpm2 | join_slots)
  recovery=$(token_slots systemd-recovery | join_slots)
  password=$(password_slots | join_slots)
  pinless=$(pinless_tpm_slots | join_slots)

  info "Device:       $DEVICE"

  if [[ -n "$pinless" ]]; then
    warn "TPM:          slot $pinless opens the disk with NO PIN. Run --reenroll."
    problems=1
  elif [[ -n "$tpm" ]]; then
    info "TPM:          slot $tpm, with a PIN, bound to PCRs: $(tpm_pcrs | sed 's/^$/none/')"
    if [[ "$(tpm_pcrs)" != "$(wanted_pcrs)" ]]; then
      if secure_boot_ready; then
        warn "TPM:          Secure Boot is on, but the slot is not bound to PCR 7. Run --reenroll."
      else
        warn "TPM:          the slot is bound to PCRs, but Secure Boot is off. Turn it back on, or run --reenroll."
      fi
      problems=1
    fi
  else
    warn "TPM:          not enrolled. Run --enable."
    problems=1
  fi

  if [[ -n "$recovery" ]]; then
    info "Recovery key: slot $recovery"
  else
    warn "Recovery key: none. Run --enable."
    problems=1
  fi

  if has_clevis; then
    info "Clevis:       slot $(token_slots clevis | join_slots); luks-clevis-autounlock.sh --status tests it"
  fi

  if [[ -z "$password" ]]; then
    info "Passphrase:   none left"
  elif [[ -n "$tpm" && -n "$recovery" ]]; then
    warn "Passphrase:   slot $password still opens the disk without the TPM. Reboot, unlock with the PIN, then run --finish."
    problems=1
  else
    info "Passphrase:   slot $password"
  fi

  [[ "$problems" -eq 0 ]]
}

#endregion

#region Enable

do_enable() {
  require_config

  if [[ -n "$(token_slots systemd-tpm2)" && -z "$(pinless_tpm_slots)" \
        && -n "$(token_slots systemd-recovery)" ]]; then
    info "A recovery key and a TPM2 + PIN keyslot are already enrolled; keeping both."
    info "To replace the recovery key and save the new one, use --new-recovery-key."
  else
    ensure_recovery_key
    if [[ -n "$(token_slots systemd-tpm2)" && -z "$(pinless_tpm_slots)" ]]; then
      info "A TPM2 + PIN keyslot is already enrolled; keeping it."
    else
      enroll_tpm
    fi
  fi

  echo
  if $NOREBUILD; then
    info "Rebuild before rebooting, or the initrd may not ask for the PIN."
  else
    info "Rebuilding system configuration..."
    sudo nixos-rebuild switch --flake "$FLAKE#$HOST"
  fi

  echo
  if [[ -n "$(password_slots)" ]]; then
    warn "Not done yet: the old passphrase still opens the disk without the TPM."
    if has_clevis; then
      info "Clevis unlocks before you can try the PIN, so take the network away for one boot: unplug the cable, or stop Tang."
    fi
    info "Reboot and unlock with the PIN, then run: ~/scripts/luks-tpm-pin.sh --finish"
  else
    info "TPM2 + PIN unlock is set up on $DEVICE."
  fi
}

#endregion

#region Finish

# Whether the TPM keyslot opened the disk at this boot. systemd logs the first
# line when it finds the keyslot, before asking for the PIN, and the second if
# it then gives up on the TPM and asks for the recovery key or passphrase.
pin_unlocked_this_boot() {
  local log
  log=$(sudo journalctl -b -q -o cat --no-pager -t systemd-cryptsetup) || return 1
  grep -q 'discovered security TPM2 token' <<<"$log" \
    && ! grep -q 'falling back to traditional unlocking' <<<"$log"
}

do_finish() {
  local slots

  if [[ -z "$(password_slots)" ]]; then
    info "No passphrase left on $DEVICE; nothing to remove."
    return
  fi
  if [[ -z "$(token_slots systemd-tpm2)" || -z "$(token_slots systemd-recovery)" ]]; then
    error "The TPM and the recovery key are not both enrolled. Run --enable first."
    exit 1
  fi
  if [[ -n "$(pinless_tpm_slots)" ]]; then
    error "The TPM keyslot has no PIN. Run --reenroll first."
    exit 1
  fi
  if [[ "$(sudo cat "$MARKER" 2>/dev/null)" == "$(< /proc/sys/kernel/random/boot_id)" ]]; then
    error "The PIN was set since the last boot, so it hasn't been tried yet. Reboot, unlock with it, then run this again."
    exit 1
  fi
  if ! pin_unlocked_this_boot; then
    error "This boot was not unlocked with the PIN. Reboot, unlock with it, then run this again."
    if has_clevis; then
      error "If Clevis unlocked it, take the network away for that boot: unplug the cable, or stop Tang."
    fi
    error "To see what happened: journalctl -b -t systemd-cryptsetup"
    exit 1
  fi
  info "This boot was unlocked with the PIN."

  if ! ask_recovery_key; then
    error "The recovery key was not confirmed, so the passphrase stays."
    exit 1
  fi

  slots=$(password_slots | join_slots)
  echo
  warn "This removes the passphrase in slot $slots from $DEVICE for good."
  if has_clevis; then
    warn "After this, only Clevis, the PIN (on this machine) and the recovery key open the disk."
  else
    warn "After this, only the PIN (on this machine) and the recovery key open the disk."
  fi
  gum confirm --default=false "Remove the passphrase?" || exit 1

  sudo systemd-cryptenroll --wipe-slot=password "$DEVICE"
  read_header
  if [[ -n "$(password_slots)" ]]; then
    error "A passphrase keyslot is still present. Check: sudo systemd-cryptenroll $DEVICE"
    exit 1
  fi

  echo
  info "Passphrase removed. TPM2 + PIN unlock is set up on $DEVICE."
  if compgen -G "$BACKUP_DIR/*" >/dev/null; then
    warn "$BACKUP_DIR has LUKS header backups. Any made before now still open with the old passphrase."
    warn "Delete them here, and wherever they were copied, including the NAS backup of /home."
  fi
}

#endregion

#region Re-enroll

do_reenroll() {
  require_config

  if [[ -z "$(token_slots systemd-recovery)" ]]; then
    error "No recovery key is enrolled. Run --enable first."
    exit 1
  fi

  info "The recovery key is needed to replace the TPM keyslot."
  if ! ask_recovery_key; then
    error "The recovery key was not confirmed, so nothing was changed."
    exit 1
  fi
  enroll_tpm

  echo
  info "Reboot and check that the new PIN unlocks the disk."
}

#endregion

#region New recovery key

do_new_recovery_key() {
  local old
  old=$(token_slots systemd-recovery | join_slots)

  if ! enroll_recovery_key; then
    if [[ -n "$NEW_SLOT" ]]; then
      sudo systemd-cryptenroll --wipe-slot="$NEW_SLOT" "$DEVICE"
    fi
    error "The new recovery key was not confirmed, so it was not kept. Nothing else changed${old:+, and the old one still works}."
    exit 1
  fi

  if [[ -n "$old" ]]; then
    sudo systemd-cryptenroll --wipe-slot="$old" "$DEVICE"
  fi
  read_header
  echo
  info "New recovery key in slot $(token_slots systemd-recovery | join_slots).${old:+ The old one no longer opens the disk.}"
  if compgen -G "$BACKUP_DIR/*" >/dev/null; then
    warn "$BACKUP_DIR has LUKS header backups. Any made while the old key was enrolled still open with it."
  fi
}

#endregion

#region Main

gum style \
  --border double --border-foreground 39 \
  --padding "1 4" --margin "1 0" \
  --bold "LUKS TPM + PIN"

DEVICE=$(choose_device)
read_header

case "$ACTION" in
  enable)   do_enable ;;
  finish)   do_finish ;;
  reenroll) do_reenroll ;;
  new-recovery-key) do_new_recovery_key ;;
  *)
    if print_status; then
      echo
      info "Everything checks out."
    else
      exit 1
    fi
    ;;
esac

#endregion
