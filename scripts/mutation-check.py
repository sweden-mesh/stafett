#!/usr/bin/env python3
"""Break one rule at a time and check that the tests fail. Usage: scripts/mutation-check.py <mutations file>

The file holds blocks separated by a line `====`: the source path, a line `----`, the text to find,
a line `----`, the text to put instead, a line `----`, the test path to run. A mutation that leaves the
tests passing is reported: its rule has no test. The tests must be green before anything is broken:
with red ones every fault would look caught.

A mutation can make the code loop or allocate without end. Each test run is therefore watched: past
LIMIT_SECONDS or LIMIT_MB of memory its whole process group is killed, and the mutation counts as caught.
The tests run through scripts/test.sh, which adds the kernel's own memory cap."""
import os
import signal
import subprocess
import sys
import time

LIMIT_SECONDS = 180
LIMIT_MB = 2500


def group_mb(pgid):
    out = subprocess.run(["ps", "-o", "rss=", "-g", str(pgid)], capture_output=True, text=True).stdout
    return sum(int(x) for x in out.split()) // 1024


def run_watched(test):
    """True when the tests pass; False when they fail, run too long or grow too big."""
    proc = subprocess.Popen(["scripts/test.sh", test], stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, start_new_session=True)
    start = time.monotonic()
    while proc.poll() is None:
        time.sleep(1)
        if time.monotonic() - start > LIMIT_SECONDS or group_mb(proc.pid) > LIMIT_MB:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait()
            return False
    return proc.returncode == 0

# Stopped from outside, it still puts the source back (the `finally` below).
signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))

survived = 0
blocks = [b.strip("\n") for b in open(sys.argv[1]).read().split("\n====\n") if b.strip()]
for test in sorted({b.split("\n----\n")[3].strip("\n") for b in blocks}):
    if not run_watched(test):
        sys.exit(f"{test} fails before anything is broken")
for block in blocks:
    path, old, new, test = [part.strip("\n") for part in block.split("\n----\n")]
    source = open(path).read()
    if source.count(old) != 1:
        sys.exit(f"{path}: {old!r} occurs {source.count(old)} times, need 1")
    open(path, "w").write(source.replace(old, new))
    try:
        passed = run_watched(test)
    finally:
        open(path, "w").write(source)
    survived += passed
    print("SURVIVED" if passed else "caught  ", old.strip()[:70], "->", new.strip()[:50], flush=True)
print(f"{len(blocks) - survived} of {len(blocks)} mutations caught")
sys.exit(1 if survived else 0)
