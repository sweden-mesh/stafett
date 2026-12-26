# Tests: the favourite mark is kept on the phone

Sprint F40, T-02, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
The tests knew one radio only. Nothing showed what happens to a favourite when another radio takes over.

## [Senior Test Engineer] What was added
The marks of both radios are kept the first time. Marking and unmarking last through a change of radio in both directions and
a restart. Each of these is tested too: a radio that is away, one that is silent, one whose list cannot be read, one that is
full, a phone that cannot save, and a repeater's mark, which is left alone.

## [QA Architect] Second review
Six of the first 12 faults were missed, and three of the 11 after the readings. Each got a test or a sharper one.

## Read by somebody who did not write it
Four gaps. A favourite vanished while its radio was away and a new one was met. A mark was written on a contact as it had been
earlier. A save that failed was not tried again. A list read late was not used. All four are mended, each with a test.
A second reading found that a phone that cannot save also kept the marks from the radios, and a loop that could in theory run
for ever. The saving now takes care of its own failure, and the loop is one walk over the list.

Known and left: marks on a radio that has been away since the app was started come when that radio does.
Marks another app set on a radio while it was away can be cleared. Letting a radio go
does not yet reset which radios were met, that belongs to the ticket about letting one radio go.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 2895 passed |
| Deliberate faults | 23 planted, all caught by the final tests |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
