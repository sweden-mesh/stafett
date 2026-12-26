# Tests: the service line, "radio disconnected" and "Disconnect" with several radios

**Scope:** `AppState.status`, `disconnect` and `connect`, `serviceWords`, and `RadioGone` with two radios.

## [QA Architect] First review
The notice was tested with one radio only. Nothing said what it does while another radio is still there, how many radios the service line counts, or what "Disconnect" does to the others. A first look at the code showed that "Disconnect" let go of the first radio only, so the notification's button would have left the other one connected.

## [Senior Test Engineer] First round
6 new tests: nothing is said while another radio is there, then once, 2 minutes after the last one goes; said also when the radio in use was closed on purpose and the other is out of reach; the count follows the radios as they come and go; "Disconnect" lets go of all, with no change of radio on the way, and "Connect" takes them back; "Connect" does not fail for another radio that is not there; the words, also for a radio without a name.

## [QA Architect] Second review
8 deliberate faults in the code, 7 caught. Missed: two statuses that differ only in the number of radios counted as the same.

## [Senior Test Engineer] Second round
That is checked now, and the fault is caught.

## [QA Architect] Verdict
Good and bad paths: four of the six tests are about a radio that goes, is closed or cannot be reached. Coverage was not measured as a number, the paths are listed above. Not tested on real radios, that is the bench ticket. 2793 tests passed in the whole suite. Approved.
