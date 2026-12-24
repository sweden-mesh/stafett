# Test review: no waiting time on the nearby advert

2026-12-24, 20:19. Code: nearby_hello.dart and the three places with the button.

## [QA Architect] First review

The tests of the ten minutes went out with the rule: six of them, and the parts of five more. What the rule also gave has its
own tests: two taps at once send one advert, and the button is free again afterwards.

## [Senior Test Engineer] Changes

Three taps in a row send three adverts. A nearby advert and one to the whole mesh, asked for at the same moment, both go out.
The list of deliberate faults (test/firstrun/mutations-hello.txt) is written anew for the code as it is now.

## [QA Architect] Second review

Eleven deliberate faults in a copy, eleven caught. Looked for leftovers of the rule: the text, the setting and the clock are
gone from the code. A phone that had the old setting keeps one unused number, which nothing reads.

## [QA Architect] Verdict: approved

`scripts/test.sh`: 2,293 pass, 1 skipped. Pixel 6: two taps nine seconds apart, both "Done".
