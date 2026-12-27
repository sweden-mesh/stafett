# Replies that wait for a radio that is away: tests and review

Code: `AppState.awayRadioOf`, `RadioParts.lastKnown`, `OwnRadios._sayWho`, and the line over the field in the chat.
Commands: `flutter test test/firstrun/own_radios_test.dart test/ui/chat_screen_test.dart`, then `scripts/test.sh`. Coverage is not measured, the paths are listed.

## [QA Architect] First review
Somebody who was written to from one radio answers to that one. While it is away the answer waits, and the owner saw nothing of it. The app also forgot who a radio was as soon as it went away.

## [Senior Test Engineer] What was added
On the screen: one line while the radio is away, none when it is back, none when a newer message went through a radio that is there, none in a group, and a message that failed does not count. Pictures in light, dark and large text. In the app: the radio is known after a restart, unknown keys and old messages name nobody, one radio names nobody, and unreadable notes do not stop the start.

## [QA Architect] Second review, by a reader who had not written it
| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| Named though it is there | Medium | The same radio can be listed over Bluetooth and on a cable, and the first of the two was believed. | No line while either is there. | Fixed, with a test |
| Old name after a restart | Low | The name is then the one the list of radios uses, until the radio has answered. | None, the two agree. | Accepted |
| Line missing after a setup that was left | Low | Another radio answered in its place, and the first has not answered since. | None, it ends when the radio answers. | Accepted |

The chat first listened to each radio's link as well. Two planted faults showed that this changed nothing, as the app's status counts the radios that are here, so it was taken out.

## Result
Faults planted in a copy: all of those in the final code caught. The whole suite: 3215 passed. Not tried on a phone.
