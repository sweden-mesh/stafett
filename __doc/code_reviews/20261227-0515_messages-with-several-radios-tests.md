# Messages when a radio is let go of or replaced, with several radios: tests and review

This is the merge of three fixes from main (reports 20261227-0435 and 20261227-0455) into the branch with several radios, where every radio has its own queue and groups.
Code: `AppState.handOver`, `_place`, `_slot`, `disconnect`; `OwnRadios.begin`, `letGo`, `_endTry`; `ChannelList.seen`, `given`.
Commands: `flutter test test/firstrun/own_radios_test.dart test/app/app_state_test.dart`, then `scripts/test.sh`. Coverage is not measured, the paths are listed.

## [QA Architect] First review
Three of main's screen tests put a link behind the app's back. Here the app then rightly sees one more radio, so they said nothing about this branch.

## [Senior Test Engineer] What was added instead
One radio let go of, replaced, or disconnected while it hands over a message, and the same place receives again. One of two radios disconnected while the other waits.
A setup given up as its radio answers. A message whose groups are just being read. A link that drops as the message is handed on. A message that waits while another radio
behind the same link gets a group in that place. A message that belongs to no group and says nothing about who is near. A radio that stops answering.

## [QA Architect] Second review, by a reader who had not written it, twice more
| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| Link drops as the message comes | Medium | The radio's key was gone when the message was noted, and it waited for nobody. New with the merge. | The key comes with the message. | Fixed |
| Count of given places mixed radios up | Medium | A waiting message was dropped when another radio had got a group in a place with the same number. New with the merge. | One count per radio and place, shared by all lists. | Fixed |
| Not stored before the link closed | Medium | Replacing or letting go of a radio did not wait for messages whose groups were still being read. | It does, for one question's time at most. | Fixed |
| A setup given up | Low | Its link closed with a message on its way. | It is handed over first. | Fixed |
| "Heard nearby" by mistake | Low | A message without a group could mark one of another group. | It marks nothing. | Fixed |
| A radio taken into use while all are disconnected | Low | The last one's "off" came after the wait, and the app changed to it for a moment. New with the merge, found by an older test in the whole suite. | The link's own state counts. | Fixed |
| Link lost and back within the wait | Low | A message asked for in the new start can be lost if that happens in the 5 s before a radio is replaced. It could not be brought about in a test. | None. | Accepted |

## Result
Faults planted in a copy: 17, of which 16 were caught. The one left is which place number a "heard nearby" is looked up by when a group has just moved, which no test shows. The whole suite: 3173 passed. Not tried on a phone or with real radios.
