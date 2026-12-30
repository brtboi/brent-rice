#!/usr/bin/env python3
"""Live sound level for the Sound page's meters.

  level.py source [NODE]   the microphone (default input, or NODE)
  level.py sink [NODE]     what's playing (default output, or NODE)

Prints one line per ~33 ms: the level, 0..1, on a dB scale (-60 dB -> 0,
0 dB -> 1), so normal speech or music fills about half to three quarters.
The recording stream is called quickshell-peak-*, which the privacy
indicator leaves out (a level meter isn't something using the mic).
The shell ends it when the page closes; pw-record goes with it.
"""
import array
import ctypes
import math
import signal
import subprocess
import sys

RATE = 16000
CHUNK = RATE // 30          # samples per line


def die_with_parent():
    ctypes.CDLL("libc.so.6", use_errno=True).prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG


def main():
    kind = sys.argv[1] if len(sys.argv) > 1 else "source"
    node = sys.argv[2] if len(sys.argv) > 2 else ""
    props = f'node.name = "quickshell-peak-{kind}" application.name = "Sound level" media.name = "Sound level"'
    if kind == "sink":
        props += " stream.capture.sink = true"
    cmd = ["pw-record", "--raw", "--rate", str(RATE), "--channels", "1", "--format", "s16",
           "-P", "{ " + props + " }"]
    if node:
        cmd += ["--target", node]   # else the default, following it when it changes
    cmd.append("-")
    rec = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                           preexec_fn=die_with_parent)
    signal.signal(signal.SIGTERM, lambda *_: (rec.terminate(), sys.exit(0)))
    while True:
        data = rec.stdout.read(CHUNK * 2)
        if not data:
            break
        a = array.array("h", data[: len(data) // 2 * 2])
        if not a:
            continue
        rms = math.sqrt(sum(x * x for x in a) / len(a)) / 32768
        db = 20 * math.log10(rms) if rms > 0 else -100
        print(f"{max(0.0, min(1.0, (db + 60) / 60)):.3f}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (BrokenPipeError, KeyboardInterrupt):
        pass
