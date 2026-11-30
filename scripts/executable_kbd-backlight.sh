#!/usr/bin/env bash

# The LED name is not the same on every machine -- asus::kbd_backlight on the
# PX13, something else on other vendors -- and some machines have no backlit
# keyboard at all. Find whatever is there rather than naming it,
# and treat "nothing is there" as a no-op so the lid and Fn-key paths that call
# this on a machine without one do not fail.
find_device() {
    local led
    for led in /sys/class/leds/*kbd_backlight*; do
        [[ -e "$led/brightness" ]] || continue
        basename "$led"
        return 0
    done
    return 1
}

DEVICE="$(find_device || true)"

# Parse arguments
NEXT=""
ACTION="cycle"
while [[ $# -gt 0 ]]; do
    case "$1" in
        -set)
            if [[ -z "$2" || ! "$2" =~ ^[0-9]+$ ]] || (( $2 < 0 || $2 > 100 )); then
                echo "Error: -set requires an integer between 0 and 100" >&2
                exit 1
            fi
            NEXT="$2"
            ACTION="set"
            shift 2
            ;;
        -get)
            ACTION="get"
            shift
            ;;
        -has-device)
            ACTION="has-device"
            shift
            ;;
        -h|--help)
            echo "Usage: $(basename "$0") [-set VALUE | -get | -has-device]"
            echo "  No args     : cycle through 0/34/67/100"
            echo "  -set N      : set brightness to N (0-100)"
            echo "  -get        : print current brightness percentage"
            echo "  -has-device : exit 0 if this machine has a keyboard backlight"
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

# Handle -has-device: a probe for callers, so they can skip their own work
if [[ "$ACTION" == "has-device" ]]; then
    [[ -n "$DEVICE" ]]
    exit
fi

# No backlit keyboard on this machine. -get prints nothing and fails so callers
# can tell it apart from a real 0%; the rest quietly do nothing.
if [[ -z "$DEVICE" ]]; then
    [[ "$ACTION" == "get" ]] && exit 1
    exit 0
fi

# Handle -get: just print and exit
if [[ "$ACTION" == "get" ]]; then
    brightnessctl -m -d "$DEVICE" info | cut -d, -f4 | tr -d '%' || exit 1
    exit 0
fi

# Work in raw levels, not percentages: brightnessctl rounds a percentage to
# the nearest level, and with only 3 levels (the PX13) 34% lands back on
# level 1, so cycling by percent stuck there for good.
MAX=$(brightnessctl -d "$DEVICE" m) || exit 1
(( MAX > 0 )) || exit 1

if [[ "$ACTION" == "cycle" ]]; then
    # Four steps (off, 1/3, 2/3, full). Find the step nearest the current
    # level and move to the next one, wrapping to off after full.
    CURRENT=$(brightnessctl -d "$DEVICE" g) || exit 1
    STEP=$(( (CURRENT * 3 + MAX / 2) / MAX ))
    NEXT_STEP=$(( (STEP + 1) % 4 ))
    RAW=$(( (NEXT_STEP * MAX + 1) / 3 ))
else
    RAW=$(( (NEXT * MAX + 50) / 100 ))
fi

# Apply brightness
brightnessctl -q -d "$DEVICE" set "$RAW"
