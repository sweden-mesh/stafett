# Test review: the radio's name without its screen type (T-08)

Scope: `modelWithoutScreen` and the "Connected to" line. Commands: `scripts/test.sh --coverage`, `scripts/mutation-check.py`.

## [QA Architect] V1

- The Settings tests pass. Mutation check: 4 of 5 caught.
- Survivor: the rule could drop a screen word from the middle of a name, and no test noticed.

## [Senior Test Engineer] V1

- Added the name "Board OLED 2", which must stay whole, and "Heltec V4 TFT OLED", which loses only its last word.

## [QA Architect] V2

- Two more breaks, both caught. Looked for: an empty name, a name that is only the word, small letters, no space before the
  word, the line on both pages that show it, and the whole name under "About this radio". Nothing more found.
- Changed lines covered: 2 of 2. Branches: not measured, the tool gives lines only.

## [QA Architect] Verdict

Approved after two cycles. The whole suite: 2,243 pass, 1 skipped, 0 fail (2,241 before). 6 of the 10 names must stay unchanged.

## Commits

1. 5aa41a54 T-08: "Connected to" leaves out a last OLED or TFT, with the tests of both cycles
