#!/bin/sh
# Starts the session's niri (systemd/niri.service.d/override.conf points
# niri.service here): the fork in ~/.local/bin if it's built, else Fedora's.
#
# Escape hatch (e.g. from a TTY if the fork won't start):
#   touch ~/.local/state/niri-stock     → next login uses Fedora's niri
fork="$HOME/.local/bin/niri"
if [ -x "$fork" ] && [ ! -e "$HOME/.local/state/niri-stock" ]; then
    # Everything the session starts (the shell's `niri msg event-stream`,
    # scripts) must use the fork's CLI too: Fedora's can't parse the fork's
    # extra events (MagnifierChanged...) and quits on the first one.
    case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) PATH="$HOME/.local/bin:$PATH" ;; esac
    export PATH
    exec "$fork" "$@"
fi
exec /usr/bin/niri "$@"
