# Tests: several radios, what the closing review found

Sprint F39, T-14, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
The tests connected radios one by one, and never asked what happens when one of them is not there at "Connect", when a
phone is slow to close a link, or when none is connected and two have different faults.

## [Senior Test Engineer] What was added
A link that logs when it is opened and closed, and can be slow to close. Tests for the order of the links, the times of
each new try (1, 2, 5, 10, 30 and 30 seconds, to the millisecond), the end of the tries, the status with none connected,
an own message heard by the other radio, a sender that only an absent radio holds, and two lists of names at once.

## [QA Architect] Second review
One fault was missed at first: links closed one after another looked the same as all at once, since the first one was quick.
The test now holds both back. All others were caught.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 2856 passed |
| Deliberate faults | 22 planted, all caught by the final tests |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
