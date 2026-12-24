# Test review: the radio's own battery in Settings (T-07)

Scope: the code changed since 7fe1990a and its tests. Commands: `scripts/test.sh`, `scripts/test.sh --coverage`,
`scripts/mutation-check.py` (breaks one line of the code at a time and expects a test to fail).

## [QA Architect] V1

- Run: the battery and Settings tests pass. Mutation check: 8 of 8 caught. The steps are tested at the first and last
  millivolt of each, and at the voltages just outside what a battery can have.
- Finding: no test let the radio come back after it went away, so nothing showed that the battery is asked for again at once.
- An older test forbade the word "Battery" on these pages. That was the old wish, it is taken out of the list.

## [Senior Test Engineer] V1

- The radio goes away, comes back with another voltage, and the new step is shown. In a4aee22b.

## [QA Architect] V2

- Coverage of changed lines (`--coverage`): 38 of 38. Branches: not measured, the tool gives lines only. The paths are
  answered, 0, too short, refused, out of range, radio away, radio back, page closed, and each has a test.
- Mutation check with five harder breaks: 3 of 5 caught.
- Survivor 1: nothing tested an answer that comes after the page was closed.
- Survivor 2: the check for "radio away" when the answer comes could be removed with no effect.

## [Senior Test Engineer] V2

- Survivor 1: a new test. Its first version failed for another reason (the page was still sliding away), so the break was
  "caught" by accident. The test now waits for the page to be gone, passes, and fails only when the rule is broken.
- Survivor 2: the check is removed, since losing the link already makes the question fail.

## [QA Architect] Verdict

Approved after two cycles. The whole suite: 2241 pass, 1 skipped, 0 fail (2,226 before). Bad path share of the new tests: about
half (no battery, refused, cut short, impossible voltage, radio away, page closed).

Not tested here: a real radio's voltage against a meter, that needs hardware.

## Commits

1. a4aee22b T-07: the radio's own battery in Settings (NEWCOMER-APP-66)
2. fb6bce31 T-07: test, a battery answer that comes after the page was closed
