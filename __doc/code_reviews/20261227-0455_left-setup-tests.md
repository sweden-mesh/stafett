# A radio setup that is left: tests and review

Code: `lib/src/ui/screens/first_run_screen.dart` (`_finish`, `_pick`), `lib/src/link/chosen_link.dart` (`choose`), `lib/src/ui/stafett_shell.dart`.
Commands: `flutter test test/ui/first_run_test.dart test/link/chosen_link_test.dart`, then `scripts/test.sh`. Coverage is not measured, the paths are listed below.

## [QA Architect] First review
Somebody can go back while the radio connects, and the setup ends later on its own. Paths: it answers while the screen slides away, something lies over it, it
fails with and without an older radio, the radio is forgotten, and another setup has begun. None of these had a test.

## [Senior Test Engineer] What was added
Four tests of the screen and two of the choice of link, all six about something that goes another way than planned.

## [QA Architect] Second review, by a reader who had not written it
| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| Two choices of radio at once | Medium | The older one, held up while the last link closed, replaced the newer. Older than this change. | The newest choice stands. | Fixed |
| The radio from before stayed off | Medium | A setup that was left and failed put it back, and nobody opened it. Older than this change. | It is connected again. | Fixed |

A first version of a test passed also with the code broken, since closing the link ends the first try at once. It was replaced by the case where the guard counts,
an older radio that would come back after "Forget this radio".

## Result
Faults planted in a copy: @B@. The whole suite: 2660 passed. Not tried on a phone.
