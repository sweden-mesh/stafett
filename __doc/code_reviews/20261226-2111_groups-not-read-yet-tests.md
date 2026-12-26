# Tests: a group message right after a change of radio

**Scope:** `AppState.groupsKnown`, `Chat.refusal` with the new reason `channelsUnread`, the words in the chat and when they go away.

## [QA Architect] First review
For the seconds in which a newly connected radio is asked for its groups, the chat said that the group is gone and should be joined again. The test for it accepted that reason, since it only looked at whether something was sent.

## [Senior Test Engineer] First round
The reason is now its own. The test follows one radio from "not read" to "read, group missing" to "read, group there", where the message goes out. A second test covers the times when nothing is known: before the first reading, with no radio, and the same radio back, whose groups are known at once. A test of the screen shows the words, that they go away by themselves when the groups are read, that the text stays in the field, and that sending then works.

## [QA Architect] Second review
Looked for a radio that never answers the question about its groups: the words then stay, and say what to do. Looked for the other reasons being taken away by the same event: only this one is.

## [QA Architect] Verdict
Approved after two cycles. 5 of 5 deliberate faults caught, 2670 tests passed in the whole suite.
