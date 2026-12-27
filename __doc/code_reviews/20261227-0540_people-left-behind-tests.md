# People only a removed radio knew: tests and review

Code: `AppState.forgetContactsOf`, `_leaveBehind`, `_share`, `_shareWith`; `KeptContacts.onlyOn`, `of`.
Commands: `flutter test test/firstrun/own_radios_test.dart test/app/app_state_test.dart test/app/one_of_several_test.dart`, then `scripts/test.sh`. Coverage is not measured, the paths are listed.

## [QA Architect] First review
A chat stayed after its radio was removed, but nobody could write in it: with one radio left nothing was shared, and those no radio holds were left out. Giving everyone no radio holds would be wrong too, as the owner can have taken one off a radio on purpose. So the app notes whom a removal left behind.

## [Senior Test Engineer] What was added
The other radio is back later, the app was closed meanwhile, the only radio is replaced, the radio has no room and gets a new try at its next start. Taken off the radio by the owner afterwards: stays off. Chat deleted before, or while another person is given: not given. Without a chat: never noted.

## [QA Architect] Second review, by a reader who had not written it
| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| Somebody lost from the note | Medium | A second removal while the note was being cleared could be overwritten. | The changes run one at a time, each from what the note holds then. | Fixed, with a test |
| Taken off by the owner, and back | Medium | When a radio took one and refused the next, the first stayed on the note. | Each is taken off the note when a radio holds them. | Fixed, with a test |
| Chat deleted during the pass | Low | The chats were read once, at the start. | Looked up again before each giving. | Fixed, with a test |
| Taken off the note though not held | Low | The list read at the start of the pass was believed. | The radio's list now is looked at. | Fixed, with a test |
| A full phone stopped the pass | Low | Those after the first were not given. | It is reported, and the pass goes on. | Fixed, with a test |

The first test of the lost note passed also with the fault planted. It had the two events in the harmless order, and was turned around.

## Result
Faults planted in a copy: 10 different ones, all caught in the last version. The whole suite: 3200 passed. Not tried on a phone or with real radios.
