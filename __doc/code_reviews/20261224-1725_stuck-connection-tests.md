# Test review: two rare ways to a stuck connection

2026-12-24, 17:25. Code: stafett 2308171a.

## [QA Architect] First review

"Connect" must open the link also when the phone cannot save. The test fills the phone, connects, and checks the link, the
status, and what is still saved. With the catch taken out the test fails, so it does guard the change.

## [QA Architect] Second review

Looked for: a failed save that leaves the status wrong (checked by the test), a link that cannot be opened (an older test),
and a connect when nothing is held (most tests of the app). No further gap found.

The change in `Notices.kt` is Kotlin that only runs on a phone, and the project has no tests for that part. It was checked by
hand on a Pixel 6: a new screen keeps the service, "Disconnect" ends it, "Connect" brings it back. Not proven by hand: an old
screen that asks to stop while a newer one lives, since that order cannot be forced from outside.

## [QA Architect] Verdict: approved, with the Kotlin part checked by hand only

`scripts/test.sh`: 2,277 pass, 1 skipped.
