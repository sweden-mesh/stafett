# Tests: several remembered radios, one connect at a time

**Scope:** `ConnectTurns`, `BleLink._attempt`, `close` and `_stopTry`, `Radios.linkFor`, `KeptRadio.writeAll` and `readAll`, the store's list of kept radios, and the search screen's `_search`.

## [QA Architect] First review
One link was tested alone. Nothing tested two links on one phone, and the setting held one radio.

## [Senior Test Engineer] First round
`two_ble_links_test.dart` puts two radios on one stand-in phone: the order asked for, a drop of one, a radio that cannot be reached, the pause before a second try, a link closed while it waits, a link closed while the phone still tries, Bluetooth switched off. The list is tested with the value a phone has today, a radio that comes twice, one that cannot be read, and a broken list.

## [QA Architect] Second review, deliberate faults
Three of the first 13 were missed. Two were in lines that did nothing and were removed. The third was a gap: a try ended by Bluetooth must give its turn away also when the phone never ends its call. A test was added. 14 of 14 faults in the final code are caught.

## [QA Architect] Third review, an independent reader who tried to break the promise
No deadlock and never two connects at once were found.

| Finding | Severity | Status |
| --- | --- | --- |
| Leaving the search screen in the moment the phone starts the search left it running, for ten seconds at most | Minor | Fixed, with a test |
| Closing and opening the same radio while a failed try is still disconnecting can fail the new try, the next one recovers | Minor, older than this change | Left |
| A turn lasts as long as the phone's disconnect, which has no limit of its own here, the Bluetooth library limits it | Limit | Known |

A first pairing that is never answered can hold the line for about 60 seconds.

## [QA Architect] Verdict
2705 tests passed in the whole suite. Approved. Not tried with two real radios, that is a ticket of its own.
