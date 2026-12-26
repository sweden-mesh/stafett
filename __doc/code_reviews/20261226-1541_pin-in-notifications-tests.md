# Tests: the phone's PIN question can wait among the notifications

**[QA Architect] First review.** Three texts and one choice (radio over Bluetooth or on a cable) changed. The first wording was longer, and the test that keeps the PIN line above the phone's own question failed (286 against 281 points). The wording was shortened, the test was left as it is.

**[Senior Test Engineer]** Added: a silent radio over Bluetooth says to look among the notifications, a silent radio on a cable does not, and the PIN line and both faults name the notifications. Four pictures updated after they were looked at.

**[QA Architect] Second review.** Looked for the cable path (it had no test for a radio that opens and stays silent, now it has), for the rule of at most two sentences (the new text is in that list), and for texts with radio words. No further gaps found. Three deliberate faults in a copy, all caught (the choice removed both ways, the words removed).

| Check | Result |
| --- | --- |
| `scripts/test.sh` | 2,573 passed, 2 skipped |
| `flutter analyze` | no issues |
| Coverage | not measured, both branches of the one new choice have a test |

Not tried on a phone: it is locked. The path to the fault was seen on a Pixel 6 with do not disturb on, 2026-12-26.

**Verdict:** approved after two cycles.
