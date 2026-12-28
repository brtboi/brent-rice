#!/usr/bin/env python3
"""Sets the time zone from where the laptop is (Settings > Date & time >
"Set time zone automatically", on by default).

Checks at login, whenever the network connects, every 2 hours, and on SIGUSR1
(Settings turning it on). Asks geoclue for the location (nearby Wi-Fi first,
BeaconDB; else the IP address) and maps it to the nearest city's time zone
(GWeather's city list, libgweather4; without it nothing changes).

A VPN makes the IP address say the VPN server's country, so while one is up
only a Wi-Fi fix (accurate to a few km) counts. A fix that isn't trusted
changes nothing; Settings shows why.

Needs (once, see ~/dotfiles/system/):
  /etc/polkit-1/rules.d/50-timezone.rules        set the zone without a password
  /etc/geoclue/conf.d/90-auto-timezone.conf      geoclue lets us ask
State for Settings: ~/.local/state/auto-timezone.json

  auto-timezone.py           run (started by niri)
  auto-timezone.py --once -v check once, print what happens, don't change anything
"""
import fcntl, json, os, select, signal, subprocess, sys, time
from pathlib import Path

ONCE = "--once" in sys.argv
VERBOSE = "-v" in sys.argv or ONCE
HOME = Path.home()
SETTINGS = HOME / ".config/niri/settings.json"
STATE = HOME / ".local/state/auto-timezone.json"

WIFI_ACCURACY = 5_000      # m: a fix this good came from Wi-Fi, trust it even on a VPN
IP_ACCURACY = 150_000      # m: worse than this tells us nothing
PERIOD = 2 * 3600          # s between checks with nothing happening
SETTLE = 8                 # s after the network connects before checking


def log(*a):
    if VERBOSE:
        print(*a, flush=True)


def enabled():
    try:
        return json.loads(SETTINGS.read_text()).get("time.auto-timezone", True)
    except (OSError, ValueError):
        return True


def current_zone():
    try:
        return os.readlink("/etc/localtime").split("zoneinfo/", 1)[1]
    except (OSError, IndexError):
        return ""


def write_state(**kw):
    kw["checked"] = int(time.time())
    STATE.parent.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(kw))
    tmp.replace(STATE)


# ------------------------------------------------------------------ VPN

def vpn_up():
    try:
        out = subprocess.run(["nmcli", "-t", "-f", "TYPE", "connection", "show", "--active"],
                             capture_output=True, text=True, timeout=5).stdout
        if any(t in ("vpn", "wireguard", "tun") for t in out.split()):
            return True
    except (OSError, subprocess.TimeoutExpired):
        pass
    # VPN apps that bring up their own interface (Clash/Mihomo "Meta", sing-box,
    # Tailscale, OpenVPN, WireGuard tools).
    for iface in os.listdir("/sys/class/net"):
        if iface.startswith(("tun", "tap", "wg", "utun", "tailscale", "Meta", "mihomo", "sing", "clash", "ppp")):
            if (Path("/sys/class/net") / iface / "operstate").read_text().strip() != "down":
                return True
    return False


# ------------------------------------------------------------------ location

def locate(timeout=30):
    """(lat, lon, accuracy in m) from geoclue, or None."""
    from gi.repository import Gio, GLib
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM)
    mgr = Gio.DBusProxy.new_sync(bus, 0, None, "org.freedesktop.GeoClue2",
                                 "/org/freedesktop/GeoClue2/Manager", "org.freedesktop.GeoClue2.Manager")
    (path,) = mgr.call_sync("GetClient", None, 0, 5000, None).unpack()
    client = Gio.DBusProxy.new_sync(bus, 0, None, "org.freedesktop.GeoClue2", path,
                                    "org.freedesktop.GeoClue2.Client")
    props = lambda name, value: client.call_sync(
        "org.freedesktop.DBus.Properties.Set",
        GLib.Variant("(ssv)", ("org.freedesktop.GeoClue2.Client", name, value)), 0, 5000, None)
    props("DesktopId", GLib.Variant("s", "auto-timezone"))
    props("RequestedAccuracyLevel", GLib.Variant("u", 8))  # EXACT: lets it use Wi-Fi
    found = []
    loop = GLib.MainLoop()

    def on_signal(_proxy, _sender, signal_name, params):
        if signal_name != "LocationUpdated":
            return
        loc = Gio.DBusProxy.new_sync(bus, 0, None, "org.freedesktop.GeoClue2", params.unpack()[1],
                                     "org.freedesktop.GeoClue2.Location")
        lat = loc.get_cached_property("Latitude").unpack()
        lon = loc.get_cached_property("Longitude").unpack()
        acc = loc.get_cached_property("Accuracy").unpack()
        found.append((lat, lon, acc))
        # Keep listening briefly: a Wi-Fi fix often follows a first IP one.
        if acc <= WIFI_ACCURACY:
            loop.quit()
        else:
            GLib.timeout_add_seconds(6, loop.quit)

    client.connect("g-signal", on_signal)
    client.call_sync("Start", None, 0, 10000, None)
    GLib.timeout_add_seconds(timeout, loop.quit)
    loop.run()
    try:
        client.call_sync("Stop", None, 0, 5000, None)
    except GLib.Error:
        pass
    return min(found, key=lambda f: f[2]) if found else None


# ------------------------------------------------------------------ zone

def zone_for(lat, lon):
    """(zone, city, how) for a place."""
    try:
        import gi
        gi.require_version("GWeather", "4.0")
        from gi.repository import GWeather
        city = GWeather.Location.get_world().find_nearest_city(lat, lon)
        tz = city.get_timezone_str() if city else None
        if tz:
            return tz, city.get_name(), "city"
    except (ImportError, ValueError, AttributeError):
        pass
    # Without GWeather's city list there's only the ~400 zone cities, and the
    # nearest is too often across a border (Seattle -> Vancouver, Beijing ->
    # Pyongyang): don't guess.
    return None, None, "no city list"


# ------------------------------------------------------------------ check

def check():
    if not enabled():
        log("automatic time zone is off")
        return
    vpn = vpn_up()
    try:
        fix = locate()
    except Exception as e:  # geoclue missing / not allowed / D-Bus trouble
        log("geoclue:", e)
        allowed = Path("/etc/geoclue/conf.d/90-auto-timezone.conf").exists()
        write_state(ok=False, note="Location service not set up" if not allowed else "Couldn't get a location")
        return
    if not fix:
        write_state(ok=False, note="Couldn't find where you are")
        log("no fix")
        return
    lat, lon, acc = fix
    source = "wifi" if acc <= WIFI_ACCURACY else "ip"
    log(f"fix {lat:.3f},{lon:.3f} ±{acc / 1000:.1f} km ({source}), vpn={vpn}")
    if source == "ip" and (vpn or acc > IP_ACCURACY):
        write_state(ok=False, source=source, vpn=vpn,
                    note="VPN on and no Wi-Fi match: left as is" if vpn else "Location too rough: left as is")
        return
    zone, city, how = zone_for(lat, lon)
    if zone is None:
        write_state(ok=False, source=source, vpn=vpn,
                    note="Needs the city list: sudo dnf install libgweather4")
        log("no city list (libgweather4)")
        return
    cur = current_zone()
    log(f"zone {zone} (near {city}, by {how}); current {cur}")
    write_state(ok=True, zone=zone, city=city, source=source, vpn=vpn)
    if zone == cur or ONCE:
        return
    r = subprocess.run(["timedatectl", "--no-ask-password", "set-timezone", zone],
                       capture_output=True, text=True)
    if r.returncode != 0:
        log("timedatectl:", r.stderr.strip())
        write_state(ok=False, zone=zone, city=city, source=source, vpn=vpn,
                    note="Not allowed to change the time zone (see Settings)")
        return
    subprocess.Popen(["notify-send", "-a", "Clock", "-i", "schedule", "Time zone changed",
                      f"{city} · {zone.replace('_', ' ')}"],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def main():
    if ONCE:
        check()
        return
    lock = open(os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "auto-timezone.lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return
    due = [time.monotonic() + 5]  # first check shortly after login
    signal.signal(signal.SIGUSR1, lambda *a: due.__setitem__(0, time.monotonic()))
    signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
    # NetworkManager's state changes: check a little after each new connection.
    mon = subprocess.Popen(["nmcli", "monitor"], stdout=subprocess.PIPE, text=True, bufsize=1)
    while True:
        wait = max(0.0, due[0] - time.monotonic())
        try:
            ready = select.select([mon.stdout], [], [], wait)[0]
        except InterruptedError:
            continue
        if ready:
            line = mon.stdout.readline()
            if not line:  # nmcli exited: carry on with the timer only
                mon.wait()
                mon = subprocess.Popen(["sleep", "infinity"], stdout=subprocess.PIPE, text=True)
                continue
            if "connected" in line and "disconnected" not in line:
                due[0] = min(due[0], time.monotonic() + SETTLE)
            continue
        try:
            check()
        except Exception as e:
            log("check failed:", e)
        due[0] = time.monotonic() + PERIOD


if __name__ == "__main__":
    main()
