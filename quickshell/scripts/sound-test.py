#!/usr/bin/env python3
"""Speaker test sound for the Sound page: a soft two-note chime in the left
ear, then a slightly higher one in the right. Synthesized once (bell-like
partials with a gentle attack and decay) into ~/.cache/quickshell/, then
played on the default output. Prints the file path.
"""
import array
import math
import os
import subprocess
import sys

RATE = 48000
VERSION = 1
PATH = os.path.expanduser(f"~/.cache/quickshell/sound-test-{VERSION}.wav")

# (start s, frequency Hz, channel 0 = left / 1 = right)
NOTES = [(0.00, 659.25, 0), (0.18, 987.77, 0),      # E5, B5  left
         (1.10, 783.99, 1), (1.28, 1174.66, 1)]     # G5, D6  right
LENGTH = 2.6
# Bell-ish partials: (ratio, gain, decay per second)
PARTIALS = [(1.0, 1.0, 3.2), (2.0, 0.35, 5.0), (3.0, 0.12, 7.0), (4.2, 0.05, 9.0)]


def render():
    n = int(RATE * LENGTH)
    left = [0.0] * n
    right = [0.0] * n
    for start, freq, ch in NOTES:
        out = left if ch == 0 else right
        s0 = int(start * RATE)
        for i in range(n - s0):
            t = i / RATE
            attack = min(1.0, t / 0.006)
            v = 0.0
            for ratio, gain, decay in PARTIALS:
                v += gain * math.exp(-decay * t) * math.sin(2 * math.pi * freq * ratio * t)
            out[s0 + i] += 0.22 * attack * v
    pcm = array.array("h")
    for l, r in zip(left, right):
        pcm.append(int(max(-1, min(1, l)) * 32767))
        pcm.append(int(max(-1, min(1, r)) * 32767))
    import wave
    os.makedirs(os.path.dirname(PATH), exist_ok=True)
    tmp = PATH + ".tmp"
    with wave.open(tmp, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())
    os.replace(tmp, PATH)


def main():
    if not os.path.exists(PATH):
        render()
    if "--render-only" in sys.argv:
        print(PATH)
        return
    os.execvp("pw-play", ["pw-play", "-P", '{ media.name = "Speaker test" }', PATH])


if __name__ == "__main__":
    main()
