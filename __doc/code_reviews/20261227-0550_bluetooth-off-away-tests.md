# Bluetooth switched off while a radio is out of reach: tests and review

Code: `LinkBase.setState`. A link told only when its state changed, so one that was off already kept its old reason on the screen.
Commands: `flutter test test/link/ble_link_test.dart test/ui/own_radios_list_test.dart`, then `scripts/test.sh`. Coverage is not measured, the paths are listed.

## [QA Architect] First review
The link knew the new reason and nobody was told: the row said "Radio out of reach" and had no "Connect".

## [Senior Test Engineer] What was added
Bluetooth switched off while a retry waits: told once, and the same once more is not told. On the screen: both radios out of reach, Bluetooth off, both rows say so and have a "Connect", and both come back when Bluetooth does.

## [QA Architect] Second review, by a reader who had not written it
Every listener of a link was gone through for what a second "off" in a row does. Nothing is tried twice, no wait begins anew, and the notice that the radio is gone is said once. If that notice already says "out of reach" it keeps those words. No finding.

Known limit: a radio that has not been there since the app started learns of Bluetooth at its next try, 30 s later at most.

## Result
Two faults planted in a copy, both caught. The whole suite: 3201 passed. Not tried on a phone.
