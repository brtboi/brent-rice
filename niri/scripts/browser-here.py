#!/usr/bin/env python3
"""Default web browser: open links in Firefox on this workspace.

Links from other apps (VS Code, Slack, Discord...) come here instead of
straight to Firefox (applications/firefox-here.desktop is the default
browser). Firefox puts a new tab in the window you used last, wherever it
is; this puts it in the Firefox window on the workspace you clicked from:
  * a Firefox window here: focus it (it's on this workspace, so the view
    doesn't jump elsewhere), then open the link as a tab in it;
  * none here: open a new Firefox window, and make sure it lands here even
    if you've moved on by the time it shows up.
Outside niri it just runs Firefox.
"""
import json
import os
import socket
import subprocess
import sys
import time

SOCK = os.environ.get("NIRI_SOCKET", "")
FIREFOX_IDS = {"org.mozilla.firefox", "firefox"}
WAIT_NEW_WINDOW = 20    # s


def request(req):
    s = socket.socket(socket.AF_UNIX)
    s.connect(SOCK)
    s.sendall((json.dumps(req) + "\n").encode())
    line = s.makefile().readline()
    s.close()
    return json.loads(line).get("Ok", {}) if line else {}


def is_firefox(w):
    return w.get("app_id") in FIREFOX_IDS and w.get("title") != "Picture-in-Picture"


def focus_time(w):
    t = w.get("focus_timestamp") or {}
    return t.get("secs", 0) + t.get("nanos", 0) / 1e9


def main():
    urls = [a for a in sys.argv[1:] if a]
    if not SOCK or not os.path.exists(SOCK):
        os.execvp("firefox", ["firefox", *urls])

    here = next((w["id"] for w in request("Workspaces").get("Workspaces", []) if w.get("is_focused")), None)
    windows = request("Windows").get("Windows", [])
    mine = [w for w in windows if is_firefox(w) and w.get("workspace_id") == here]

    if mine:
        target = max(mine, key=focus_time)
        if not target.get("is_focused"):
            request({"Action": {"FocusWindow": {"id": target["id"]}}})
            time.sleep(0.15)    # let Firefox see it's now the active window
        args = ["firefox"]
        for u in urls:
            args += ["--new-tab", u]
        os.execvp("firefox", args if urls else ["firefox", "--new-window"])

    # No Firefox window here: a new one, kept on this workspace.
    known = {w["id"] for w in windows}
    s = socket.socket(socket.AF_UNIX)
    s.connect(SOCK)
    s.sendall(b'"EventStream"\n')
    s.settimeout(WAIT_NEW_WINDOW)
    f = s.makefile()
    f.readline()
    subprocess.Popen(["firefox", "--new-window", *urls], start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    focused_ws = here
    deadline = time.time() + WAIT_NEW_WINDOW
    try:
        for line in f:
            if time.time() > deadline:
                break
            ev = json.loads(line)
            if "WorkspacesChanged" in ev:
                focused_ws = next((w["id"] for w in ev["WorkspacesChanged"]["workspaces"] if w.get("is_focused")), focused_ws)
            elif "WorkspaceActivated" in ev and ev["WorkspaceActivated"].get("focused"):
                focused_ws = ev["WorkspaceActivated"]["id"]
            elif "WindowOpenedOrChanged" in ev:
                w = ev["WindowOpenedOrChanged"]["window"]
                if w["id"] in known or not is_firefox(w):
                    continue
                if here is not None and w.get("workspace_id") != here:
                    request({"Action": {"MoveWindowToWorkspace": {
                        "window_id": w["id"], "reference": {"Id": here},
                        "focus": focused_ws == here}}})
                break
    except (socket.timeout, ValueError, OSError):
        pass


if __name__ == "__main__":
    main()
