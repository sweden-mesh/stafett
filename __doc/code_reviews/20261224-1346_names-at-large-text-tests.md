# Test review: names in the lists at large text (F24 T-02)

Scope: `RepeaterRow` in repeaters_list.dart and `_Row` in conversations_screen.dart. Commands: `scripts/test.sh --coverage`,
`scripts/mutation-check.py test/ui/mutations-f24-t02.txt`.

## [QA Architect] V1

- The new tests pass, but the one for People used a four letter name, which fits on any line. It passed without the change
  too, so it proved nothing.
- Mutation check of the repeater row: 4 of 6 caught. Nothing noticed when the name, or the line under it, went back to one line.
- No test showed a repeater that was never heard, which has no time.

## [Senior Test Engineer] V1

- People: a name of 21 characters, as real ones are. The test now fails without the change.
- A row with no time, at both text sizes, must show the name and the way and nothing else.
- A row with the longest name a radio keeps, 31 characters, and a "sensor" label: no line in it may be cut.

## [QA Architect] V2

- Mutation check: 6 of 6 caught. Looked for: the time shown twice, the time lost, text size 1.5 (still one line), a room and
  a sensor with their label, and an overflow at the largest text. Nothing more found.
- Changed lines covered: 8 of 8. Branches: not measured, the tool gives lines only.

## [QA Architect] Verdict

Approved after two cycles. The whole suite: 2,251 pass, 1 skipped, 0 fail (2,243 before).
Not measured: the look on a real phone, which comes with the next installed build.

## Commits

1. F24 T-02: names in the lists are whole at large text, with the tests of both cycles
