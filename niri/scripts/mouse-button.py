#!/usr/bin/env python3
"""Logitech mouse thumb button as a "Super" button (M720 Triathlon; any
Logitech HID++ 2.0 mouse with the same controls should work).

  click                      -> overview (Super+Tab)
  hold + wheel up/down       -> Super+Up/Down   (focus window/workspace up/down)
  hold + tilt wheel L/R      -> Super+Left/Right (focus column), repeats while tilted
  hold + move left/right     -> volume down/up, continuously; the pointer stays put
  hold + move up, let go     -> launcher (as tapping Super)
  hold + move down, let go   -> close the focused window
                                (both on release: move back before letting go to cancel)
  tilt alone                 -> sideways scroll, as usual (sent by us, see below)

How: over HID++ (feature 0x1B04, reprogrammable controls) the mouse is asked to
send the thumb button to us instead of its built-in Ctrl+Alt+Tab, plus the
pointer movement while it's held ("raw XY"). Only while it's held, the wheel
(feature 0x2121) is diverted too, so a normal scroll never passes through
here. The tilts are diverted all the time (the mouse ignores a diversion change
made while the thumb button is down), and sent back out as sideways scrolling
through a small uinput device when the thumb button isn't held. Nothing grabs
the mouse: if this exits, everything goes back to the mouse's defaults.

Started by niri (config.kdl spawn-sh-at-startup); finds the mouse's hidraw node
itself and waits/reconnects when it's off or asleep. Needs the mouse's hidraw
node readable (logind gives it to the seat user). Open Logi's agent must be off
(it grabs the mouse):  systemctl --user disable --now openlogi-agent

  mouse-button.py -v   prints what it sees
"""
import fcntl, glob, os, select, signal, struct, subprocess, sys, time

VERBOSE = "-v" in sys.argv

THUMB = 0x00D0
TILT_L, TILT_R = 0x005B, 0x005D

CLICK_SLOP = 40          # raw counts (~1 mm) of movement still counted as a click
VOLUME_START = 60        # sideways counts before the volume gesture starts
VOLUME_STEP = 70         # counts per 2% of volume
FLICK_DISTANCE = 160     # up/down counts (~4 mm) that make a launcher / close gesture
TILT_REPEAT = 0.28       # s between repeats while the wheel stays tilted (hold)
SCROLL_DELAY = 0.30      # tilt alone: sideways scroll repeats after this...
SCROLL_REPEAT = 0.06     # ...every this
WHEEL_QUIET = 0.35       # s without wheel movement that drops a partial notch
TILT_WHEEL_MUTE = 0.30   # s the wheel is ignored after a tilt (tilting nudges it)

ACTIONS = {
    "click": ["niri", "msg", "action", "toggle-overview"],
    "up": ["niri", "msg", "action", "focus-window-or-workspace-up"],
    "down": ["niri", "msg", "action", "focus-window-or-workspace-down"],
    "left": ["niri", "msg", "action", "focus-column-left"],
    "right": ["niri", "msg", "action", "focus-column-right"],
    "vol+": ["sh", "-c", "wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.02+ -l 1.0"],  # up unmutes
    "vol-": ["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.02-"],
    "launcher": ["sh", "-c", "~/.config/niri/scripts/launcher-toggle.sh"],
    "close": ["niri", "msg", "action", "close-window"],
}


def log(*a):
    if VERBOSE:
        print(*a, flush=True)


def run(name):
    log("action", name)
    subprocess.Popen(ACTIONS[name], stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


class SideScroll:
    """A uinput device that only scrolls sideways (for the diverted tilts)."""
    EV_SYN, EV_REL = 0, 2
    REL_HWHEEL, REL_HWHEEL_HI_RES = 6, 12

    def __init__(self):
        self.fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
        fcntl.ioctl(self.fd, 0x40045564, self.EV_REL)            # UI_SET_EVBIT
        for code in (self.REL_HWHEEL, self.REL_HWHEEL_HI_RES):
            fcntl.ioctl(self.fd, 0x40045566, code)               # UI_SET_RELBIT
        name = b"mouse-button.py sideways scroll"
        setup = struct.pack("<HHHH80sI", 0x06, 0x046D, 0x0001, 1, name, 0)
        fcntl.ioctl(self.fd, 0x405C5503, setup)                  # UI_DEV_SETUP
        fcntl.ioctl(self.fd, 0x5501)                             # UI_DEV_CREATE

    def emit(self, direction):
        ev = lambda t, c, v: struct.pack("llHHi", 0, 0, t, c, v)
        os.write(self.fd, ev(self.EV_REL, self.REL_HWHEEL, direction)
                 + ev(self.EV_REL, self.REL_HWHEEL_HI_RES, 120 * direction)
                 + ev(self.EV_SYN, 0, 0))

    def close(self):
        try:
            fcntl.ioctl(self.fd, 0x5502)                         # UI_DEV_DESTROY
        finally:
            os.close(self.fd)


class HidppError(Exception):
    pass


class Mouse:
    SW = 0x0B  # our software id, to tell our replies from other traffic

    def __init__(self, path):
        self.fd = os.open(path, os.O_RDWR | os.O_NONBLOCK)
        self.pending = []  # notifications read while waiting for a reply
        self.dev = None
        for dev in (0xFF, 1, 2, 3, 4, 5, 6):  # Bluetooth direct, then receiver slots
            self.dev = dev
            try:
                self.rc = self.feature(0x1B04)
                break
            except (HidppError, TimeoutError):
                continue
        else:
            raise HidppError("no HID++ 2.0 reprogrammable controls")
        try:
            self.wheel = self.feature(0x2121)
            cap = self.request(self.wheel, 0)
            self.wheel_mult = max(1, cap[0])
            self.wheel_mode = self.request(self.wheel, 1)[0]
        except (HidppError, TimeoutError):
            self.wheel = None
        cids = set()
        for i in range(self.request(self.rc, 0)[0]):
            cids.add(struct.unpack(">H", self.request(self.rc, 1, i)[:2])[0])
        if THUMB not in cids:
            raise HidppError("no thumb button")
        self.tilts = [c for c in (TILT_L, TILT_R) if c in cids]

    def close(self):
        os.close(self.fd)

    def request(self, feat, fn, *params):
        p = bytes(params) + bytes(16 - len(params))
        os.write(self.fd, bytes([0x11, self.dev, feat, (fn << 4) | self.SW]) + p)
        deadline = time.monotonic() + 1.0
        while True:
            left = deadline - time.monotonic()
            if left <= 0 or not select.select([self.fd], [], [], left)[0]:
                raise TimeoutError
            d = os.read(self.fd, 64)
            if len(d) < 7 or d[0] not in (0x10, 0x11) or d[1] != self.dev:
                continue
            if d[2] == 0xFF and d[3] == feat and d[4] == (fn << 4) | self.SW:
                raise HidppError(f"error {d[5]:#x}")
            if d[2] == feat and d[3] == (fn << 4) | self.SW:
                return d[4:]
            if d[3] & 0x0F == 0:
                self.pending.append(d)

    def feature(self, fid):
        idx = self.request(0, 0, fid >> 8, fid & 0xFF)[0]
        if idx == 0:
            raise HidppError(f"no feature {fid:#06x}")
        return idx

    def divert(self, cid, on, raw_xy=False):
        # flags: divert | divert valid | rawXY | rawXY valid
        flags = (0x01 if on else 0) | 0x02
        if raw_xy or cid == THUMB:
            flags |= (0x10 if (on and raw_xy) else 0) | 0x20
        self.request(self.rc, 3, cid >> 8, cid & 0xFF, flags, 0, 0)

    def divert_wheel(self, on):
        if self.wheel is not None:
            mode = (self.wheel_mode & ~1) | (1 if on else 0)
            self.request(self.wheel, 2, mode)

    def read(self):
        if self.pending:
            return self.pending.pop(0)
        d = os.read(self.fd, 64)
        return d if len(d) >= 7 and d[0] in (0x10, 0x11) else None


class Gesture:
    def __init__(self, mouse, side):
        self.m = mouse
        self.side = side
        self.held = False
        self.tilt = None
        self.tilt_held = False   # this tilt began while the thumb was held
        self.tilt_next = 0.0
        self.wheel_last = 0.0
        self.wheel_mute = 0.0

    def press(self):
        self.held = True
        self.dx = self.dy = 0
        self.used = False
        self.mode = None
        self.vol_base = 0
        self.wheel_acc = 0
        self.m.divert_wheel(True)

    def release(self):
        self.held = False
        self.m.divert_wheel(False)
        if not self.used and self.mode is None and max(abs(self.dx), abs(self.dy)) < CLICK_SLOP:
            run("click")
        elif self.mode == "vertical" and not self.used:
            # Raw counts grow downwards. Decided on release, by where the
            # mouse ended up: moving back cancels.
            if self.dy <= -FLICK_DISTANCE:
                run("launcher")
            elif self.dy >= FLICK_DISTANCE:
                run("close")

    def buttons(self, pressed):
        if THUMB in pressed and not self.held:
            self.press()
        elif THUMB not in pressed and self.held:
            self.release()
        tilt = "left" if TILT_L in pressed else "right" if TILT_R in pressed else None
        if tilt and tilt != self.tilt:
            now = time.monotonic()
            self.wheel_mute = now + TILT_WHEEL_MUTE
            self.tilt_held = self.held
            if self.held:
                run(tilt)
                self.used = True
                self.tilt_next = now + TILT_REPEAT * 1.6
            else:
                self.side.emit(-1 if tilt == "left" else 1)
                self.tilt_next = now + SCROLL_DELAY
        elif not tilt and self.tilt:
            self.wheel_mute = time.monotonic() + TILT_WHEEL_MUTE
        self.tilt = tilt

    def timeout(self):
        if not self.tilt:
            return None
        return max(0.0, self.tilt_next - time.monotonic())

    def tick(self):
        if not self.tilt or time.monotonic() < self.tilt_next:
            return
        if self.tilt_held and self.held:
            run(self.tilt)
            self.tilt_next = time.monotonic() + TILT_REPEAT
        elif not self.tilt_held:
            self.side.emit(-1 if self.tilt == "left" else 1)
            self.tilt_next = time.monotonic() + SCROLL_REPEAT

    def move(self, dx, dy):
        if not self.held:
            return
        self.dx += dx
        self.dy += dy
        if self.mode is None and abs(self.dx) > VOLUME_START and abs(self.dx) > 2 * abs(self.dy):
            self.mode = "volume"
            self.vol_base = self.dx
        elif self.mode is None and abs(self.dy) > VOLUME_START and abs(self.dy) > 2 * abs(self.dx):
            self.mode = "vertical"  # up = launcher, down = close (on release)
        if self.mode == "volume":
            while self.dx - self.vol_base >= VOLUME_STEP:
                self.vol_base += VOLUME_STEP
                run("vol+")
            while self.vol_base - self.dx >= VOLUME_STEP:
                self.vol_base -= VOLUME_STEP
                run("vol-")

    def scroll(self, hires, delta):
        if not self.held:
            return
        now = time.monotonic()
        if now < self.wheel_mute or self.tilt:
            self.wheel_acc = 0
            return
        if now - self.wheel_last > WHEEL_QUIET:
            self.wheel_acc = 0
        self.wheel_last = now
        self.wheel_acc += delta
        unit = self.m.wheel_mult if hires else 1
        while self.wheel_acc >= unit:
            self.wheel_acc -= unit
            self.used = True
            run("up")
        while self.wheel_acc <= -unit:
            self.wheel_acc += unit
            self.used = True
            run("down")


def find_hidraw():
    for ue in sorted(glob.glob("/sys/class/hidraw/hidraw*/device/uevent")):
        try:
            text = open(ue).read()
        except OSError:
            continue
        if "DRIVER=logitech-hidpp-device" in text and "046D" in text.upper():
            node = "/dev/" + ue.split("/")[4]
            if os.access(node, os.R_OK | os.W_OK):
                yield node


def divert_all(mouse):
    mouse.divert(THUMB, True, raw_xy=True)
    for c in mouse.tilts:
        mouse.divert(c, True)


def serve(mouse, side):
    g = Gesture(mouse, side)
    divert_all(mouse)
    log("ready", f"dev={mouse.dev:#x} tilts={[hex(c) for c in mouse.tilts]}",
        f"wheel={'yes' if mouse.wheel else 'no'} x{getattr(mouse, 'wheel_mult', 0)}")
    last_check = time.monotonic()
    try:
        while True:
            t = g.timeout()
            r = select.select([mouse.fd], [], [], 30 if t is None else t)[0]
            g.tick()
            if not r and not mouse.pending:
                # Idle: re-assert the diversion, in case the mouse reset itself
                # (it forgets it when it powers off).
                if not g.held and time.monotonic() - last_check > 25:
                    last_check = time.monotonic()
                    try:
                        divert_all(mouse)
                    except TimeoutError:
                        pass  # asleep; it answers again once it wakes
                continue
            d = mouse.read()
            if d is None:
                continue
            feat, fn = d[2], d[3] >> 4
            if d[3] & 0x0F:  # a reply to someone else's request
                continue
            if feat == mouse.rc and fn == 0:
                pressed = {c for c in struct.unpack(">4H", d[4:12]) if c}
                log("buttons", [hex(c) for c in pressed])
                g.buttons(pressed)
            elif feat == mouse.rc and fn == 1:
                dx, dy = struct.unpack(">hh", d[4:8])
                g.move(dx, dy)
            elif mouse.wheel is not None and feat == mouse.wheel and fn == 0:
                hires = bool(d[4] & 0x10)
                (delta,) = struct.unpack(">h", d[5:7])
                log("wheel", hires, delta)
                g.scroll(hires, delta)
            elif feat == 0x41:  # (re)connected through a receiver
                divert_all(mouse)
    finally:
        try:
            if g.held:
                mouse.divert_wheel(False)
            for c in mouse.tilts:
                mouse.divert(c, False)
            mouse.divert(THUMB, False)
        except Exception:
            pass


def main():
    # Only one copy (niri starts it at login; a re-run replaces nothing).
    lock = open(os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "mouse-button.lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        log("already running")
        return
    signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
    side = SideScroll()
    while True:
        for node in find_hidraw():
            try:
                mouse = Mouse(node)
            except (OSError, HidppError, TimeoutError) as e:
                log(node, e)
                continue
            log("using", node)
            try:
                serve(mouse, side)
            except (OSError, HidppError, TimeoutError) as e:
                log("lost", node, e)
            finally:
                mouse.close()
        time.sleep(3)


if __name__ == "__main__":
    main()
