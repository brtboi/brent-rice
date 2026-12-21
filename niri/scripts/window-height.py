#!/usr/bin/env python3
"""Make the focused window shorter or taller (Super+Shift+I / Super+Shift+K).

  window-height.py smaller|bigger

Tiled (in the tape): two sizes, half height (at the top of its column) or
full / back to normal. Floating: 10% of the screen height per press.
"""
import json
import subprocess
import sys


def niri(*args):
    return subprocess.run(["niri", "msg", *args], capture_output=True, text=True).stdout


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("smaller", "bigger"):
        sys.exit(__doc__)
    smaller = sys.argv[1] == "smaller"
    try:
        win = json.loads(niri("-j", "focused-window"))
    except ValueError:
        return
    if not win:
        return
    if win.get("is_floating"):
        niri("action", "set-window-height", "-10%" if smaller else "+10%")
    elif smaller:
        niri("action", "set-window-height", "50%")
    else:
        niri("action", "reset-window-height")


if __name__ == "__main__":
    main()
