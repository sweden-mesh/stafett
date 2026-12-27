# Messages and the places of groups on the radio: tests and review

Code: `lib/src/radio/channel_list.dart` (`SlotSeen`, `seen`, `channelOf`, `takeWaiting`), `lib/src/app/app_state.dart` (`_place`).
Commands: `flutter test test/radio/radio_data_test.dart test/app/app_state_test.dart`, then `scripts/test.sh`. Coverage is not measured, the paths are listed below.

## [QA Architect] First review
A message from the radio says only which place it came in on. The app stored it under the group that had the place at the time of storing. Paths to cover: the
message waits in the radio, the message waits in the app, the place is empty, the place is not known, the app gave it a group since, and the group moved.

## [Senior Test Engineer] What was added
Six tests, half of them with something that goes wrong. Six faults were planted in a copy, all six caught.

## [QA Architect] Second review, by a reader who had not written it
| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| A message in another radio's group | Medium | The link drops before the radio's groups are read, and the last list was from another radio. Older than this change. | What was known of a place now includes the radio's key. | Fixed |
| "Heard nearby" on the wrong message | Low | An old message counted for the group that had its place since. Older than this change. | Counted only when the group is known. | Fixed |
| A group left and joined again at once | Low | A message that waited in the radio right then is not stored. | None, in no group rather than in the wrong one. | Accepted |
| A join waits for the radio's messages | Low | When taking them fails, the join fails too. | None, nothing is written then. | Accepted |

One more test, and two more planted faults, both caught.

## Result
197 tests in the two files, all passing. The whole suite: 2652 passed. Not tried on a radio.
