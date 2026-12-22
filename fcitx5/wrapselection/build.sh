#!/bin/sh
# Builds the wrap-selection fcitx5 add-on and installs it for this user:
#   the library → ~/.local/lib/fcitx5 (FCITX_ADDON_DIRS in niri/config.kdl)
#   its description → ~/.local/share/fcitx5/addon
# Needs fcitx5-devel. Restart fcitx5 afterwards: fcitx5 -d --replace
set -e
cd "$(dirname "$0")"
lib="$HOME/.local/lib/fcitx5"
mkdir -p "$lib" "$HOME/.local/share/fcitx5/addon"
g++ -std=c++20 -O2 -shared -fPIC -Wall wrapselection.cpp -o "$lib/libwrapselection.so.new" \
    $(pkg-config --cflags --libs Fcitx5Core Fcitx5Utils)
mv "$lib/libwrapselection.so.new" "$lib/libwrapselection.so"
cp wrapselection.conf "$HOME/.local/share/fcitx5/addon/wrapselection.conf"
echo "installed: $lib/libwrapselection.so"
