#!/usr/bin/env python3
"""Break one rule at a time and check that the tests fail. Usage: scripts/mutation-check.py <mutations file>

The file holds blocks separated by a line `====`: the source path, a line `----`, the text to find,
a line `----`, the text to put instead, a line `----`, the test path to run. A mutation that leaves the
tests passing is reported: its rule has no test."""
import subprocess
import sys

survived = 0
blocks = [b.strip("\n") for b in open(sys.argv[1]).read().split("\n====\n") if b.strip()]
for block in blocks:
    path, old, new, test = [part.strip("\n") for part in block.split("\n----\n")]
    source = open(path).read()
    if source.count(old) != 1:
        sys.exit(f"{path}: {old!r} occurs {source.count(old)} times, need 1")
    open(path, "w").write(source.replace(old, new))
    try:
        passed = subprocess.run(["flutter", "test", "--concurrency=2", test], capture_output=True).returncode == 0
    finally:
        open(path, "w").write(source)
    survived += passed
    print("SURVIVED" if passed else "caught  ", old.strip()[:70], "->", new.strip()[:50], flush=True)
print(f"{len(blocks) - survived} of {len(blocks)} mutations caught")
sys.exit(1 if survived else 0)
