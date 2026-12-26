# Tests: messages from several radios in one store

**Scope:** `AppState.addRadio`, the state each radio now has of its own in `RadioParts` (queue of store work, reading of contacts and groups, sent messages, heard paths, name of its outbox), and the tidier's question before each removal.

## [QA Architect] First review
The 564 older tests of `test/app` passed unchanged. Ten new tests use a second stand-in radio with its own key, contacts and slots. Sixteen deliberate faults were made, five were missed: the same number from two outboxes, a path heard by the second radio, a silent first radio whose message is already handed over, a link that is up when the radio is added, and whether the app is in front.

## [Senior Test Engineer] First round
One test for each miss. The test of the silent first radio had handed over nothing, so it never held the queue it was written for. It now checks that the message is handed over before it goes on.

## [QA Architect] Second review
16 of 16 caught. An independent reader then tried to break six promises. No message was lost or shown twice, but four faults were found, all with two radios only: an old name in the second radio changed a chat's title, the tidier could remove somebody who had just written through the second radio, an unknown sender could stay apart from a contact that only the first radio had, and a comment promised more than the code did.

## [Senior Test Engineer] Second round
All four mended, with four tests. Two of six new faults were missed at first: one test had never emptied the second radio's own contact list, the other showed a line that was not needed and was taken out.

The reader read the mends too: they hold. One rare edge was left, a contact without a name in the first radio took the title away. It is mended, with two tests, and both of its faults are caught. Accepted: a message still waiting in a silent second radio does not protect its sender from the tidier, since waiting for it would let that radio delay the tidying. The chat stays, only the first radio's contact goes.

## [QA Architect] Verdict
All deliberate faults caught. Good and bad paths: 8 and 10 of the 18 new tests. Known and left for later tickets: the owner's region choice reaches the first radio only, and nothing is sent through the second. 2725 tests passed in the whole suite. Approved.
