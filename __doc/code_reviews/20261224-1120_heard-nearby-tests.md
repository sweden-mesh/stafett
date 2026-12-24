# Test review: "Heard nearby" for group messages (T-06)

Scope: the code changed since f4d097fb and its tests. Commands: `scripts/test.sh`, `scripts/test.sh --coverage`,
`scripts/mutation-check.py` (breaks one line of the code at a time and expects a test to fail).

## [QA Architect] V1

- Run: outbox, scope, app state, store and mark tests, 493 pass. All 18 changed code lines are covered.
- Finding 1, a fault in the app: the sheet of a held message said "A relay nearby was heard passing it on" for a message
  where no relay was heard. No test asked for the words of the new state.
- Finding 2: the 15 second window was tested in its middle and long after it, never at its edges.
- Finding 3: no test had two messages waiting in one group, or a message to one person at the same time.

## [Senior Test Engineer] V1

- Finding 1: own sentence for the state, and a test for one and for two sends. The test
  holds the exact sentence.
- Findings 2 and 3: four tests. One answer comes at 14,999 ms of the second window and counts, one comes after 15,000 ms
  and does not. Two messages: only the one still waiting is marked. A message to one person is never marked.

## [QA Architect] V2

- Run: outbox tests, 60 pass. Mutation check: 3 of 5 caught.
- Survivor 1: the condition `message.nearby ||` could be removed with no effect, since such a message is no longer in the
  state "sent". A line that changes nothing should not be there.
- Survivor 2: the test for one person passed even with the rule broken. The made-up radio never said "sent", so no window
  was open and the test proved nothing. This is a false positive.

## [Senior Test Engineer] V2

- Survivor 1: the condition is removed from the code.
- Survivor 2: the made-up radio now answers "sent", and the test checks that the message is waiting. With the rule broken
  the test now fails.

## [QA Architect] Verdict

Approved after two cycles. The whole suite: 2,226 pass, 1 skipped, 0 fail (2,222 before). Changed code lines covered: 20 of 20. The
changed files stand at 97.1 to 100 % of their lines.

Bad path share of the tests for this state: 6 of 12 (answer too early, too late, in another group, over a relay, to one
person, retry refused). Branch coverage: not measured, Flutter's coverage gives lines only. The branches were judged by the
mutation check: 12 of 12 broken lines caught after V2.
