# Tests: which radio is the main one

One pure function, `mainRadio` in `lib/src/link/main_radio.dart`: the first connected radio in the owner's order, with a wait of 10 seconds before a returning one takes over from one still in use.

**[QA Architect] First review.** Eleven tests, one for each rule and its edge: the last moment before the 10 seconds and the first after, none connected, none in use, a radio taken away while in use, two that wait at once. What they could not show is what happens over time.

**[Senior Test Engineer]** A day simulated second by second, three radios that come and go, short spells under the 10 seconds among them. The function is asked only when something changed and at the time it gave itself, as the app will do. At every second the main radio is connected, no earlier one has waited out its time, and no take over from a radio still there came early.

**[QA Architect] Second review.** Ten deliberate faults, all caught, none by a failure to compile.

| Check | Result |
| --- | --- |
| `scripts/test.sh` | 2657 passed, 2 skipped |
| `flutter analyze` | no issues |
| Deliberate faults (`break-check.py`) | 10 of 10 caught |
| Coverage | not measured, every line and condition has a deliberate fault |

**Verdict:** approved after two cycles. Nothing in the app uses the function yet.
