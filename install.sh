#!/usr/bin/env bash
# Symlink these configs into ~/.config. Existing non-symlink files are moved to *.bak.
# Usage: ./install.sh            (link configs only)
#        ./install.sh --packages (also dnf install packages.txt; needs sudo)
#        ./install.sh --keyd     (also install keyd/default.conf to /etc/keyd; needs sudo)
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"

if [[ "${1:-}" == "--packages" ]]; then
    sudo dnf install -y $(grep -v '^\s*#' "$DIR/packages.txt")
fi

if [[ "${1:-}" == "--keyd" ]]; then
    keyd check "$DIR/keyd/default.conf"
    sudo cp "$DIR/keyd/default.conf" /etc/keyd/default.conf
    sudo keyd reload
fi

link() {
    local src="$DIR/$1" dst="$HOME/.config/$1"
    if [[ -e "$dst" && ! -L "$dst" ]]; then
        mv "$dst" "$dst.bak.$(date +%s)"
        echo "backed up existing $dst"
    fi
    ln -sfn "$src" "$dst"
    echo "linked $dst -> $src"
}

for d in niri waybar fuzzel quickshell kitty yazi fcitx5; do link "$d"; done

# niri.service runs niri/scripts/niri-launch.sh (the fork if built, else Fedora's).
mkdir -p "$HOME/.config/systemd/user"
ln -sfn "$DIR/systemd/niri.service.d" "$HOME/.config/systemd/user/niri.service.d"

# App launcher entry for yazi (opens it in kitty).
mkdir -p "$HOME/.local/share/applications"
ln -sfn "$DIR/yazi/yazi.desktop" "$HOME/.local/share/applications/yazi.desktop"
mkdir -p "$HOME/.local/bin"
ln -sfn "$DIR/yazi/yazi-open.sh" "$HOME/.local/bin/yazi-open"
# Folders open in yazi.
xdg-mime default yazi.desktop inode/directory
# Open/save dialogs are yazi too, once xdg-desktop-portal-termfilechooser is
# built and installed (see portal/niri-portals.conf).
mkdir -p "$HOME/.config/xdg-desktop-portal"
ln -sfn "$DIR/portal/niri-portals.conf" "$HOME/.config/xdg-desktop-portal/niri-portals.conf"
ln -sfn "$DIR/portal/termfilechooser" "$HOME/.config/xdg-desktop-portal-termfilechooser"
# Electron apps: launch with Wayland input-method support (fcitx5 Pinyin).
# Desktop overrides for VS Code and Slack; Discord's Flatpak reads a flags
# file (copied: the sandbox can't follow a symlink into ~/dotfiles).
for f in com.microsoft.VSCode.desktop com.slack.Slack.desktop; do
    ln -sfn "$DIR/applications/$f" "$HOME/.local/share/applications/$f"
done
# Default browser: links from other apps open in Firefox on this workspace.
ln -sfn "$DIR/applications/firefox-here.desktop" "$HOME/.local/share/applications/firefox-here.desktop"
xdg-settings set default-web-browser firefox-here.desktop 2>/dev/null
mkdir -p "$HOME/.var/app/com.discordapp.Discord/config"
cp "$DIR/applications/discord-flags.conf" "$HOME/.var/app/com.discordapp.Discord/config/discord-flags.conf"
# fcitx5 add-on: typing ( [ { " ' ` with text selected wraps it (needs
# fcitx5-devel to build).
command -v pkg-config >/dev/null && pkg-config --exists Fcitx5Core && "$DIR/fcitx5/wrapselection/build.sh"
mkdir -p "$HOME/.local/share/icons/hicolor/scalable/apps"
ln -sfn "$DIR/yazi/yazi-files.svg" "$HOME/.local/share/icons/hicolor/scalable/apps/yazi-files.svg"

# Material Symbols Rounded (icon font used by the quickshell bar)
FONT="$HOME/.local/share/fonts/MaterialSymbols/MaterialSymbolsRounded.ttf"
if [[ ! -f "$FONT" ]]; then
    mkdir -p "$(dirname "$FONT")"
    curl -fsSL -o "$FONT" \
        'https://github.com/google/material-design-icons/raw/master/variablefont/MaterialSymbolsRounded%5BFILL,GRAD,opsz,wght%5D.ttf'
    fc-cache -f >/dev/null
    echo "installed Material Symbols Rounded"
fi
mkdir -p "$HOME/Pictures/Screenshots"

# The launcher's "=" math mode: MathJax for typesetting (qalc comes from
# packages.txt: qalculate).
if [[ ! -d "$DIR/quickshell/launcher/math/node_modules" ]] && command -v npm >/dev/null; then
    (cd "$DIR/quickshell/launcher/math" && npm install --no-audit --no-fund)
fi

if command -v niri >/dev/null; then
    niri validate -c "$DIR/niri/config.kdl"
fi
