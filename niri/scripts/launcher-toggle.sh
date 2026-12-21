#!/bin/sh
# Super tap / Super+Space: toggle the launcher, fast. Writing into the FIFO
# the running shell listens on takes a few ms; `qs ipc call` starts a new qs
# process (~80 ms), and a key typed right after the tap would land in the
# window underneath. 1<> opens it read-write, so this never blocks.
f="$XDG_RUNTIME_DIR/qs-launcher.fifo"
if [ -p "$f" ]; then
    echo toggle 1<>"$f"
else
    qs ipc call launcher toggle
fi
niri msg action close-overview
