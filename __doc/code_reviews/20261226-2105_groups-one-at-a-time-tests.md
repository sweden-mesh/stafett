# Tests: groups are read, joined and left one at a time

**Scope:** `lib/src/radio/channel_list.dart` (`read`, `joinHashtag`, `joinPrivate`, `leave`, `_inTurn`) and its tests in `test/radio/radio_data_test.dart`.

## [QA Architect] First review
Each of the three did its own reading and writing while another could be under way. A group joined during a reading was lost from the list, and two joins at once took the same slot. No test asked for two things at the same time.

## [Senior Test Engineer] First round
A radio that keeps what is written to its slots, and nine tests against it: a join during a reading, a reading during a join, two joins, two joins of the same group, the last free slot, a failure before the next one, and a wait during which the link goes and the same or another radio is started.

A check for "another radio was started while I waited" was written first. The tests showed that it can never happen: a start waits for the radio's answers, and the waiting one gets its turn before them. The check was removed, the test that nothing is written to the next radio stays.

## [QA Architect] Second review
Two of six deliberate faults were missed. The test for leaving during a reading asked too early, so it ran before the reading. It now asks when the reading already has the group's slot. Nothing covered a join of a group in the list with no radio there, added.

## [QA Architect] Verdict
Approved after two cycles. 6 of 6 deliberate faults caught, 2668 tests passed in the whole suite. Line coverage not measured, every path in `_inTurn` has a test.
