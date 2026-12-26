# Tests: nothing meant for one radio goes to another

A message goes out only through the radio it was written for, the list of groups belongs to the radio it was read from, and a received group message is filed only by the list of the radio it came through.

**[QA Architect] First review.** Four new tests failed on the old code, as they should, and passed on the new. A reader who did not write it then found two older ways to the same harm: the list of groups of the last radio was used until the new one's was read, and a region setting left on one radio was taken back on the next.

**[Senior Test Engineer]** Both closed, with tests for the list (empty until read, a failed reading, joining, leaving, the same radio back) and for the region setting on two radios.

**[QA Architect] Second review.** The reader found that a received message still waiting for its turn could be filed by another radio's list. Closed too. One of three deliberate faults was then missed: the test had sorted the message before the second radio came, so it never reached the rule.

**[Senior Test Engineer]** The test written again in the order the reader described, and one for a message whose radio goes before its frame is handed on.

**[QA Architect] Third review.** All deliberate faults on the outgoing side, the list and the filing rule are caught. Two are not caught, both checks in `_place` that matter only while messages of one radio still wait and another is already started: whether an answer close by came through the radio in use, and whether to read the groups again. Broken, they give a wrong "heard nearby" or needless reads, never a wrong group. They get their test with NEWCOMER-APP-9c, which has two radios started at once.

| Check | Result |
| --- | --- |
| `scripts/test.sh` | 2645 passed, 2 skipped |
| `flutter analyze` | no issues |
| Deliberate faults (`break-check.py`) | 17 of 19 deliberate faults caught, the two left described in the report |
| Coverage | not measured, the new branches have deliberate faults |
| Reader | four rounds, no way found to a wrong group or a wrong radio |

**Left, rows of their own:** a message is not kept when its radio goes before its groups were read once (NEWCOMER-APP-94), a group joined while the list is being read can be lost from it (NEWCOMER-APP-95).

**Verdict:** approved after three cycles.
