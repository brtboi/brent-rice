#!/usr/bin/env python3
"""Close workspaces: close every window on them, drop their names, and step
off them, so niri removes them (it keeps a workspace only while it has
windows, a name, or focus).

    close-workspace.py WS_ID...

The shell's Super+Shift+W (quickshell/services/CloseWorkspace.qml) passes the
focused workspace plus its partners on the other monitors (ws-sync.py pairs
them by position). Windows are asked to close, like Super+W, so an app with
unsaved work can still ask; its workspace then stays until it's gone.
"""
import json
import os
import socket
import sys

SOCK = os.environ.get("NIRI_SOCKET")


def request(req):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.connect(SOCK)
        s.sendall((json.dumps(req) + "\n").encode())
        reply = json.loads(s.makefile().readline())
    return reply.get("Ok", {})


def act(action, **args):
    request({"Action": {action: args}})


def main():
    if not SOCK:
        sys.exit("NIRI_SOCKET is not set")
    ids = {int(a) for a in sys.argv[1:] if a.isdigit()}
    if not ids:
        sys.exit(__doc__.strip())

    workspaces = request("Workspaces")["Workspaces"]
    windows = request("Windows")["Windows"]
    targets = [w for w in workspaces if w["id"] in ids]
    if not targets:
        return

    for win in windows:
        if win.get("workspace_id") in ids:
            act("CloseWindow", id=win["id"])

    for ws in targets:
        if ws.get("name"):
            act("UnsetWorkspaceName", reference={"Id": ws["id"]})

    # Step off: to the workspace above (below when it's the first). On the
    # focused monitor only; ws-sync.py switches the other one along.
    focused = next((w for w in targets if w["is_focused"]), None)
    if focused:
        act("FocusWorkspaceUp" if focused["idx"] > 1 else "FocusWorkspaceDown")


if __name__ == "__main__":
    main()
