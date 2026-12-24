# My radio: what belonged to one radio is not shown under the next

Before beta.21, a review of everything since beta.20 (178ec6ee to 779109fe) by a reader who had not written it: may go out, two small untrue sentences. Both fixed here, with one older fault the next reader found.

| Issue | Severity | Status |
|---|---|---|
| "Done. Your radio has said your name" and "Asked." stood under the next radio | Low | Fixed |
| "The radio is not connected." was the text for a radio that does not learn its region | Low | Removed, the button goes by itself |
| A name being written would be saved to the next radio, "Copied" stood under its address, a refusal of settings too | Low, older | Fixed |
| An answer from the old radio within 2 s of the new one, on a phone that is slow to save: its failure can stand under the new radio, never a "Done" | Very low | Left, a comment says why it ends in time otherwise |

## [QA Architect] First review

`flutter test test/ui/my_radio_test.dart` with `break-check.py`, 7 deliberate faults, 3 missed: three conditions that a late answer had to pass. A dropped link ends the request before the next radio can be there, so they could never matter.

## [Senior Test Engineer] Then

The three conditions removed. Each test first lets the same radio come back, where everything must stand, then another one, where it must be gone. The first half matters: a test with only the second would pass if every dropped link cleared the screen.

## [QA Architect] Second review

7 other faults, all caught. Whole suite `scripts/test.sh`: 2,379 passed, 1 skipped. `flutter analyze`: no issues. Coverage of the screen not measured this time, each changed line has a fault above. Not tried on a phone with two radios.

Verdict: approved, on condition of the reader's last look.
