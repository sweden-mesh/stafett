# Test review: "Disconnect" in the background notification (F24 T-04)

Scope: link_service.dart, notifier.dart and phone_notifier.dart. Commands: `scripts/test.sh`, `scripts/mutation-check.py
test/ui/mutations-f24-t04.txt`.

## [QA Architect] V1

- The tap was tested only with the radio connected. A notification can be tapped a moment after the radio is gone.
- After the app has put its background part away, nothing checked that a tap does nothing.

## [Senior Test Engineer] V1

- A late tap, with the radio already gone: the radio is held as if "Disconnect" was tapped in the settings, and the service ends.
- A tap after everything is put away changes nothing.

## [QA Architect] V2

- A first mutation run said 4 of 4 caught, and was wrong: the code did not compile, so every test failed. Repeated on
  compiling code: 3 of 4. Survivor: two notices that differ only in the button counted as the same.

## [Senior Test Engineer] V2

- A test that they are different. 4 of 4 caught.

## [QA Architect] Verdict

Approved after two cycles. Good and bad path tests: 2 and 3.
Not measured: the Android side (Notices.kt, LinkService.kt) and the hand-over in phone_notifier.dart have no unit tests, as
before. They were tried on a Pixel 6 instead: a tap let the radio go and another app connected at its first try, 4 of 4.

## Commits

1. F24 T-04: "Disconnect" in the background notification, with the tests of both cycles
