# Tests: a group message waits until its radio's groups are read

**Scope:** `AppState._place`, `_placeWaiting`, `_placeInGroup`, `_isDeleted`, `_inCopy`, the start's order of reading, `ChannelList.isCurrent` and `_write`, `RadioSession.startCount`, and the join and read changes of 08a79049, read together.

## [QA Architect] First review
A message says only which slot its group is in. One handed over by a radio that then went, before its slots were read, was counted and lost. Tests with a radio that goes too soon and comes back were missing.

## [Senior Test Engineer] First round
The message waits by the key of its radio. Tests: back again and in order, a radio that refuses to say which groups it has, a slot that turns out empty. Two of seven deliberate faults were missed.

## [QA Architect] Second review, by an independent reader
Six faults, found by reading, none by the tests of the first round:

| Fault | Severity | Status |
| --- | --- | --- |
| A slot emptied and given to another group while messages for the old one waited put them in the new one. Older than this change for messages in the radio's own queue | Important | Fixed, the radio is emptied and everything placed before slots are changed |
| A message that waited took the path of a packet heard later | Important | Fixed, none is looked for |
| A store that fails lost two messages, uncounted | Minor | Fixed |
| Another radio started meanwhile dropped the waiting ones | Minor | Fixed |
| A list of groups read an hour ago counted as read | Minor | Fixed, a list knows which start it was read in |
| A message handed over twice is counted twice when it is not kept | Trivial | Left |

Two older faults in joining, also fixed: a join on a list from before the last start, and a slot that was written but could not be read back, could both write over a group.

## [Senior Test Engineer] Second round
A test for each. The first of them showed one more: a message for a group that was deleted in Stafett brought the group back. Such messages are now dropped, unless the group was added again or it is the alarm group.

## [QA Architect] Third review, the same reader on the fixes

| Fault | Severity | Status |
| --- | --- | --- |
| A slot that got another group from another phone still gave its messages to the old one | Important | Fixed, a list from before this start places nothing |
| A group deleted while the groups were being copied was kept again | Important | Fixed, marked at once and asked anew |
| Alarms were dropped after the alarm group's chat was deleted | Important | Fixed, never dropped |
| A group joined from a link whose question was closed early was on the radio but not kept | Minor | Fixed |
| A radio that fails while it is emptied gets no groups until its next start | Minor | Left, as before for any failing radio |

## [QA Architect] Verdict
27 of 27 deliberate faults caught. Seven of them were missed at first and got sharper tests, because other parts of the app repaired the result afterwards. 2689 tests passed in the whole suite. The same reader read the fixes a third time and found that they hold, with one rare fault left: a private group added again while another deleted one was being taken off could leave the radio. The app now asks its store anew before each group is taken off, with a test for it. That last fix was not read again.

**Known and left:** a radio that was reset, or given other groups by another app, under the same key while a message waited in it. The frame says only the slot, so nothing can tell. A message that reaches the radio in the moment between its last emptying and the removal of a deleted group can still land in the group that takes the slot.
