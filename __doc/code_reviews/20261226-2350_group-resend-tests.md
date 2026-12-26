# Tests: a group message stays in its group, and a failed save does not stop the next

Sprint F39, T-13. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py` for deliberate faults.

## [QA Architect] First review
A message that nobody repeated is sent again after 15 seconds, to a slot number. When the group had been left meanwhile and
another group had taken the slot, the text went to that group. The first fix looked the slot up before each send. An
independent reader showed that this was not enough: after a change of radio the list is the old one, a lost answer leaves
the list wrong, and a reading, a join and a leave could run into each other.

## [Senior Test Engineer] New design
Reading, joining, leaving and sending to a slot now share one queue in `ChannelList`, and an uncertain list is read again
first. The tests hold the bad paths: group left, slot taken, group moved, answer lost, radio exchanged, radio started
again, and two things asked for at once. For the settings, each of the four stores meets a full phone, then works again.

## [QA Architect] Second review
The reader could no longer send a text to another group. Two finds were mended: leaving a group from an old list could
empty another group's slot, and a group's region stayed set during a long reading. Left as a backlog row: after a change of
radio whose groups cannot be read, the chat says that the radio lacks the group and does not try again by itself.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 2639 passed |
| Deliberate faults | 23 planted. Two checks that no fault could show were found needless and were removed; every other fault is caught by the final tests |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
