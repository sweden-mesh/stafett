# Closing review of Sprint F44, the GPS test's app and service

Read by one independent reader from the seams outwards, and the fixes by a second one. Scope: the phone app that measures a radio's GPS (`lib/bridge`), the
service that keeps the readings (in the measuring project), the guide and the instruction page.

## Findings

| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| Two taps on "Another radio" | High | While Bluetooth let go slowly the second tap showed the list. The first radio's end then turned off the phone's GPS for the next one | The button rests until the radio is let go | Fixed |
| A stop during a start | High | A bridge that was stopped while it began went on and held the radio | A stopped bridge stays stopped | Fixed |
| Refused readings of the other radio | Medium | Neither shown nor sent again at the next start, against the guide | Every shelf is tried again at the start, and the number is shown | Fixed |
| The choice kept as two settings | Medium | An app ended between them would store one radio's readings as the other's | One setting | Fixed |
| A command queued without the disk | Medium | It was written to the ordinary disk and said to be queued, and the service never saw it | The command line checks the disk for queueing too | Fixed |
| "Waiting to be sent" never 0 | Low | The instruction asked the reader to wait for something that seldom happens | Says 10 at most, and names the other radio's line | Fixed |
| Same key as the collector's | Low | The container cannot see that key, so the check there says nothing | Said in the guide | Fixed |
| A full disk on the phone (second reader) | Medium | The measuring ended before it began, and nothing was sent, so the disk stayed full | Measures and sends all the same | Fixed |
| A screen closed while it reads its choice (second reader) | Low | Began a search that nobody saw | Asks whether the screen is there | Fixed |
| `/health` answers 200 when the disk goes away | Low | Readings are refused with 503 then, and wait on the phone | None: the phone's screen shows the 503 | Accepted |

## Ledger

| Part | Bugs | Side effects | Function | Leaks | Robustness |
|---|---|---|---|---|---|
| Change of radio, `main.dart` | two, fixed | one, fixed | as meant | none | full disk, fixed |
| Start and stop, `gps_bridge.dart` | one, fixed | one, fixed | as meant | none | full disk, fixed |
| `radios.dart`, `sender.dart` | one, fixed | none | as meant | none | one that fails is not in the way of the next |
| Service and command line | one, fixed | one, fixed | as meant | none | refuses a missing disk |

## Tests

Whole suite: 2774 passed. Twelve faults planted in the fixes, all caught, two of them only after a test was added. The service: 115 passed. Not tried on a phone: how Android itself lets go of a radio.
