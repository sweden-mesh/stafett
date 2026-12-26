# The alarm after a restart, and a write that hangs: test review

Code: `lib/src/app/alarm_sender.dart`, `lib/src/radio/radio_session.dart`. Commits a16b615b and f08b1fc8.
Commands: `flutter test --concurrency=2 test/app/alarm_sender_test.dart test/radio/radio_session_test.dart`,
`python3 scripts/mutation-check.py test/ui/mutations-alarm-place.txt`, `scripts/test.sh`.

## [QA Architect] First review

115 of 115 tests passed. A reader who had not written the change traced a16b615b by hand and found four faults that the
green tests did not see:

| Issue | Severity | Fix | Status |
| --- | --- | --- | --- |
| After an all-clear, a new alarm refused as "less than a minute ago" was taken for the old one after a restart, and said to have gone | Medium | When the all-clear went is kept as well | Fixed |
| An alarm the radio had said yes to went once more when the app was ended between the two notes | Low | The note that it is out is written first, and read against when the alarm was asked for | Fixed |
| An alarm that was given up was said to have gone after a restart, because an earlier one had | Medium | Giving up makes the newest alarm unsure | Fixed |
| A write that never ended held every later command when the answer had come | Low | The write is waited for no longer than the time limit | Fixed |

The deliberate faults were stopped when these came in. Two of those that survived by then showed code without a purpose,
which was removed, and one a missing test.

## [Senior Test Engineer] First round

Six tests added. Each ends the app at the moment in question and starts it again on the same store, since that is the
only way to see what was written down and what was only in memory. A test for the alarm that is stopped while the radio
has it uses the helper the older tests had for that moment, instead of guessing at the timing.

## [QA Architect] Second review

The whole suite was red: nine picture tests of the Settings page showed the region "se" in place of "se-xxx". Run with
each earlier version of `radio_session.dart` the file was green, so the last change had set it off, by letting every
command end a few steps later. The cause was older and in the app itself:

| Issue | Severity | Fix | Status |
| --- | --- | --- | --- |
| While the radio was given a new region, its last answer still counted. A second relay heard in that moment brought the old region back as "learned by the radio", and the app kept it | Medium | `scope_controller.dart`: what the radio said before does not count from the moment something is set | Fixed, ef21a9a3 |

Three tests hold each of the three steps (the region given, the learning turned on, the question) and let a second relay
be heard in it. Two of them failed before the fix. The picture tests were not changed.

## [Senior Test Engineer] Second round

Whole suite 2,525 of 2,525 passed. 82 of 83 deliberate faults were caught; the one left showed that no test had a second
alarm go out while the first one was still out. That test was added, and catches it. Lines run by the three test files:
`alarm_sender.dart` 207 of 208 (the last is a one-line getter the pages use), and every changed line of the other two.
Branches: not measured, Flutter's coverage counts lines only.

## [QA Architect] Third and fourth review

Two more readings by people who had not written the code, each trying to break the promise: after a restart at any moment
a stopped, cleared or confirmed alarm is not sent again, one that is out is not forgotten, and one that did not go is not
said to have gone.

| Issue | Severity | Fix | Status |
| --- | --- | --- | --- |
| Three notes were written one after the other, and the app could end between them: a stopped alarm could go once more | Low | One note, written in one go | Fixed, 0c81afe4 |
| An all-clear answered after a new alarm was asked for was not kept | Medium | Kept at once | Fixed, 0c81afe4 |
| No answer for the place that follows an alarm made the alarm itself unsure | Medium | An alarm that went stays so | Fixed, 0c81afe4 |
| A clock set back made a new alarm look like the one before it | Low | No times are compared any more | Fixed, 0c81afe4 |
| A region just given to the radio was taken for the old one when the next step failed | Low | It counts as unknown until the radio is asked | Fixed, 0c81afe4 |
| A new alarm stopped or cleared while the radio was away was said to have gone, because an earlier one had | Medium | Whether the newest alarm went is one fact | Fixed, 4a4f8728 |
| A note the store refused was never written again, so a stopped alarm could go after a restart | Low | Tried again every five seconds while it is the newest | Fixed, 4a4f8728 |

The last reading, of 4a4f8728, found nothing.

## [QA Architect] Verdict

Approved. 88 of 88 deliberate faults caught: 86 in the full run, the last two after a test each (no note says that an
alarm that went is still to be tried, and a late yes to a stopped alarm is no answer for the new one). Whole suite 2,532 of
2,532 at 4a4f8728, and the changed test file 89 of 89 after that. Not tried on a phone: the bench waits for the test phone.

Commits: a16b615b, f08b1fc8, ef21a9a3, 36bf1880, 0c81afe4, 4a4f8728, and the one with this report.
