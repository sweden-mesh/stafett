#!/bin/bash
# Run the tests the way this machine allows: 2 workers, low priority, and a hard memory cap on the whole
# run, so a test that loops and allocates is killed instead of starving the host.
# Usage: scripts/test.sh [flutter test arguments]     STAFETT_TEST_MEMORY (default 3G) sets the cap.
# The exit code is 0 only when flutter says "All tests passed!": a test process killed at the cap is
# reported by flutter as "did not complete" with exit code 0, which must not read as green.
set -u
# Goldens show local times (a sender's 1970 clock among them), so every run uses one zone.
export TZ=Europe/Stockholm
CAP=${STAFETT_TEST_MEMORY:-3G}
OUT=$(mktemp)
trap 'rm -f "$OUT"' EXIT
if systemd-run --user --scope -q true 2>/dev/null; then
  systemd-run --user --scope -q -p MemoryMax="$CAP" -p MemorySwapMax=0 \
    nice -n 15 flutter test --concurrency=2 "$@" 2>&1 | tee "$OUT"
else
  echo "scripts/test.sh: no systemd user scope here, running without the memory cap" >&2
  nice -n 15 flutter test --concurrency=2 "$@" 2>&1 | tee "$OUT"
fi
rc=${PIPESTATUS[0]}
[ "$rc" -ne 0 ] && exit "$rc"
# The expanded reporter ends "All tests passed!"; the github reporter, which flutter picks on GitHub
# Actions, ends "🎉 <n> tests passed." or "🎉 <n> tests passed, <k> skipped." only when none failed
# (else "<n> tests passed, <m> failed.").
grep -qE 'All tests passed!|🎉 [0-9]+ tests passed(, [0-9]+ skipped)?\.$' "$OUT" || { echo "scripts/test.sh: the run did not end with all tests passed" >&2; exit 1; }
