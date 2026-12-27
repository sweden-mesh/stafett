# Two radios that are off for different reasons: tests and review

Code: `StartConnect`, `AppState.connect`, `reconnect`, `_open`. One thing moved: what the shell did after a setup is now `StartConnect.afterSetup`, so that a test can reach it. It does the same as before.
Command: `flutter test test/app/two_radios_off_test.dart`. Coverage is not measured, the table lists the paths.

## [QA Architect] First review
Sprint F40 had two faults of the same kind: a rule that was right for one radio was wrong for two that were off for different reasons. The tests held a pair at a time, chosen by hand.

## [Senior Test Engineer] What was added
Seven states for each of two radios: there, out of reach, without permission, PIN refused, Bluetooth off, closed on purpose, cable out. That is 49 pairs, for each of five events: the app starts, "Connect", a setup is over, both go off, "Connect" for one row.
The test counts how often each link is opened at once and in the first minute. A failure names the pair. Two more tests hold the last radio's setup, and a setup while the owner has disconnected.

## [QA Architect] Second review
The first version of the table never tried the second radio at the start. That was the test, not the app: it had closed the link itself, and the app adds a remembered radio as one that waits. It is now added as the app does it.

| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| The other radio's cable | Medium | Pulled out, it is not opened again by itself. The table says so with a note. | The next ticket (was NEWCOMER-APP-99). | Open |
| A PIN asked for unasked | None found | In no pair is a radio that refused its PIN opened without the start of the app or "Connect". | None needed. | Held by the table |

## Result
Eight faults planted in a copy, all caught. The whole suite: 3180 passed. Not tried on a phone or with real radios.
