# Tests: the list of the owner's radios, and leaving a radio's setup

Sprint F40, T-06, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
The list was new and had no tests. The header, the page "Radio" and the setup had theirs, but none with a list under the header,
and none that left a setup in the middle.

## [Senior Test Engineer] What was added
`own_radios_list_test.dart` holds the list: what each row says in every state, the order by dragging and by "Put it first", adding,
removing, connecting, a phone that cannot save, and pictures in light, dark and large text. About half of the cases are about what goes wrong:
a radio away, one that is only silent, Bluetooth off, one that is closed slowly, one that goes while its sheet is open. A test
helper lets the test's clock and the real one go on together, since the two can otherwise wait for each other for ever.

## Read by somebody who did not write it
The first reading found six faults. The worst moved another radio than the one that was dragged, while a third was being removed.
The second found two in how a setup is left: an old setup could end a later one, and going back as the radio answered closed the
chats page too. Both were older than the list.
The third found three more ways to leave a setup that still added the radio. It was the second time the same part was broken, so it
was redesigned instead of patched: the screen keeps no notes of its own, and the class that holds the radios alone decides whether a
try still counts, by the very radio it was begun with.
The fourth found three smaller gaps in the redesign, all mended: leaving after "Disconnect" could end it, a replaced only radio could be
forgotten when one more was added meanwhile, and the same radio could be added twice.
A fifth, short reading of those three mends found no fault to mend. One unlikely case follows from the rule that the only radio's
setup goes on after it is left: "Disconnect" pressed in the moment before that setup connects is ended by it.

## [QA Architect] Second review
The deliberate faults showed one listener that did nothing, and it was removed. The others that were missed got a sharper test each:
the words about an alarm when no alarm is the reason, an order that leaves a radio out, the name shown after a removal, and that a
removed radio leaves the list at once, and the exact moment a setup is left.

Three deliberate faults stay uncaught, and are known. The list listens for a radio's alarm settings arriving late, which shows only in the
words of one row after a rare restart. And a setup of one of two radios is given up also when the other was removed meanwhile, a case
no test has. Last, the setup stops when its radio was given back in the very moment it answered; that the radio is then not kept is
tested, that the screen on its way out asks nothing more is not.

Ten older pictures of the page "Radio" were taken anew, since the button "Add another radio" is new on it. They were looked at first.

## Known and left, each a backlog row
With every radio out of reach, switching Bluetooth off does not change the words (NEWCOMER-APP-104). Main, and so the betas, still
have the two older faults in leaving a setup (NEWCOMER-APP-103).

## Result
| Check | Result |
| --- | --- |
| Whole suite | 3109 passed |
| Deliberate faults | about 70 planted over the rounds; every one that still applies was caught in the end, apart from the three above |
| Real radios and a phone | Not tried, that is the bench (NEWCOMER-APP-9m) |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
