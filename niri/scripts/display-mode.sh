#!/bin/sh
# Extend vs duplicate for the external monitor (control center → Displays).
#   display-mode.sh status     prints "extend" or "duplicate"
#   display-mode.sh extend     the normal setup: the external monitor is its
#                              own screen, workspaces linked (ws-sync.py)
#   display-mode.sh duplicate  the external monitor shows the laptop screen
#
# niri can't mirror outputs itself; wl-mirror shows a live copy of eDP-1 in
# a fullscreen window on the external output (window rule in config.kdl).
# ws-sync is paused meanwhile (it would switch that monitor's workspace
# away from the mirror) and comes back when the mirror ends, also when the
# monitor is unplugged.
SYNC='python3 .*ws-sync\.py'

case "$1" in
    status)
        if pgrep -x wl-mirror >/dev/null; then echo duplicate; else echo extend; fi
        ;;
    duplicate)
        if ! command -v wl-mirror >/dev/null; then
            notify-send -a Displays "Duplicate needs wl-mirror" "sudo dnf install wl-mirror"
            exit 1
        fi
        pgrep -x wl-mirror >/dev/null && exit 0
        ext=$(niri msg -j outputs | jq -r '[.[] | select(.logical != null and (.name | startswith("eDP") | not))][0].name // empty')
        [ -n "$ext" ] || exit 1
        pkill -f "$SYNC"
        niri msg action spawn -- sh -c '
            wl-mirror --fullscreen-output "$1" eDP-1
            pgrep -f "$2" >/dev/null || exec ~/.config/niri/scripts/ws-sync.py' sh "$ext" "$SYNC"
        ;;
    extend)
        pkill -x wl-mirror
        ;;
    *)
        echo "usage: $0 status|extend|duplicate" >&2
        exit 2
        ;;
esac
