# Tests: public groups the same on every radio

Sprint F40, T-03, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
Two older tests held that a radio that is not in use gets no groups. This ticket changes that on purpose, so they now hold that
it gets the phone's groups, and still that no message goes out and nobody is given or taken away.

## [Senior Test Engineer] What was added
Each radio gets the other one's groups, once. A group that is joined, left, or brought back from the archive reaches both, and a
radio that was away at its next start. A radio that is silent, full, dropped in the middle, or refuses a group. One radio alone.
Two screen tests: a group joined on the screen reaches the other radio, and the notice names the radio that is full.

## [QA Architect] Second review
Two of the first eight faults were missed, and three of the seven after the reading. One guard that no longer did anything was
removed, and three tests were added. One fault is left uncaught: without the wait for a radio's own lists before its groups are
written, the tests see the same result. The wait is kept, since messages must be placed before a slot changes.

## Read by somebody who did not write it
Five findings. A radio that refuses a group would have been asked for ever. A silent radio in use delayed the others. A deletion
could be lost if the app was closed just after connecting. A closed notice hid the notice about another radio. The first,
second and fourth are mended, and the third is again no worse than with one radio. The fifth was there before with one radio
too, and is a backlog row: a message fetched in the moment a group's place is
given to another group can land in the wrong one.
A second reading found one small thing in the mending, a false notice about room right after a start, and it is mended.

Known and left: a closed notice stays closed when the radio in use changes from one full radio to another.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 2909 passed |
| Deliberate faults | 15 planted, 14 caught by the final tests, the last is explained above |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
