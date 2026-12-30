#!/usr/bin/env python3
"""Live microphone level for the Sound page's mic test.

Records the default input (or the node named in argv[1]) with pw-record
and prints one line per ~33 ms: the level, 0..1, on a dB scale (-60 dB ->
0, 0 dB -> 1), so normal speech fills about half to three quarters.
Runs only while the test is on; the shell stops it by ending the process,
and pw-record goes with it (parent-death signal).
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
    cmd = ["pw-record", "--raw", "--rate", str(RATE), "--channels", "1", "--format", "s16",
           "-P", "{ application.name = \"Mic test\" media.name = \"Mic test\" }"]
    if len(sys.argv) > 1 and sys.argv[1]:
        cmd += ["--target", sys.argv[1]]
    cmd.append("-")
    rec = subprocess.Popen(cmd, stdout=subprocess.PIPE, preexec_fn=die_with_parent)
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
