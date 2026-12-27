# A message on its way when the radio is let go of: tests and review

Code: `Inbox.finish`, and where it is called: `AppState.disconnect`, "Use another radio" in `stafett_shell.dart`, and the choice of a radio in `first_run_screen.dart`.
Commands: `flutter test` on the four test files below, then `scripts/test.sh`. Coverage is not measured, the paths are listed.

## [QA Architect] First review
The radio deletes a message as it hands it over. If the app closes the link between its question and the answer, the message exists nowhere. No test did that.

## [Senior Test Engineer] What was added
| Test | File |
|---|---|
| "Disconnect" waits for the answer, asks for no more, and the rest come at the next connect | `app_state_test.dart` |
| A radio that never answers holds "Disconnect" up for one question's time only | `app_state_test.dart` |
| "Forget this radio" stores the message first | `my_radio_test.dart` |
| Another radio is picked, and the one before hands over its message first | `first_run_test.dart` |
| A setup that was left with a radio on a cable: the radio is opened again when the cable has been out | `first_run_test.dart` |

The last one closes a point left by the reader of the change before this one.

## [QA Architect] Second review, by a reader who had not written it, twice
| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| A join went on | Medium | The hand-over that was cut short looked finished to a join waiting for it, which could then write its group to a place whose old messages still lay in the radio. New with this change. | A hand-over that was cut short ends as a lost link, and the join stops. | Fixed |
| A long wait | Medium | With other commands ahead, the wait before the link closed could be far longer than one question's time. New with this change. | The wait has its own limit, the time of one question (5 s). | Fixed |
| The list could be closed too | Medium | Leaving Settings while the radio was being forgotten closed the chats, and the screen was empty. Older than this change. | Everything above the list is closed, never the list. | Fixed |
| A setup begun meanwhile was closed | Low | The same moment, with a new setup opened from the list. | It stays. | Fixed |
| A message at a first start | Low | Taken before the groups were read, and the link closes just then. Older than this change. | Backlog row of its own. | Open |
| A message at the limit | Low | Asked for just before the 5 s are over behind other commands, and answered after. | Accepted, it is what the limit costs. | Accepted |

Four more tests came from this: commands ahead of the question, a join during the hand-over, Settings left meanwhile, and a setup begun meanwhile.

## Result
Faults planted in a copy: ten, all caught. The whole suite: 2669 passed. Not tried on a phone.
