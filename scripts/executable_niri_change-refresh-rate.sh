#!/usr/bin/env bash

# Switches the laptop screen to its next refresh rate at full resolution.

set -euo pipefail

OUTPUT="eDP-1"

# The full-resolution refresh rates, highest first, starting after the current
# one. Rates are compared rounded: a panel can list 120.001 and 120.000 Hz as
# separate modes, which would be a step that changes nothing.
NEXT=$(niri msg --json outputs | jq -r --arg out "$OUTPUT" '
    def hz: .refresh_rate / 1000 | round;
    .[$out] // empty
    | (.modes[.current_mode // 0]) as $current
    | (.modes | max_by(.width * .height)) as $max
    | [.modes[] | select(.width == $max.width and .height == $max.height)]
    | unique_by(hz) | reverse
    | if length < 2 then "single"
      else
        ((map(hz) | index($current | hz)) // -1) as $i
        | .[($i + 1) % length]
        | "\(.width)x\(.height)@\(.refresh_rate / 1000) \(hz)"
      end
')

case "$NEXT" in
    "")
        qs ipc call toast error "No modes found for $OUTPUT"
        exit 1
        ;;
    single)
        qs ipc call toast warn "Only one refresh rate available"
        exit 0
        ;;
esac

read -r MODE HZ <<<"$NEXT"
niri msg output "$OUTPUT" mode "$MODE"

sleep 1
qs ipc call toast info "Refresh rate set to ${HZ}Hz"
