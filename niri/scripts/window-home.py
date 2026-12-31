#!/usr/bin/env python3
"""New windows open on the workspace they came from, not wherever you are
by the time they show up.

niri puts a new window on the focused workspace when it appears. For a
slow app (launch Steam, switch away while it loads) or a window an app
opens on its own (a login page, a dialog, after you've moved on), that's
the wrong place. This watches new windows and moves each one, without
focus, to its home:

  1. You just launched it by name (launcher, keybind: niri logs each
     spawn as a systemd scope "app-niri-NAME-PID.scope"; apps that hand
     the request to a running instance, `firefox --new-window`): the
     workspace you launched it from, within a few seconds.
  2. You're using that app right now (Ctrl+N, a dialog: same launched
     process tree as the focused window): the focused window's workspace.
  3. You launched it and haven't used the app since (a slow start,
     windows restored at login): the workspace you launched it from.
     Matched by the spawned process being the window's or an ancestor.
  4. An app you were just using opened it (same process tree as a window
     you focused in the last minute): that window's workspace.
  5. A process started recently by something else (an app starting
     another app): the workspace you were on when it started.

Anything else stays where niri put it. Runs for the session
(spawn-sh-at-startup in config.kdl); exits when its niri goes away.
Every decision is logged to $XDG_RUNTIME_DIR/window-home.log; `--debug`
also prints them, `--dry-run` logs and moves nothing.
"""
import fcntl
import json
import os
import re
import socket
import subprocess
import sys
import threading
import time

SOCK = os.environ.get("NIRI_SOCKET", "")
DRY = "--dry-run" in sys.argv         # log what it would do, move nothing
DEBUG = "--debug" in sys.argv or DRY

SPAWN_KEEP = 900        # s: how long a launch is remembered
NAME_MATCH = 10         # s: launch-by-name only right after the launch
APP_RECENT = 60         # s: "an app you were just using"
STARTED_RECENT = 180    # s: "a process started recently"
JUST_FOCUSED = 3        # s: "the window you were in" when a new one took focus
SETTLE = 0.4            # s: wait after a window opens (the launch log can lag)
SKIP_APPS = {"org.quickshell"}   # the shell's own windows go where it puts them

CLK_TCK = os.sysconf("SC_CLK_TCK")
with open("/proc/stat") as f:
    BOOT = next(int(l.split()[1]) for l in f if l.startswith("btime"))


LOG = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "window-home.log")


def log(*a):
    """Every decision goes to $XDG_RUNTIME_DIR/window-home.log (kept short),
    and to stderr with --debug."""
    line = " ".join([time.strftime("%H:%M:%S"), *map(str, a)])
    if DEBUG:
        print(line, file=sys.stderr, flush=True)
    try:
        if os.path.exists(LOG) and os.path.getsize(LOG) > 256_000:
            os.replace(LOG, LOG + ".1")
        with open(LOG, "a") as f:
            f.write(line + "\n")
    except OSError:
        pass


def request(req):
    s = socket.socket(socket.AF_UNIX)
    s.connect(SOCK)
    s.sendall((json.dumps(req) + "\n").encode())
    line = s.makefile().readline()
    s.close()
    return json.loads(line) if line else None


# ---------------------------------------------------------------- processes

def proc(pid):
    """(ppid, comm, start time as epoch seconds) or None."""
    try:
        with open(f"/proc/{pid}/stat") as f:
            st = f.read()
    except OSError:
        return None
    comm = st[st.index("(") + 1:st.rindex(")")]
    fields = st[st.rindex(")") + 2:].split()
    return int(fields[1]), comm, BOOT + int(fields[19]) / CLK_TCK


def chain(pid):
    """The window's process and its ancestors up to (not including) the
    session's systemd: [(pid, comm, start)], launched process last."""
    out = []
    while pid and pid > 1 and len(out) < 32:
        p = proc(pid)
        if not p or p[1] == "systemd":
            break
        out.append((pid, p[1], p[2]))
        pid = p[0]
    return out


# ---------------------------------------------------------------- state

lock = threading.Lock()
ws_hist = []            # [(time, focused workspace id)]
workspaces = set()
windows = {}            # id -> window
last_focus = {}         # window id -> time it last had focus
focused_win = None
spawns = []             # [(time, pid, name)]


def ws_at(t):
    """The workspace that was focused at time t (None if before we knew)."""
    ws = None
    for when, w in ws_hist:
        if when > t:
            break
        ws = w
    return ws


def note_focused_ws(ws_id):
    if ws_id is not None and (not ws_hist or ws_hist[-1][1] != ws_id):
        ws_hist.append((time.time(), ws_id))
        log(f"focus ws {ws_id}")
        cut = time.time() - SPAWN_KEEP
        while len(ws_hist) > 2 and ws_hist[1][0] < cut:
            ws_hist.pop(0)


def name_matches(name, app_id, ch):
    name = name.lower()
    app = (app_id or "").lower()
    return (name in app.replace(".", " ").replace("-", " ").split()
            or app.endswith(name) or any(c.lower() == name for _, c, _ in ch))


def home_of(w):
    """(workspace id, why) for a new window, or (None, why)."""
    if (w.get("app_id") or "") in SKIP_APPS:
        return None, "shell window"
    pid = w.get("pid")
    if not pid:
        return None, "no pid"
    ch = chain(pid)
    if not ch:
        return None, "process gone"
    now = time.time()
    pids = {p for p, _, _ in ch}

    # Other windows of the same app (same launched process tree).
    top = ch[-1][0]
    siblings = []
    for o in windows.values():
        if o["id"] != w["id"] and o.get("pid"):
            oc = chain(o["pid"])
            if oc and oc[-1][0] == top:
                siblings.append(o)

    # 1. you just launched it by name (`firefox --new-window` from the
    #    launcher, handed to the running Firefox): where you launched it
    for t, spid, name in reversed(spawns):
        if now - t <= NAME_MATCH and name not in ("sh", "bash") and name_matches(name, w.get("app_id"), ch):
            return ws_at(t), f"launched by name ({name})"

    # 2. you're in that app right now (Ctrl+N, a dialog): with the window
    #    you're using
    #    (niri focuses the new window as it opens, so this is the app's
    #    window that had focus until a moment ago)
    if siblings:
        last = max(siblings, key=lambda o: last_focus.get(o["id"], 0))
        if last["id"] == focused_win or now - last_focus.get(last["id"], 0) <= JUST_FOCUSED:
            return last.get("workspace_id"), f"from its app's window you were in ({last.get('app_id')} {last['id']})"

    # 3. you launched it and haven't used it since (a slow start, windows
    #    restored at login): where you launched it. Once you've used the
    #    app, its later windows aren't "that launch" any more.
    for t, spid, name in reversed(spawns):
        if spid in pids:
            if any(last_focus.get(o["id"], 0) > t for o in siblings):
                break
            return ws_at(t), f"launched ({name})"

    # 4. opened by an app you were just using
    if siblings:
        recent = max(siblings, key=lambda o: last_focus.get(o["id"], 0))
        if now - last_focus.get(recent["id"], 0) <= APP_RECENT:
            return recent.get("workspace_id"), f"its app ({recent.get('app_id')})"
        return None, "its app, not used lately"

    # 5. a process something else started recently
    start = ch[-1][2]
    if now - start <= STARTED_RECENT:
        return ws_at(start), f"started {now - start:.0f}s ago"
    return None, "old process"


def place(win_id):
    with lock:
        w = windows.get(win_id)
        if not w:
            return
        home, why = home_of(w)
        cur = w.get("workspace_id")
    log(f"window {win_id} {w.get('app_id')!r} pid {w.get('pid')} on ws {cur}: home {home} ({why})")
    if home is None or home == cur or home not in workspaces:
        return
    log(f"  -> moving to ws {home}" + (" (dry run)" if DRY else ""))
    if DRY:
        return
    request({"Action": {"MoveWindowToWorkspace": {
        "window_id": win_id, "reference": {"Id": home}, "focus": False}}})


# ---------------------------------------------------------------- inputs

def handle(ev):
    global focused_win
    now = time.time()
    if "WorkspacesChanged" in ev:
        wss = ev["WorkspacesChanged"]["workspaces"]
        workspaces.clear()
        workspaces.update(x["id"] for x in wss)
        note_focused_ws(next((x["id"] for x in wss if x.get("is_focused")), None))
    elif "WorkspaceActivated" in ev:
        if ev["WorkspaceActivated"].get("focused"):
            note_focused_ws(ev["WorkspaceActivated"]["id"])
    elif "WindowsChanged" in ev:
        windows.clear()
        for w in ev["WindowsChanged"]["windows"]:
            windows[w["id"]] = w
            if w.get("is_focused"):
                focused_win = w["id"]
                last_focus[w["id"]] = now
    elif "WindowOpenedOrChanged" in ev:
        w = ev["WindowOpenedOrChanged"]["window"]
        new = w["id"] not in windows
        windows[w["id"]] = w
        if w.get("is_focused"):
            if focused_win is not None:
                last_focus[focused_win] = now
            focused_win = w["id"]
            last_focus[w["id"]] = now
        if new:
            threading.Timer(SETTLE, place, (w["id"],)).start()
    elif "WindowClosed" in ev:
        windows.pop(ev["WindowClosed"]["id"], None)
        last_focus.pop(ev["WindowClosed"]["id"], None)
    elif "WindowFocusChanged" in ev:
        if focused_win is not None:
            last_focus[focused_win] = now
        focused_win = ev["WindowFocusChanged"].get("id")
        if focused_win is not None:
            last_focus[focused_win] = now


SCOPE = re.compile(r"Started app-niri-(.+)-(\d+)\.scope")


def watch_spawns():
    """niri's launches, from the user journal as they happen."""
    j = subprocess.Popen(["journalctl", "--user", "-f", "-n", "0", "-o", "json",
                          "-g", "^Started app-niri-"],
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    for line in j.stdout:
        try:
            e = json.loads(line)
            m = SCOPE.search(e.get("MESSAGE", ""))
            if not m:
                continue
            t = int(e["__REALTIME_TIMESTAMP"]) / 1e6
            name = m.group(1).encode().decode("unicode_escape").rsplit("/", 1)[-1]
        except (ValueError, KeyError):
            continue
        with lock:
            spawns.append((t, int(m.group(2)), name))
            cut = time.time() - SPAWN_KEEP
            while spawns and spawns[0][0] < cut:
                spawns.pop(0)
        log(f"launch {name} pid {m.group(2)} on ws {ws_at(t)}")


def main():
    if not SOCK:
        sys.exit("window-home: NIRI_SOCKET isn't set")
    lockf = open(os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"),
                              f"window-home.{os.path.basename(SOCK)}.lock"), "w")
    try:
        fcntl.flock(lockf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        sys.exit(0)     # already running for this niri

    threading.Thread(target=watch_spawns, daemon=True).start()
    s = socket.socket(socket.AF_UNIX)
    s.connect(SOCK)
    s.sendall(b'"EventStream"\n')
    f = s.makefile()
    f.readline()        # {"Ok":"Handled"}
    for line in f:
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        with lock:
            handle(ev)
    # niri went away (logout / restart): so do we.


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError, ConnectionError):
        pass
