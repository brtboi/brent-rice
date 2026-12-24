#!/bin/sh
# Run Quickshell and bring it back whenever it goes away on its own: a
# crash (e.g. the Qt Wayland screen crash on monitor unplug or hot reload)
# or niri dropping the connection (protocol error), which exits with an
# ordinary error code. Only a deliberate stop is left alone: `pkill -x qs`
# (SIGTERM), Ctrl+C, or a clean exit 0. More than 5 restarts within 30 s
# gives up, so a broken config doesn't spin forever.
#
# Quickshell 0.3+ has its own crash handler that relaunches in place and
# pops up a "Quickshell has crashed" report window every time; turn it off
# so a crash just exits and we restart it here.
export QS_DISABLE_CRASH_HANDLER=1

# Only one supervisor: starting this one replaces any other (supervisor
# first, so it can't bring its quickshell back), then their quickshell.
# Restart the shell by just running this script again.
for pid in $(pgrep -f 'qs-supervise\.sh'); do
    [ "$pid" != "$$" ] && kill "$pid" 2>/dev/null
done
if pgrep -x qs >/dev/null; then
    pkill -x qs
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x qs >/dev/null || break; sleep 0.1; done
    pkill -9 -x qs 2>/dev/null
fi

# A GPU reset (e.g. another app hangs the Intel GPU) loses Quickshell's GL
# context; Qt says it recovers, but the windows stay frozen on their last
# frame. Watch its output for that and kill it, so the loop restarts it.
# (Its exit status goes through a file: in a pipe, $? is the watcher's.)
status=$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/qs-status.XXXXXX")
trap 'rm -f "$status"' EXIT
trap 'exit 143' TERM INT
watch_output() {
    while IFS= read -r line; do
        printf '%s\n' "$line" >&2
        case $line in
            *"Graphics device lost"*)
                echo "qs-supervise: GPU context lost; restarting quickshell" >&2
                pkill -KILL -x qs ;;
        esac
    done
}

recent=""
while :; do
    { qs "$@"; echo $? > "$status"; } 2>&1 | watch_output
    s=$(cat "$status" 2>/dev/null)
    s=${s:-1}
    case $s in
        0|130|143) exit "$s" ;;   # clean exit, SIGINT, SIGTERM
    esac
    # Our niri is gone (logout/relogin): don't restart into the next session
    # with a stale NIRI_SOCKET; that session starts its own supervisor.
    if [ -n "$NIRI_SOCKET" ] && [ ! -S "$NIRI_SOCKET" ]; then
        exit "$s"
    fi
    now=$(date +%s)
    recent=$(for t in $recent $now; do [ $((now - t)) -lt 30 ] && echo "$t"; done)
    if [ "$(echo "$recent" | wc -l)" -gt 5 ]; then
        echo "qs-supervise: quickshell keeps exiting ($s); giving up" >&2
        exit "$s"
    fi
    sleep 1
done
