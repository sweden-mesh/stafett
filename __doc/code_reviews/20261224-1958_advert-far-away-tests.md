# Test review: "Tell people far away I am here"

2026-12-24, 19:58. Code: lib/src/firstrun/nearby_hello.dart (sendToAll), lib/src/ui/screens/my_radio_screen.dart.

## [QA Architect] First review

Eight tests of the advert itself and five of the page. Eight deliberate faults were made in a copy of the project
(planning/tools/break-check.py). Seven were caught. Missed: the region in use taken instead of the country's. The first
tests only chose a county by hand, so a county learned from the relays nearby could have slipped through.

## [Senior Test Engineer] Changes

One more test: a county's region is learned and in use, and the advert still goes out with the country's.

## [QA Architect] Second review

The missed fault, and one more of the same kind (a county written straight into the code), are now caught. Also looked for:
two taps at once (one advert goes out), a radio that refuses the region (no advert), one that refuses the advert (the region
in use comes back), one that is not connected (nothing is sent), and the ten minutes of the nearby button (not touched).
Good and bad paths are 7 and 7 of 14. No further gap found.

Known, and its own ticket: a radio that does not answer at all may have sent the advert, but the app says it failed.

## [QA Architect] Verdict: approved

`scripts/test.sh`: 2,291 pass, 1 skipped, before the last test was added; that file alone with it: 20 pass. On a Pixel 6 one
tap gave one packet, heard directly and over one and two hops.
