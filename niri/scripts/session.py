#!/usr/bin/env python3
"""Save the session (workspaces, their windows, layout) and bring it back.

  session.py login     restore, then watch (spawn-at-startup in config.kdl)
  session.py watch     keep ~/.local/state/niri-session/session.json up to date
  session.py restore   relaunch the saved apps and put their windows back
  session.py save      save now
  session.py show      print what's saved

What's saved, per window: app, title, monitor, workspace (position and
name), column order, width, floating, and for terminals (kitty) the folder
its shell was in.

Saving: a few seconds after anything changes. After a window closes it
waits 10 s instead: logging out or shutting down closes every window in a
burst, and that burst must not overwrite the last good save (niri is gone
before the 10 s are up, so nothing is written).

Restoring: apps that keep several windows in one process (Firefox, VS Code,
Slack...) are launched once and reopen their own windows (Firefox: its
session restore, user.js; VS Code: its last folders). Others (terminals)
are launched once per saved window. Windows are matched to saved ones by
app and title, then moved into place.
"""
import json
import os
import shlex
import socket
import sys
import time
from difflib import SequenceMatcher

SOCK = os.environ.get("NIRI_SOCKET")
STATE = os.path.join(os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state")), "niri-session")
FILE = os.path.join(STATE, "session.json")
RESTORING = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "niri-session.restoring")
MARK = "\u2063"                     # ws-sync.py's hidden-name separator
SKIP_APPS = {"org.quickshell", ""}  # the shell's own windows come back with the shell
TERMINALS = {"kitty", "yazi"}       # one process per window; reopen in the same folder


# ---------- niri IPC ----------

def request(req):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.connect(SOCK)
        s.sendall((json.dumps(req) + "\n").encode())
        reply = json.loads(s.makefile().readline())
    if "Err" in reply:
        raise RuntimeError(reply["Err"])
    return reply["Ok"]


def act(_action, **args):
    try:
        request({"Action": {_action: args}})
    except RuntimeError as e:
        print(f"session: {_action} failed: {e}", file=sys.stderr)


def windows():
    return request("Windows")["Windows"]


def workspaces():
    return request("Workspaces")["Workspaces"]


def event_stream():
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(SOCK)
    s.sendall(b'"EventStream"\n')
    return s.makefile()


# ---------- saving ----------

def shell_cwd(pid):
    """The folder a terminal's shell is in: the child process that isn't one
    of kitty's own helpers (kitten)."""
    try:
        kids = []
        for task in os.listdir(f"/proc/{pid}/task"):
            with open(f"/proc/{pid}/task/{task}/children") as f:
                kids += f.read().split()
        for k in kids:
            with open(f"/proc/{k}/comm") as f:
                if f.read().strip() != "kitten":
                    return os.readlink(f"/proc/{k}/cwd")
    except OSError:
        pass
    return None


def width_share(px, screen):
    """A window's width as a share of its monitor, snapped to niri's usual
    ⅓ / ½ / ⅔ / full when close (so it fits whichever monitor it comes back on)."""
    if not px or not screen:
        return None
    share = px / screen
    for common in (1 / 3, 1 / 2, 2 / 3, 1.0):
        if abs(share - common) < 0.03:
            return round(common, 4)
    return round(share, 4)


def snapshot():
    wss = {w["id"]: w for w in workspaces()}
    widths = {n: (o.get("logical") or {}).get("width") for n, o in request("Outputs")["Outputs"].items()}
    wins = windows()
    pids = {}
    for w in wins:
        pids[w.get("pid")] = pids.get(w.get("pid"), 0) + 1
    out = []
    for w in wins:
        app = w.get("app_id") or ""
        ws = wss.get(w.get("workspace_id"))
        if app in SKIP_APPS or not ws:
            continue
        lay = w.get("layout") or {}
        pos = lay.get("pos_in_scrolling_layout")
        entry = {
            "app": app,
            "title": w.get("title") or "",
            "output": ws["output"],
            "ws": ws["idx"],
            "column": pos[0] if pos else None,
            "row": pos[1] if pos else None,
            "floating": w.get("is_floating", False),
            "width": width_share((lay.get("tile_size") or [0])[0], widths.get(ws["output"])),
            "shared": pids.get(w.get("pid"), 0) > 1,
        }
        if app in TERMINALS and w.get("pid"):
            entry["cwd"] = shell_cwd(w["pid"])
        out.append(entry)
    names = [{"output": w["output"], "ws": w["idx"], "name": (w.get("name") or "").split(MARK)[0]}
             for w in wss.values() if (w.get("name") or "").split(MARK)[0]]
    return {"saved": time.strftime("%Y-%m-%d %H:%M:%S"), "windows": out, "names": names}


def save():
    if os.path.exists(RESTORING):
        return
    snap = snapshot()
    if not snap["windows"]:
        return                      # an empty desktop is never worth keeping over the last save
    os.makedirs(STATE, exist_ok=True)
    tmp = FILE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(snap, f, indent=1, ensure_ascii=False)
    os.replace(tmp, FILE)


def watch():
    import select
    stream = event_stream()
    due = None
    while True:
        timeout = None if due is None else max(0.0, due - time.monotonic())
        ready, _, _ = select.select([stream], [], [], timeout)
        if ready:
            line = stream.readline()
            if not line:
                return                  # niri is gone: don't save
            ev = next(iter(json.loads(line)), "")
            if ev == "WindowClosed":
                due = time.monotonic() + 10
            elif ev.startswith(("Window", "Workspace")) and ev != "WindowFocusTimestampChanged":
                # In 3 s, unless a close already pushed it further out.
                soon = time.monotonic() + 3
                if due is None or due < soon:
                    due = soon
        elif due is not None and time.monotonic() >= due:
            due = None
            try:
                save()
            except Exception as e:      # keep watching whatever happens
                print(f"session: save failed: {e}", file=sys.stderr)


# ---------- restoring ----------

def desktop_exec(app):
    """The Exec line of the app's desktop entry (field codes removed), or None."""
    dirs = [os.path.expanduser("~/.local/share")] + os.environ.get("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(":")
    dirs += [os.path.expanduser("~/.local/share/flatpak/exports/share"), "/var/lib/flatpak/exports/share"]
    for d in dirs:
        path = os.path.join(d, "applications", app + ".desktop")
        if not os.path.exists(path):
            continue
        in_entry = False
        with open(path) as f:
            for line in f:
                line = line.strip()
                if line.startswith("["):
                    in_entry = line == "[Desktop Entry]"
                elif in_entry and line.startswith("Exec="):
                    parts = [p for p in shlex.split(line[5:]) if not (p.startswith("%") or p.startswith("@@"))]
                    return shlex.join(parts)
    return None


FIREFOX_APPS = {"org.mozilla.firefox", "firefox"}


def firefox_resume_once():
    """Have Firefox restore its last session at its next start, once.

    Firefox starts on a fresh page when you closed it yourself (user.js);
    this is for when it was still open at logout/shutdown. Set in prefs.js
    (Firefox isn't running yet at login), and Firefox clears it after use."""
    roots = [os.path.expanduser("~/.config/mozilla/firefox"), os.path.expanduser("~/.mozilla/firefox")]
    for root in roots:
        ini = os.path.join(root, "profiles.ini")
        if not os.path.exists(ini):
            continue
        profile = None
        with open(ini) as f:
            for line in f:
                line = line.strip()
                if line.startswith("Default=") and "/" not in line[8:] and "." in line[8:]:
                    profile = line[8:]      # [Install...] section: the profile in use
                    break
        if not profile:
            continue
        prefs = os.path.join(root, profile, "prefs.js")
        if os.path.exists(prefs):
            with open(prefs, "a") as f:
                f.write('user_pref("browser.sessionstore.resume_session_once", true);\n')
            return


def launch_command(entry):
    app = entry["app"]
    cwd = entry.get("cwd")
    if app == "kitty":
        return "kitty" + (f" --directory {shlex.quote(cwd)}" if cwd else "")
    if app == "yazi":
        return "kitty --class yazi yazi" + (f" {shlex.quote(cwd)}" if cwd else "")
    return desktop_exec(app) or app.split(".")[-1].lower()


def similarity(a, b):
    if a == b:
        return 2.0
    # "file - folder - Visual Studio Code": the folder part matters most.
    ta, tb = a.split(" - ")[1:], b.split(" - ")[1:]
    bonus = 0.5 if ta and ta == tb else 0.0
    return SequenceMatcher(None, a, b).ratio() + bonus


def restore():
    try:
        with open(FILE) as f:
            snap = json.load(f)
    except (OSError, ValueError):
        return
    saved = snap.get("windows") or []
    if not saved:
        return
    open(RESTORING, "w").close()
    try:
        _restore(snap, saved)
    finally:
        os.remove(RESTORING)
        save()


def _restore(snap, saved):
    before = {w["id"] for w in windows()}

    # Launch: once per app that shared a process, else once per window.
    launched = set()
    for e in saved:
        if e["shared"] or e["app"] not in TERMINALS:
            if e["app"] in launched:
                continue
            launched.add(e["app"])
        if e["app"] in FIREFOX_APPS:
            firefox_resume_once()
        act("SpawnSh", command=launch_command(e))

    # Wait for the windows: until each saved one has a candidate (or 60 s),
    # and nothing new opened for 3 s (titles settle: Firefox's start as
    # "Mozilla Firefox" before its tabs load).
    want = {}
    for e in saved:
        want[e["app"]] = want.get(e["app"], 0) + 1
    start = last_new = time.monotonic()
    seen = set()
    while time.monotonic() - start < 60:
        new = [w for w in windows() if w["id"] not in before]
        if {w["id"] for w in new} - seen:
            seen |= {w["id"] for w in new}
            last_new = time.monotonic()
        have = {}
        for w in new:
            have[w.get("app_id")] = have.get(w.get("app_id"), 0) + 1
        complete = all(have.get(a, 0) >= n for a, n in want.items())
        if (complete and time.monotonic() - last_new > 3) or time.monotonic() - last_new > 20:
            break
        time.sleep(0.5)

    # Match windows to saved entries, best title match first.
    new = [w for w in windows() if w["id"] not in before]
    pairs = []
    cwds = {w["id"]: shell_cwd(w["pid"]) for w in new if w.get("app_id") in TERMINALS and w.get("pid")}
    for i, e in enumerate(saved):
        for w in new:
            if w.get("app_id") == e["app"]:
                score = similarity(e["title"], w.get("title") or "")
                # Terminals: each was opened in its saved folder, which
                # says which one it is far better than its title.
                if e.get("cwd") and cwds.get(w["id"]) == e["cwd"]:
                    score += 10
                pairs.append((score, i, w["id"]))
    pairs.sort(reverse=True)
    placed, used = {}, set()
    for score, i, wid in pairs:
        if i not in placed and wid not in used:
            placed[i] = wid
            used.add(wid)

    outputs = {w["output"] for w in workspaces()}
    main = next((w["output"] for w in workspaces() if w["is_focused"]), None)

    # Move each window to its workspace, in workspace order (so moving to
    # the empty spare at the bottom creates the next one in turn).
    order = sorted(placed, key=lambda i: (saved[i]["output"], saved[i]["ws"]))
    for i in order:
        e, wid = saved[i], placed[i]
        out = e["output"] if e["output"] in outputs else main
        if out and out != next((x["output"] for x in workspaces() if x["id"] == _ws_of(wid)), None):
            act("MoveWindowToMonitor", id=wid, output=out)
        target = _workspace_at(out, e["ws"])
        if target is not None:
            act("MoveWindowToWorkspace", window_id=wid, reference={"Id": target}, focus=False)
        if e["floating"]:
            act("MoveWindowToFloating", id=wid)
        elif e.get("width"):
            act("SetWindowWidth", id=wid, change={"SetProportion": float(e["width"]) * 100})   # niri takes percent

    # Column order within each workspace (needs focus: niri moves the
    # focused column), left to right.
    tiled = [i for i in placed if not saved[i]["floating"] and saved[i]["column"]]
    tiled.sort(key=lambda i: (saved[i]["output"], saved[i]["ws"], saved[i]["column"], saved[i]["row"] or 0))
    rank = {}
    for i in tiled:
        key = (saved[i]["output"], saved[i]["ws"])
        rank[key] = rank.get(key, 0) + 1
        act("FocusWindow", id=placed[i])
        act("MoveColumnToIndex", index=rank[key])

    # Workspace names.
    for n in snap.get("names") or []:
        out = n["output"] if n["output"] in outputs else main
        target = _workspace_at(out, n["ws"])
        if target is not None:
            act("SetWorkspaceName", name=n["name"], workspace={"Id": target})

    # Back to the first workspace of the main monitor.
    first = _workspace_at(main, 1)
    if first is not None:
        act("FocusWorkspace", reference={"Id": first})


def _ws_of(wid):
    return next((w.get("workspace_id") for w in windows() if w["id"] == wid), None)


def _workspace_at(output, idx):
    """Id of the workspace at `idx` on `output`, else the last one there
    (the empty spare, which becomes the next workspace once used)."""
    lst = sorted((w for w in workspaces() if w["output"] == output), key=lambda w: w["idx"])
    if not lst:
        return None
    hit = next((w for w in lst if w["idx"] == idx), None)
    return (hit or lst[-1])["id"]


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if not SOCK:
        sys.exit("session: NIRI_SOCKET isn't set (run inside niri)")
    if cmd == "login":
        time.sleep(2)               # let the shell and ws-sync.py settle first
        restore()
        watch()
    elif cmd == "watch":
        watch()
    elif cmd == "restore":
        restore()
    elif cmd == "save":
        save()
    elif cmd == "show":
        print(open(FILE).read() if os.path.exists(FILE) else "nothing saved")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
