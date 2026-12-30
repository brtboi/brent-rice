#!/bin/sh
# Open yazi in its own kitty window, at a folder (or the folder of a file,
# with that file hovered) when given one: the Yazi app entry, and what
# opens folders from other apps (yazi.desktop is the inode/directory
# default). Runs `y` from zshrc, so kitty knows it's yazi (Shift+Enter).
exec kitty --class yazi -e zsh -ic 'y "$@"' y "$@"
