#!/usr/bin/env bash
# Keeps Bitwarden from starting at login and from staying in the tray when its
# window is closed. Both are on unless the settings file says otherwise.
#
# The settings are in data.json along with the account and the encrypted vault,
# and Bitwarden rewrites all of it, so it is not managed as a file: every apply
# sets just these values. The file appears on Bitwarden's first launch; quit it
# and apply again after it.
set -euo pipefail

conf="$HOME/.config/Bitwarden/data.json"
[ -s "$conf" ] || exit 0

filter='.global_desktopSettings_openAtLogin = false
  | .global_desktopSettings_runInBackground = false'

jq -e '.global_desktopSettings_openAtLogin == false
  and .global_desktopSettings_runInBackground == false' "$conf" > /dev/null && exit 0

# Bitwarden writes its settings back while it runs, which would undo this.
if pgrep -u "$(id -u)" -f 'Bitwarden/resources/app\.asar' > /dev/null; then
  echo "Bitwarden is running: quit it and run chezmoi apply again to update its settings." >&2
  exit 0
fi

tmp="$(mktemp "$conf.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
jq --tab "$filter" "$conf" > "$tmp"
chmod --reference="$conf" "$tmp"
mv "$tmp" "$conf"
# The first launch made this. Bitwarden would remove it by itself, but only
# after being started by it once more.
rm -f "$HOME/.config/autostart/bitwarden.desktop"
echo "Turned off start at login and run in background in Bitwarden"
