# brent-rice

A niri (scrollable-tiling Wayland compositor) desktop on Fedora, with a custom
Quickshell shell and a patched niri.

- **Frosted glass everywhere:** the bar, launcher, control center and menus blur
  what's behind them, and the colors follow your wallpaper (matugen).
- **Launcher:** apps, settings, calculator and unit math, all from a tap of Super.
- **Control center:** Wi-Fi, Bluetooth, sound per app, display, power, KDE Connect.
- **Bar:** workspaces, window pills (right-click menu, middle-click close), now playing
  with a live spectrum, mic, camera and screen-sharing privacy indicators, tray, notifications.
- **Settings app (Super+I):** network, display arrangement, mouse & touchpad, keyboard,
  fonts, date & time and more, without leaving niri.
- **Wallpaper picker and editor:** crop, brightness, warmth and so on, with undo; the
  whole shell recolors when it's set.
- **Snipping tool, clipboard history, emoji & symbol picker, and a shortcut viewer**
  (Super+/) that shows what's free while you hold modifiers.
- **Window snapping:** halves, thirds and quarters on Super+Shift+arrows, with the
  neighbour filling the rest.
- **Mouse thumb button:** the Logitech M720's side button works like a Windows key,
  with gestures for volume, launcher and close.
- **Automatic time zone** from your location, so the clock follows you when you travel.
- **Lock screen, notifications and a force-quit dialog**, all drawn by the shell.

## You need the niri fork

This config uses settings and actions that stock niri doesn't have, so with Fedora's
niri, `config.kdl` won't validate and parts of the shell won't work. Build the fork:

```sh
git clone -b mine https://github.com/brtboi/niri ~/src/niri
cd ~/src/niri && cargo build --release
install -Dm755 target/release/niri ~/.local/bin/niri
```

What the fork adds:

- **Glass blur:** `background-effect` options for the frosted panels:
  feather, min/max-brightness, blur-passes/blur-offset, rounded per-piece regions,
  and blur kept through animations.
- **Screen magnifier:** toggle-magnifier, magnifier-zoom-in/out, and a MagnifierChanged event.
- **TouchpadHoldStarted event:** resting fingers on the touchpad stops scroll momentum in Qt apps.
- **Monitors:** the pointer crosses between monitors by their physical position, and
  windows slide across when moved to another monitor.
- **Window motion:** windows are carried across workspaces, columns shrink and shake
  when reordered, and windows lift while being dragged.

`niri.service` starts it through `niri/scripts/niri-launch.sh`, which uses
`~/.local/bin/niri` if it's there, else Fedora's `/usr/bin/niri`. To fall back to stock
niri without deleting anything, run `touch ~/.local/state/niri-stock`.

## Install

```sh
./install.sh --packages   # dnf install packages.txt, then symlink configs into ~/.config
./install.sh              # symlink only
```

Log out and pick **niri** from the session menu on the login screen. Everything
(Quickshell, swayidle…) is started from `niri/config.kdl` via `spawn-at-startup`.

## Layout

| path                 | what                                                    |
|----------------------|---------------------------------------------------------|
| `niri/config.kdl`    | compositor settings (input, gaps, autostart, theme env) |
| `niri/binds.kdl`     | all key bindings (included from config.kdl)             |
| `niri/scripts/niri-snap.py` | Super+Shift+J/L/I/K snap sizing                     |
| `niri/scripts/niri-apps.py` | Super+D duplicate, Super+Shift+T reopen             |
| `keyd/default.conf`  | Caps nav layer + "tap Super" → launcher (`./install.sh --keyd`) |
| `quickshell`        | bar, launcher, control center, notifications, lock screen |
| `kitty`, `yazi`      | terminal, file manager (Mod+Y)                          |
| `niri/scripts/mouse-button.py` | Logitech M720 thumb button (see below)        |
| `niri/scripts/auto-timezone.py` | sets the time zone from location            |
| `system/`            | polkit rule + geoclue entry for auto time zone (copy into /etc once) |
| `waybar`, `fuzzel`   | old bar and launcher, kept as a fallback                |

## Key bindings (Super+/ shows them on screen)

| keys | action |
|------|--------|
| tap Super | launcher (in overview: open selected window + launcher) |
| Super+Tab | overview |
| Alt+Tab | recent-windows switcher |
| Super+←/→ , ↑/↓ | focus column / window-or-workspace |
| Super+Home/End | first / last column |
| Super+Alt+arrows | move window (up/down crosses workspaces) |
| Super+Alt+Home/End | move column to start / end |
| Super+Shift+J/L (or ←/→) | snap: L¼ L⅓ L½ full R½ R⅓ R¼, neighbour fills the rest |
| Super+Shift+I/K (or ↑/↓) | snap: top½ / full / bottom½, right neighbour fills the other half |
| Super+1…9 | go to column N |
| Super+Shift+1…9 | go to workspace N |
| Super+Alt+1…9 | move column to position N |
| Super+Alt+Shift+1…9 | move column to workspace N |
| Super+W | close window |
| Super+Q | force quit the app (kills its process); press twice, anything else cancels |
| Super+Shift+W | close the workspace and all its windows (and its partner on the other monitor); asks first if it has windows, press twice |
| Super+B | wallpaper picker: ←/→ browse, E edit (↑↓ rows: brightness, contrast, saturation, warmth, crop, rotate/flip; drag/scroll to crop), Ctrl+Z/Y undo/redo, Enter sets it and recolors the shell and window border |
| Super+I | Settings: network, Bluetooth, sound, display, wallpaper, mouse & touchpad, keyboard, power, default apps, fonts, about (More settings → KDE System Settings) |
| Super+Shift+T | reopen last closed app |
| Super+D | duplicate window (new window of the app, same width, to the right) |
| Super+Return | Konsole |
| Super+E | Dolphin |
| Super+F / Super+Shift+F | maximize column / fullscreen |
| Super+R | cycle width ⅓ ½ ⅔ |
| Super+C | center column |
| Super+G | float / tile |
| Super+V | clipboard history (click / Enter pastes, Shift copies, Del removes) |
| Super+. | emoji & symbols (click / Enter types it, right click copies); Home / End switch between clipboard, emoji and math; drag to move |
| Super+- / Super+= | width −/+10% |
| Super+/ | all system shortcuts: search, hold modifiers to see what's free |
| Print / Super+Shift+S | snip: drag = selection, Space = whole screen, W = focused window, Tab = settings (clipboard + save folder) |
| Ctrl+Print / Alt+Print | snip the whole screen / focused window right away |
| Super+Alt+L | lock |
| Super+Shift+E | log out |

## Mouse thumb button (Logitech M720)

`niri/scripts/mouse-button.py` talks HID++ to the mouse directly (no Logi app; disable
Open Logi's agent if it's installed, it grabs the mouse).

| gesture | action |
|---------|--------|
| click | overview |
| hold + scroll up/down | window-or-workspace up/down |
| hold + tilt wheel left/right | column left/right |
| hold + move sideways | volume |
| hold + move up, let go | launcher |
| hold + move down, let go | close window |

## Notes

- Auto time zone needs `libgweather4` plus the files in `system/`:
  `sudo install -m644 system/polkit/50-timezone.rules /etc/polkit-1/rules.d/` and
  `sudo install -Dm644 system/geoclue/90-auto-timezone.conf /etc/geoclue/conf.d/`.
  Without them, pick a zone in Settings > Date & time.

- Wallpaper & theme: put images in `~/Pictures/Wallpapers` and pick with
  Super+B. the shell draws it (`overlays/WallpaperLayer.qml`, so switching
  is instant), and `niri/scripts/wallpaper.py` keeps per-screen renders (crops and the choice live in `~/.local/state/wallpaper.json`), and
  `niri/scripts/theme.py` takes colors from it with matugen (`dnf install
  matugen`) for the shell and niri's focus ring only; apps keep their own colors.
- Edits to `niri/config.kdl` reload live; run `niri validate` to check syntax.
- Output scaling: `niri msg outputs`, then add an `output` block in `config.kdl`.
- keyd remaps happen below the compositor, so they work the same in niri and KDE.
  A Super tap sends Super then F18; KDE reacts to the Super tap, niri to F18.
- Touchpad/mouse/keyboard settings for niri live in `niri/config.kdl` (`input {}`):
  KDE's System Settings can only change them under KWin.
- Cursors: Windows' own (Aero). `cursors/windows-cursors` converts them from the
  Windows partition (`/run/media/$USER/OS/Windows/Cursors`) into
  `~/.local/share/icons/Windows`; the images aren't in this repo. Rerun it on a new
  install, with the Windows partition mounted. GTK/KDE apps are pointed at it with
  `gsettings set org.gnome.desktop.interface cursor-theme Windows` and
  `kwriteconfig6 --file kcminputrc --group Mouse --key cursorTheme Windows`.
