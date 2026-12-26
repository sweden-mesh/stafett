# Tests: the parts of one radio in one object

**Scope:** `RadioParts` and the `AppState` members that now read from it. A move, no new behaviour: no existing test was changed.

## [QA Architect] First review
All 562 tests of `test/app` passed unchanged. Nine deliberate faults were made in the moved lines, six were missed: closing the outbox, inbox, channels, contacts and session, and the time a radio gets to answer. The gaps are older than the move.

## [Senior Test Engineer] First round
`radio_parts_test.dart` builds one radio's parts alone. Each part must end its news when put away, the link must be left connected, and a silent radio must be given exactly the time asked for.

## [QA Architect] Second review
9 of 9 deliberate faults caught. Good and bad paths: one of each in the new file, the rest is covered by the unchanged tests of the app's state.

## [QA Architect] Verdict
2707 tests passed in the whole suite. Approved.
