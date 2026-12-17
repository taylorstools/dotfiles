#!/usr/bin/env bash
#
# Moves a closed scratch tab's file to the trash, where Thunar can restore it
# (Services/NotepadStore.qml). By hand because neither gio nor trash-cli is
# installed: freedesktop.org's trash spec, the home trash only.
#
#   trash-helper.sh FILE
#
# An empty file is just deleted. If anything goes wrong FILE stays put.

set -uo pipefail

file=${1:?usage: trash-helper.sh FILE}
[[ -e $file ]] || exit 0
if [[ ! -s $file ]]; then
    rm -f -- "$file"
    exit
fi

# The spec wants the path percent-encoded, byte by byte.
encode() {
    local LC_ALL=C text=$1 out='' c i
    for ((i = 0; i < ${#text}; i++)); do
        c=${text:i:1}
        case $c in
            [a-zA-Z0-9/._~-]) out+=$c ;;
            *) printf -v c '%%%02X' "$(($(printf '%d' "'$c") & 255))"; out+=$c ;;
        esac
    done
    printf '%s' "$out"
}

trash=${XDG_DATA_HOME:-$HOME/.local/share}/Trash
(umask 077; mkdir -p "$trash/files" "$trash/info") || exit 1

# The .trashinfo goes first: creating it (noclobber) claims the name.
base=$(basename -- "$file")
name=$base
n=1
info=$(printf '[Trash Info]\nPath=%s\nDeletionDate=%s' "$(encode "$(realpath -- "$file")")" "$(date +%Y-%m-%dT%H:%M:%S)")
until [[ ! -e $trash/files/$name ]] && (set -C; printf '%s\n' "$info" >"$trash/info/$name.trashinfo") 2>/dev/null; do
    ((++n > 1000)) && exit 1
    name=${base%.*}.$n.${base##*.}
done
mv -- "$file" "$trash/files/$name" || { rm -f -- "$trash/info/$name.trashinfo"; exit 1; }
