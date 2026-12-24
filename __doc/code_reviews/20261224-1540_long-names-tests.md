# Tests for long names at the largest text (NEWCOMER-APP-72)

## [QA Architect] Initial review

The list of chats had a test with a 21 letter name, which fitted. A radio keeps 31 letters, and that name was cut beside the time. The
name above a group message had no test at a large text size.

## [Senior Test Engineer] First round

Four tests: the 31 letter name in the list and above a group message, each at the usual and the largest text size. They check that the
name is whole at the largest size, that the time stands under it, and that nothing moved at the usual size.

## [QA Architect] Second review and final verdict

Five changes were undone one at a time (`flutter test --plain-name 'the longest name a radio keeps'`), and a test failed each time.
Checked too: the time is shown exactly once in both layouts. `scripts/test.sh`: 2,267 pass, 1 skipped, `flutter analyze` clean. All
changed lines run in both layouts. Approved.
