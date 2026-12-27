# Tests: the radio's groups are read again when that failed

Sprint F40, T-09, branch `main`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
When the reading of the groups failed after a connect, the chat said that the group was not on the radio any more, which was not
known. Nothing read the groups again before the next connect, and no test had a radio that refuses that one question.

## [Senior Test Engineer] What was added
The list of groups, on a clock the test sets: read again after 10, 20, 40, 80, 160 and then every 300 seconds, back to 10 after a
success, once more after a group was written and could not be read back, and not when somebody else read it first, when no radio is
started, or when the list is closed. The chat and its screen: the words while it waits, nothing sent meanwhile, the words gone and the
same text sent when the groups are there.

## [QA Architect] Second review
Of 10 deliberate faults 9 were caught. The tenth was a check in the timer that changed nothing, and it was removed.

## [QA Architect] Third review
Merged into the version with several radios, one test failed: there two parts of the app ask for the groups at a connect, and the second
failure made the wait 20 seconds. Only the list's own tries make the wait longer now, and the test asks twice.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 2643 passed |
| Deliberate faults | 9 that apply, all caught |
| Real radio | Not tried |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
