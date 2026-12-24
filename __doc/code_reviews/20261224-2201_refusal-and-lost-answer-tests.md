# Tests: a refused advert, and a radio whose first answer is lost

**[QA Architect] First review.** Commands: `bash scripts/test.sh`, `flutter test test/scope`, `planning/tools/break-check.py`.
The suite failed once, and rightly: the new chat screen chose its warning colour by a list of its own and did not know the
new outcome. Six existing tests expected silence where the radio had refused.

**[Senior Test Engineer]** One rule (`helloFailed`) now gives the colour on both screens. The six expectations say "refused".
For the scope: four tests with a second radio whose first answer is lost, a stock one with each of the two automatic choices,
one that learns, and "Ask the relays now" before the radio has said what it is.

**[QA Architect] Second review.** Twelve deliberate faults, eleven caught. The missed one: without `_lastRead = null` the question
waits up to five minutes when the app is behind the screen. No test had the app there.

**[Senior Test Engineer]** A test with the app behind the screen. The fault is now caught.

**[QA Architect] Verdict: approved.** 2,327 tests, 12 of 12 faults caught. Line coverage not measured for these lines, each new line has
been broken instead. Good and bad paths: 4 of 6 new tests are bad paths, a lost answer is one by nature. Not tried on a phone.
