#!/usr/bin/env python3
"""Backend for the Settings app (quickshell/settings/).

  settings.py get                    everything the app shows, as JSON
  settings.py set KEY VALUE          change one setting (VALUE is JSON)
  settings.py save-displays          write the live display layout to config.kdl
  settings.py idle                   run swayidle with the saved timeouts (niri startup)
  settings.py materials              rewrite materials.kdl / kitty's material.conf

Where things go:
  input.* / keyboard.*   ~/.config/niri/settings.kdl (generated, included at
                         the end of config.kdl, so it overrides; niri reloads
                         it live). Values live in ~/.config/niri/settings.json.
  idle.*                 settings.json; swayidle is restarted with them
  defaults.<kind>        xdg-mime (mimeapps.list)
  fonts.*                gsettings + GTK settings.ini + kdeglobals
  wallpaper.colors       settings.json; theme.py reads it
  overview.*, animation.overview
                         settings.json; settings.kdl's overview block and
                         animations { overview-open-close }
  animation.workspace-switch
                         settings.json; written to settings.kdl as
                         animations { workspace-switch { ... } } (our niri
                         fork's outgoing/incoming timeline), replacing
                         config.kdl's. Absent = config.kdl's.
  materials              settings.json; the blur half goes to
                         ~/.config/niri/materials.kdl (layer/window rules,
                         live), the terminal's opacity to
                         ~/.config/kitty/material.conf (kitty reloads on
                         SIGUSR1); the look half is read by the shell
                         (services/Materials.qml)
"""
import configparser
import json
import os
import platform
import re
import shutil
import subprocess
import sys
from pathlib import Path

HOME = Path.home()
NIRI = HOME / ".config/niri"
STATE = NIRI / "settings.json"
KDL = NIRI / "settings.kdl"
CONFIG = NIRI / "config.kdl"
MATERIALS_KDL = NIRI / "materials.kdl"
KITTY_MATERIAL = HOME / ".config/kitty/material.conf"

# What niri does when settings.json doesn't say otherwise (= config.kdl).
INPUT_DEFAULTS = {
    "touchpad.tap": True, "touchpad.natural-scroll": False, "touchpad.dwt": True,
    "touchpad.drag": False, "touchpad.accel-speed": 0.0, "touchpad.scroll-factor": 1.0,
    "mouse.natural-scroll": False, "mouse.accel-speed": 0.0, "mouse.accel-profile": "flat",
    "mouse.scroll-factor": 1.0,
    "keyboard.repeat-delay": 600, "keyboard.repeat-rate": 25,
    # Our niri fork: the pointer crosses monitors by physical position
    # (LittleBigMouse-style); off writes `logical-monitor-crossing`.
    "pointer.physical-crossing": True,
}
IDLE_DEFAULTS = {"idle.lock": 10, "idle.screen-off": 15}   # minutes, 0 = never

# Workspace switch (Settings > Animations). The niri fork's own defaults for
# a track (SwitchTrack::outgoing/incoming in niri-config/src/animations.rs):
# only values that differ are written out.
TRACK_PAIRS = ["move-x", "move-y", "scale", "scale-x", "scale-y", "opacity", "corner-radius", "tilt-x", "tilt-y",
               "crop-top", "crop-bottom", "crop-left", "crop-right"]
NIRI_TRACK = {"start": 0, "end": 1, "curve": "ease-out-cubic", "on-top": False,
              **{k: [0, 0] for k in TRACK_PAIRS}, "scale": [1, 1], "scale-x": [1, 1], "scale-y": [1, 1],
              "opacity": [1, 1]}
NIRI_TRACKS = {"outgoing": {**NIRI_TRACK, "move-y": [0, -1]},
               "incoming": {**NIRI_TRACK, "move-y": [1, 0], "on-top": True}}
# What config.kdl's animations block says (keep the two in step): the old
# workspace slides off, then the new one slides in.
WS_SWITCH_DEFAULT = {
    "duration-ms": 350, "perspective": 1.5, "flip-going-up": True,
    "outgoing": {**NIRI_TRACKS["outgoing"], "end": 0.5, "curve": "ease-in-cubic"},
    "incoming": {**NIRI_TRACKS["incoming"], "start": 0.4},
}


def ws_switch_kdl(a):
    def num(v):
        return kdl_value(round(float(v), 4))
    out = ["    workspace-switch {",
           f"        duration-ms {int(a.get('duration-ms', 350))}"]
    if float(a.get("perspective", 1.5)) != 1.5:
        out.append(f"        perspective {num(a['perspective'])}")
    if not a.get("flip-going-up", True):
        out.append("        flip-going-up false")
    for name in ("outgoing", "incoming"):
        t, base = a.get(name, {}), NIRI_TRACKS[name]
        out.append(f"        {name} {{")
        for k in ("start", "end"):
            if float(t.get(k, base[k])) != base[k]:
                out.append(f"            {k} {num(t[k])}")
        if t.get("curve", base["curve"]) != base["curve"]:
            out.append(f"            curve {json.dumps(t['curve'])}")
        if bool(t.get("on-top", base["on-top"])) != base["on-top"]:
            out.append(f"            on-top {kdl_value(bool(t['on-top']))}")
        for k in TRACK_PAIRS:
            v = [float(x) for x in t.get(k, base[k])]
            if v != [float(x) for x in base[k]]:
                out.append(f"            {k} {num(v[0])} {num(v[1])}")
        out.append("        }")
    return out + ["    }"]


# Overview (Settings > Animations). niri's defaults; workspace-gap is the fork's.
OVERVIEW_DEFAULTS = {"overview.zoom": 0.5, "overview.workspace-gap": 0.1, "overview.shadow": True}
OVERVIEW_ANIM_DEFAULT = {"kind": "spring", "damping-ratio": 1.0, "stiffness": 800,
                         "duration-ms": 300, "curve": "ease-out-cubic"}


def overview_anim_kdl(a):
    if a.get("kind") == "easing":
        body = [f"        duration-ms {int(a.get('duration-ms', 300))}",
                f"        curve {json.dumps(a.get('curve', 'ease-out-cubic'))}"]
    else:
        # damping-ratio must be written as a float (1.0, not 1).
        body = [f"        spring damping-ratio={float(a.get('damping-ratio', 1.0)):.3f} "
                f"stiffness={int(a.get('stiffness', 800))} epsilon=0.0001"]
    return ["    overview-open-close {", *body, "    }"]

MIMES = {
    "browser": ["x-scheme-handler/http", "x-scheme-handler/https", "text/html"],
    "files": ["inode/directory"],
    "images": ["image/png", "image/jpeg", "image/gif", "image/webp"],
    "pdf": ["application/pdf"],
    "text": ["text/plain"],
    "video": ["video/mp4", "video/x-matroska", "video/webm"],
    "music": ["audio/mpeg", "audio/flac", "audio/ogg"],
    "email": ["x-scheme-handler/mailto"],
}


def load():
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {}


def save(s):
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(s, indent=1, sort_keys=True) + "\n")
    tmp.replace(STATE)


def run(*a, **kw):
    try:
        return subprocess.run(a, capture_output=True, text=True, timeout=10, **kw).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


# ---------------------------------------------------------------- niri input

def kdl_value(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return json.dumps(v)
    return f"{v:g}" if isinstance(v, float) else str(v)


def write_kdl(s, fork_options=True):
    groups = {}
    top = []
    for k, v in s.items():
        if k == "pointer.physical-crossing":
            if not v and fork_options:
                top.append("logical-monitor-crossing")
        elif k in INPUT_DEFAULTS:
            dev, prop = k.split(".", 1)
            groups.setdefault(dev, []).append((prop, v))
    lines = ["// Generated by the Settings app (quickshell/scripts/settings.py) from",
             "// settings.json. Included at the end of config.kdl, so these win.", ""]
    if groups or top:
        lines.append("input {")
        lines += [f"    {t}" for t in top]
        for dev, props in groups.items():
            lines.append(f"    {dev} {{")
            lines += [f"        {p} {kdl_value(v)}" for p, v in sorted(props)]
            lines.append("    }")
        lines.append("}")
    ov = [k for k in OVERVIEW_DEFAULTS if k in s and (fork_options or k != "overview.workspace-gap")]
    if ov:
        lines += ["", "overview {"]
        if "overview.zoom" in ov:
            lines.append(f"    zoom {kdl_value(round(float(s['overview.zoom']), 3))}")
        if "overview.workspace-gap" in ov:
            lines.append(f"    workspace-gap {kdl_value(round(float(s['overview.workspace-gap']), 3))}")
        if "overview.shadow" in ov and not s["overview.shadow"]:
            lines += ["    workspace-shadow {", "        off", "    }"]
        lines.append("}")
    anim = s.get("animation.workspace-switch") if fork_options else None
    ov_anim = s.get("animation.overview")
    if anim or ov_anim:
        lines += ["", "animations {"]
        if anim:
            lines += ws_switch_kdl(anim)
        if ov_anim:
            lines += overview_anim_kdl(ov_anim)
        lines.append("}")
    text = "\n".join(lines) + "\n"
    tmp = KDL.with_name(".settings.kdl.tmp")
    tmp.write_text(text)
    tmp.replace(KDL)
    # An older niri (not our fork) rejects the whole config over an
    # option it doesn't know: leave fork-only options out then.
    if (top or anim or "overview.workspace-gap" in ov) and fork_options and subprocess.run(["niri", "validate", "-c", str(CONFIG)], capture_output=True).returncode != 0:
        write_kdl(s, fork_options=False)


# ---------------------------------------------------------------- materials

# Same defaults as quickshell/services/Materials.qml (blur half only).
MATERIAL_DEFAULTS = {
    "light": {"radius": 24, "saturation": 1.8, "maxBrightness": 1, "minBrightness": 0, "noise": 0},
    "dark": {"radius": 24, "saturation": 1.6, "maxBrightness": 0.5, "minBrightness": 0, "noise": 0},
    "background": {"radius": 24, "saturation": 1.8, "maxBrightness": 1, "minBrightness": 0, "noise": 0},
}
SURFACE_DEFAULTS = {
    "launcher": "light", "results": "dark", "cc": "background", "tiles": "dark",
    "popouts": "dark", "notifs": "dark", "overlays": "dark", "dialogs": "dark",
    "picker": "light", "clips": "dark",
    "terminal": "dark", "settings": "dark", "firefox": "light", "bar": "dark",
}
# How niri finds each surface: layer-surface namespaces or window matches.
SURFACES = {
    "launcher": ("layer", ['namespace="^quickshell-launcher$"']),
    "results": ("layer", ['namespace="^quickshell-launcher-results$"']),
    "cc": ("layer", ['namespace="^quickshell-cc-backdrop$"']),
    "tiles": ("layer", ['namespace="^quickshell-cc$"']),
    "popouts": ("layer", ['namespace="^quickshell-popout$"']),
    "notifs": ("layer", ['namespace="^quickshell-notifs$"']),
    "overlays": ("layer", ['namespace="^quickshell-keys$"']),
    "picker": ("layer", ['namespace="^quickshell-picker$"']),
    "clips": ("layer", ['namespace="^quickshell-picker-clips$"']),
    "dialogs": ("layer", ['namespace="^quickshell-(quit|closews)$"']),
    "terminal": ("window", ['app-id="^kitty$"', 'app-id="^yazi(-chooser)?$"']),
    "settings": ("window", ['app-id=r#"^org\\.quickshell$"# title="^Settings$"']),
    "firefox": ("window", ['app-id=r#"firefox$"#']),
    "bar": ("layer", ['namespace="^quickshell-bar$"']),
}


def blur_strength(radius):
    """Blur radius in px -> niri's (passes, offset). Dual Kawase: each pass
    halves the image, so the radius is about offset * 2^passes."""
    import math
    r = max(2.0, float(radius))
    passes = min(6, max(1, round(math.log2(r / 3))))
    return passes, round(r / 2 ** passes, 2)


def fork_has_blur_strength():
    """Whether the running niri knows `blur-passes` (the fork, v26.04-13+).
    An older one rejects the whole config over an unknown option."""
    try:
        v = json.loads(run("niri", "msg", "-j", "version") or "{}")
    except ValueError:
        return False
    m = re.search(r"-(\d+)-g", v.get("compositor", ""))
    return bool(m) and int(m.group(1)) >= 13


def material_rules(mats, surfaces, strength=True):
    lines = ["// Generated by the Settings app (quickshell/scripts/settings.py) from",
             "// settings.json's \"materials\": each surface's blur, from its glass",
             "// material (light / dark / background). Included after config.kdl's own rules.", ""]
    for name, (kind, matches) in SURFACES.items():
        mat = surfaces[name]
        m = {**MATERIAL_DEFAULTS[mat]}
        m.update({k: v for k, v in mats.get(mat, {}).items() if k in m})
        opts = []
        if strength:
            passes, offset = blur_strength(m["radius"])
            opts += [f"blur-passes {passes}", f"blur-offset {offset:g}"]
        opts.append(f"saturation {float(m['saturation']):g}")
        opts.append(f"noise {float(m['noise']):g}")
        if float(m["maxBrightness"]) < 1:
            opts.append(f"max-brightness {float(m['maxBrightness']):g}")
        if float(m["minBrightness"]) > 0:
            opts.append(f"min-brightness {float(m['minBrightness']):g}")
        lines.append(f"// {name}: {mat}")
        lines.append(f"{kind}-rule {{")
        lines += [f"    match {x}" for x in matches]
        lines.append("    background-effect {")
        lines += [f"        {o}" for o in opts]
        lines.append("    }")
        lines.append("}")
    return "\n".join(lines) + "\n"


def write_materials(mats):
    surfaces = {**SURFACE_DEFAULTS, **mats.get("surfaces", {})}
    text = material_rules(mats, surfaces, strength=fork_has_blur_strength())
    if not MATERIALS_KDL.exists() or MATERIALS_KDL.read_text() != text:
        tmp = MATERIALS_KDL.with_name(".materials.kdl.tmp")
        tmp.write_text(text)
        tmp.replace(MATERIALS_KDL)
    # The terminal's own background: kitty draws it, so its tint is just
    # its opacity.
    op = float(mats.get("terminalOpacity", 0.86))
    kt = f"# Generated by quickshell/scripts/settings.py (Settings > Glass)\nbackground_opacity {op:g}\n"
    if not KITTY_MATERIAL.exists() or KITTY_MATERIAL.read_text() != kt:
        KITTY_MATERIAL.write_text(kt)
        run("pkill", "-USR1", "-x", "-u", str(os.getuid()), "kitty")


# ---------------------------------------------------------------- idle

def idle_cmd(s):
    lock = int(s.get("idle.lock", IDLE_DEFAULTS["idle.lock"]))
    off = int(s.get("idle.screen-off", IDLE_DEFAULTS["idle.screen-off"]))
    lock_sh = str(NIRI / "scripts/lock.sh")
    args = ["swayidle", "-w"]
    if lock > 0:
        args += ["timeout", str(lock * 60), lock_sh]
    if off > 0:
        args += ["timeout", str(off * 60), "niri msg action power-off-monitors"]
    args += ["before-sleep", lock_sh]
    return args


def restart_idle():
    run("pkill", "-x", "-u", str(os.getuid()), "swayidle")
    run("niri", "msg", "action", "spawn", "--", sys.executable, os.path.abspath(__file__), "idle")


# ---------------------------------------------------------------- default apps

def app_dirs():
    dirs = [HOME / ".local/share/applications", HOME / ".local/share/flatpak/exports/share/applications",
            Path("/var/lib/flatpak/exports/share/applications"), Path("/usr/local/share/applications"),
            Path("/usr/share/applications")]
    return [d for d in dirs if d.is_dir()]


def desktop_entries():
    """{id: {name, icon, mimes}} for visible apps (first one wins, like XDG)."""
    out = {}
    for d in app_dirs():
        for f in d.glob("*.desktop"):
            if f.name in out:
                continue
            cp = configparser.ConfigParser(interpolation=None, strict=False)
            try:
                cp.read(f, encoding="utf-8")
                e = cp["Desktop Entry"]
            except Exception:
                continue
            out[f.name] = {"name": e.get("Name", f.stem), "icon": e.get("Icon", ""),
                           "hidden": e.get("NoDisplay", "false") == "true" or e.get("Hidden", "false") == "true",
                           "mimes": [m for m in e.get("MimeType", "").split(";") if m]}
    return out


def defaults_info():
    entries = desktop_entries()
    res = {}
    for kind, mimes in MIMES.items():
        cur = run("xdg-mime", "query", "default", mimes[0])
        cands = [{"id": i, "name": e["name"], "icon": e["icon"]} for i, e in entries.items()
                 if not e["hidden"] and any(m in e["mimes"] for m in mimes)]
        if cur and cur not in [c["id"] for c in cands]:
            cands.append({"id": cur, "name": entries.get(cur, {}).get("name", cur.removesuffix(".desktop")),
                          "icon": entries.get(cur, {}).get("icon", "")})
        cands.sort(key=lambda c: c["name"].lower())
        res[kind] = {"current": cur, "options": cands}
    return res


# ---------------------------------------------------------------- fonts

def parse_gfont(v):
    v = v.strip().strip("'")
    m = re.match(r"(.*?)\s+(\d+(?:\.\d+)?)$", v)
    return (m.group(1), float(m.group(2))) if m else (v, 10.0)


def fonts_info():
    ui = parse_gfont(run("gsettings", "get", "org.gnome.desktop.interface", "font-name"))
    mono = parse_gfont(run("gsettings", "get", "org.gnome.desktop.interface", "monospace-font-name"))
    fams = sorted({f.split(",")[0].strip() for f in run("fc-list", ":", "family").splitlines() if f.strip()},
                  key=str.lower)
    monos = sorted({f.split(",")[0].strip() for f in run("fc-list", ":spacing=mono", "family").splitlines()
                    if f.strip()}, key=str.lower)
    return {"ui": ui[0], "uiSize": ui[1], "mono": mono[0], "monoSize": mono[1],
            "families": fams, "monoFamilies": monos}


def kde_font(family, size):
    return f"{family},{size:g},-1,5,400,0,0,0,0,0,0,0,0,0,0,1"


def set_fonts(kind, family, size):
    if kind == "ui":
        g = f"{family} {size:g}"
        run("gsettings", "set", "org.gnome.desktop.interface", "font-name", g)
        run("gsettings", "set", "org.gnome.desktop.interface", "document-font-name", g)
        for v in ("gtk-3.0", "gtk-4.0"):
            p = HOME / ".config" / v / "settings.ini"
            if p.exists():
                t = p.read_text()
                t = re.sub(r"^gtk-font-name=.*$", f"gtk-font-name={g}", t, flags=re.M) \
                    if "gtk-font-name=" in t else t.rstrip("\n") + f"\ngtk-font-name={g}\n"
                p.write_text(t)
        gtk2 = HOME / ".gtkrc-2.0"
        if gtk2.exists():
            gtk2.write_text(re.sub(r'^gtk-font-name=.*$', f'gtk-font-name="{g}"', gtk2.read_text(), flags=re.M))
        for key in ("font", "menuFont", "toolBarFont"):
            run("kwriteconfig6", "--file", "kdeglobals", "--group", "General", "--key", key, kde_font(family, size))
        run("kwriteconfig6", "--file", "kdeglobals", "--group", "WM", "--key", "activeFont", kde_font(family, size))
        run("kwriteconfig6", "--file", "kdeglobals", "--group", "General", "--key", "smallestReadableFont",
            kde_font(family, max(6, size - 1)))
    else:
        run("gsettings", "set", "org.gnome.desktop.interface", "monospace-font-name", f"{family} {size:g}")
        run("kwriteconfig6", "--file", "kdeglobals", "--group", "General", "--key", "fixed", kde_font(family, size))


# ---------------------------------------------------------------- displays

def save_displays():
    """Rewrite scale / position / mode of each output block in config.kdl to
    what niri runs now; add blocks for outputs it doesn't have. Validated,
    and put back if niri rejects it."""
    outs = json.loads(run("niri", "msg", "-j", "outputs") or "{}")
    text = old = CONFIG.read_text()
    for name, o in outs.items():
        lg = o.get("logical")
        body = []
        if lg is None:
            body.append("    off")
        else:
            if o.get("current_mode") is not None:
                m = o["modes"][o["current_mode"]]
                body.append(f'    mode "{m["width"]}x{m["height"]}@{m["refresh_rate"] / 1000:.3f}"')
            body.append(f"    scale {lg['scale']:g}")
            body.append(f"    position x={lg['x']} y={lg['y']}")
        block = f'output "{name}" {{\n' + "\n".join(body) + "\n}"
        pat = re.compile(r'^output "' + re.escape(name) + r'" \{.*?^\}', re.S | re.M)
        if pat.search(text):
            text = pat.sub(lambda _: block, text, count=1)
        else:
            i = text.index("\nlayout {")
            text = text[:i] + "\n" + block + "\n" + text[i:]
    if text == old:
        return "unchanged"
    CONFIG.write_text(text)
    r = subprocess.run(["niri", "validate", "-c", str(CONFIG)], capture_output=True, text=True)
    if r.returncode != 0:
        CONFIG.write_text(old)
        return "invalid"
    return "saved"


# ---------------------------------------------------------------- about

def about_info():
    osr = {}
    try:
        for l in Path("/etc/os-release").read_text().splitlines():
            if "=" in l:
                k, v = l.split("=", 1)
                osr[k] = v.strip('"')
    except OSError:
        pass
    cpu = ""
    try:
        cpu = next(l.split(":", 1)[1].strip() for l in open("/proc/cpuinfo") if l.startswith("model name"))
    except (OSError, StopIteration):
        pass
    mem = 0
    try:
        mem = int(next(l.split()[1] for l in open("/proc/meminfo") if l.startswith("MemTotal")))
    except (OSError, StopIteration):
        pass
    gpu = ", ".join(re.sub(r"^.*?: ", "", l) for l in run("lspci").splitlines()
                    if re.search(r"VGA|3D|Display", l))
    model = ""
    for f in ("/sys/class/dmi/id/sys_vendor", "/sys/class/dmi/id/product_name"):
        try:
            model += Path(f).read_text().strip() + " "
        except OSError:
            pass
    try:
        up = float(Path("/proc/uptime").read_text().split()[0])
    except OSError:
        up = 0
    disk = shutil.disk_usage(str(HOME))
    return {
        "hostname": platform.node(), "model": model.strip(), "os": osr.get("PRETTY_NAME", "Linux"),
        "kernel": platform.release(), "cpu": cpu, "memoryGb": round(mem / 1024 / 1024, 1), "gpu": gpu,
        "niri": run("niri", "--version"), "quickshell": run("qs", "--version").splitlines()[0] if run("qs", "--version") else "",
        "uptimeH": round(up / 3600, 1), "diskFreeGb": round(disk.free / 1e9), "diskTotalGb": round(disk.total / 1e9),
    }


# ---------------------------------------------------------------- time zone

ZONEINFO = Path("/usr/share/zoneinfo")
# Which city names a merged entry (zones with the same clock) leads with.
ZONE_LEADS = [
    "America/Los_Angeles", "America/Denver", "America/Phoenix", "America/Chicago", "America/New_York",
    "America/Halifax", "America/Sao_Paulo", "America/Mexico_City", "America/Bogota", "America/Anchorage",
    "Pacific/Honolulu", "Europe/London", "Europe/Paris", "Europe/Berlin", "Europe/Athens", "Europe/Moscow",
    "Europe/Istanbul", "Africa/Cairo", "Africa/Lagos", "Africa/Johannesburg", "Africa/Nairobi", "Asia/Dubai",
    "Asia/Karachi", "Asia/Kolkata", "Asia/Dhaka", "Asia/Bangkok", "Asia/Shanghai", "Asia/Hong_Kong",
    "Asia/Singapore", "Asia/Taipei", "Asia/Tokyo", "Asia/Seoul", "Australia/Sydney", "Australia/Brisbane",
    "Australia/Adelaide", "Australia/Perth", "Pacific/Auckland",
]


def zone_signature(name, year_start):
    """The zone's UTC offset twice a month for a year: zones with the same
    signature show the same clock all year (same offset, same DST dates)."""
    from datetime import datetime, timedelta
    from zoneinfo import ZoneInfo
    z = ZoneInfo(name)
    return tuple(int((year_start + timedelta(days=d)).astimezone(z).utcoffset().total_seconds())
                 for d in range(0, 366, 7))


def utc_label(seconds):
    sign = "+" if seconds >= 0 else "−"
    h, m = divmod(abs(seconds) // 60, 60)
    return f"UTC{sign}{h}" + (f":{m:02d}" if m else "")


def time_info():
    from datetime import datetime, timezone
    from zoneinfo import ZoneInfo
    countries = {}
    for line in (ZONEINFO / "iso3166.tab").read_text().splitlines():
        if line and not line.startswith("#"):
            cc, name = line.split("\t")[:2]
            countries[cc] = name
    zones = {}   # zone -> (countries, comment)
    for line in (ZONEINFO / "zone1970.tab").read_text().splitlines():
        if line and not line.startswith("#"):
            f = line.split("\t")
            zones[f[2]] = ([countries.get(c, c) for c in f[0].split(",")], f[3] if len(f) > 3 else "")
    for line in (ZONEINFO / "zone.tab").read_text().splitlines():   # per-country zones (Shanghai, Vancouver, ...)
        if line and not line.startswith("#"):
            f = line.split("\t")
            c, comment = countries.get(f[0], f[0]), f[3] if len(f) > 3 else ""
            if f[2] in zones:
                if c not in zones[f[2]][0]:
                    zones[f[2]][0].append(c)
            else:
                zones[f[2]] = ([c], comment)
    now = datetime.now(timezone.utc)
    start = now.replace(hour=12, minute=0, second=0, microsecond=0)
    groups = {}
    for name in zones:
        try:
            groups.setdefault(zone_signature(name, start), []).append(name)
        except Exception:
            continue
    city = lambda z: z.rsplit("/", 1)[-1].replace("_", " ")
    lead_rank = {z: i for i, z in enumerate(ZONE_LEADS)}
    out = []
    for members in groups.values():
        members.sort(key=lambda z: (lead_rank.get(z, len(lead_rank)), city(z)))
        lead = members[0]
        here = now.astimezone(ZoneInfo(lead))
        off = int(here.utcoffset().total_seconds())
        abbr = here.tzname() if here.tzname() and here.tzname()[0].isalpha() else ""
        names = [city(z) for z in members]
        shown = ", ".join(names[:2]) + (f" +{len(names) - 2}" if len(names) > 2 else "")
        cs = sorted({c for z in members for c in zones[z][0]})
        search = " ".join(names + cs + [zones[z][1] for z in members] + members
                          + [abbr, utc_label(off), utc_label(off).replace("UTC", "GMT")])
        out.append({"id": lead, "name": f"{shown} · {utc_label(off)}" + (f" · {abbr}" if abbr else ""),
                    "search": search, "offset": off})
    out.sort(key=lambda o: (o["offset"], o["name"]))
    try:
        cur = os.readlink("/etc/localtime").split("zoneinfo/", 1)[1]
    except (OSError, IndexError):
        cur = "UTC"
    try:
        sig = zone_signature(cur, start)
        current = sorted(groups[sig], key=lambda z: (lead_rank.get(z, len(lead_rank)), city(z)))[0] if sig in groups else cur
    except Exception:
        current = cur
    try:
        state = json.loads((HOME / ".local/state/auto-timezone.json").read_text())
    except (OSError, ValueError):
        state = {}
    return {
        "zones": out, "current": current, "zone": cur,
        "state": state,
        "ruleInstalled": Path("/etc/polkit-1/rules.d/50-timezone.rules").exists(),
        "geoclueAllowed": Path("/etc/geoclue/conf.d/90-auto-timezone.conf").exists(),
        "cityList": any(Path(d, "GWeather-4.0.typelib").exists()
                        for d in ("/usr/lib64/girepository-1.0", "/usr/lib/girepository-1.0")),
    }


def poke_auto_timezone():
    subprocess.run(["pkill", "-USR1", "-f", "niri/scripts/auto-timezone.py"])


# ---------------------------------------------------------------- main

def get():
    s = load()
    vals = {**INPUT_DEFAULTS, **IDLE_DEFAULTS, "wallpaper.colors": True, "time.auto-timezone": True}
    vals.update(s)
    vals.setdefault("animation.workspace-switch", WS_SWITCH_DEFAULT)
    for k, v in OVERVIEW_DEFAULTS.items():
        vals.setdefault(k, v)
    vals.setdefault("animation.overview", OVERVIEW_ANIM_DEFAULT)
    vals["animation.custom"] = "animation.workspace-switch" in s
    return {"values": vals, "defaults": defaults_info(), "fonts": fonts_info(), "about": about_info(),
            "time": time_info()}


def set_value(key, value):
    s = load()
    if key in INPUT_DEFAULTS:
        if value == INPUT_DEFAULTS[key]:
            s.pop(key, None)
        else:
            s[key] = value
        save(s)
        write_kdl(s)
    elif key == "overview.reset":
        for k in [*OVERVIEW_DEFAULTS, "animation.overview"]:
            s.pop(k, None)
        save(s)
        write_kdl(s)
    elif key in OVERVIEW_DEFAULTS or key == "animation.overview":
        if value is None or value == OVERVIEW_DEFAULTS.get(key):
            s.pop(key, None)
        else:
            s[key] = value
        save(s)
        write_kdl(s)
    elif key == "animation.workspace-switch":
        if value:
            s[key] = value
        else:
            s.pop(key, None)            # back to config.kdl's
        save(s)
        write_kdl(s)
    elif key in IDLE_DEFAULTS:
        s[key] = int(value)
        save(s)
        restart_idle()
    elif key == "wallpaper.colors":
        s[key] = bool(value)
        save(s)
        theme = NIRI / "scripts/theme.py"
        if value:
            try:
                st = json.loads((HOME / ".local/state/wallpaper.json").read_text())
                r = next(iter(st.get("renders", {}).values()), None)
                img = r["file"] if r else st.get("current")
                if img:
                    subprocess.run([sys.executable, str(theme), "apply", img])
            except (OSError, ValueError):
                pass
        else:
            subprocess.run([sys.executable, str(theme), "clear"])
    elif key == "materials":
        s["materials"] = value
        save(s)
        write_materials(value)
    elif key == "time.auto-timezone":
        s[key] = bool(value)
        save(s)
        if value:
            poke_auto_timezone()       # check now
    elif key == "time.zone":
        # Picking one by hand turns the automatic one off (or it'd change it back).
        s["time.auto-timezone"] = False
        save(s)
        # Asks for the password (polkit dialog) without ~/dotfiles/system/polkit's rule.
        r = subprocess.run(["timedatectl", "set-timezone", str(value)], capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(r.stderr.strip() or "couldn't set the time zone")
    elif key.startswith("defaults."):
        kind = key.split(".", 1)[1]
        run("xdg-mime", "default", value, *MIMES[kind])
    elif key in ("fonts.ui", "fonts.mono"):
        set_fonts(key.split(".", 1)[1], value["family"], float(value["size"]))
    else:
        sys.exit(f"unknown setting {key}")


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "get"
    if cmd == "get":
        print(json.dumps(get()))
    elif cmd == "set":
        set_value(sys.argv[2], json.loads(sys.argv[3]))
    elif cmd == "save-displays":
        print(save_displays())
    elif cmd == "materials":            # regenerate (niri startup, after a niri upgrade)
        write_materials(load().get("materials", {}))
    elif cmd == "idle":
        os.execvp("swayidle", idle_cmd(load()))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
