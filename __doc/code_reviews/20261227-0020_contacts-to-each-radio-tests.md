# Tests: contacts given to each radio

Sprint F40, T-01, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
The earlier test held that a person only the other radio knows cannot be written to. That is no longer so, and nothing
tested a radio that is full, silent, or gone in the middle of being given people.

## [Senior Test Engineer] What was added
A person is given just before the message, once, without the other radio's way and marks. A full radio is given nobody and
the chat says so. A radio that comes gets those with a chat, the latest first, and nobody else. One that is silent, one that
drops in the middle, one whose list cannot be read, and one alone. For the list itself: it keeps the contact it has, counts
its room, and is read again after a new start.

## [QA Architect] Second review
Four of the first 14 faults were missed, and two later. Three got a test (another radio took over while the person was given, one radio
alone, a person a radio begins to know). The fourth showed a guard that did nothing, and it was removed.

## Read by somebody who did not write it
Two readings. The first found five faults: a radio that had just dropped somebody could be written to although it was full, a
list that filled later was not said to be full, a full radio was blamed on the repeater, a radio could be given itself, and an
error at shutdown. The second found that the first of them had a gap left while the list is being read, and that one radio
alone behaved differently in one odd case. All seven are mended, each with a test.

A third, short reading of the last two changes found nothing more. The app cannot prevent one case: the radio adds somebody
by itself in the same moment as it is given its last free place.

Known and left: the status and command lines of a repeater still say "no answer" when the radio has no room for it. The login
comes first there, and it says the right thing.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 2878 passed |
| Deliberate faults | 25 planted, all caught by the final tests |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
