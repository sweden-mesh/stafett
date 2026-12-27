# Tests: letting go of, connecting or setting up one of several radios

Sprint F40, T-05, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
Nothing tested what happens to the second radio when something is done to the first. "Use another radio" erased every remembered
radio, and a setup wrote its name and settings to whichever radio was in use at the tap.

## [Senior Test Engineer] What was added
Three new files. `one_of_several_test.dart` holds the app itself: letting go, the order, connecting one, the tries that go on
afterwards. `own_radios_test.dart` holds what is remembered: start, one more, one in the place of another, a full phone, an app that
was closed in the middle. `second_radio_test.dart` holds the screens with a second radio connected. Each case is also run with a
radio that is missing, one that is slow to answer, and one that comes back in the middle.

## Read by somebody who did not write it, four times
The first reading found ten faults. The worst were a next radio that was never tried again, and messages lost or stored under an
unknown sender when their radio was let go of.
The second found nine more, two of them serious. The tries at the start were broken a second time, so they were redesigned: one
record of the try under way replaces the run numbers. "Forget this radio" could remove another radio than the one on the page, and
the question now names the radio and keeps to it.
The third found no serious fault, no case of two tries side by side, and seven smaller faults. Five are mended.
A fourth, short reading of those mends found that the redesigned tries hold, and two small faults in the screen that starts them:
a pairing left in the middle of a change of radio, and one that closed by itself. Both are mended, three lines with a test each,
and those three lines were not read again.

## [QA Architect] Second review
The deliberate faults showed guards that did nothing, and they were removed. Each of the others got a sharper test. One test of
ours never silenced the radio it said was silent, and only a planted fault showed it.

One older picture, the neighbours of a repeater, was taken anew: it showed the button in the middle of its fade, and the tests now
wait a little longer.

## Known and left, each a backlog row
A second radio on a cable is not opened again by itself (NEWCOMER-APP-99). Somebody only the removed radio knew cannot be written
to while the one left was away (-100). A setup that was left while connecting can cut off the next one (-101). Two rare leftovers
when a radio is let go of (-102). At most one radio can be on a cable, since the phone's serial code holds one connection.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 3054 passed |
| Deliberate faults | about 100 planted in the final rounds, every one that was missed was planted again after a new test and caught, or its guard was removed |
| Real radios and a phone | Not tried, that is the bench (NEWCOMER-APP-9m) |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
