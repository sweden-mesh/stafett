# Tests: which of the owner's radios sends

**Scope:** the choice of the radio in use in `AppState` (`_choose`, `_takeOver`), the region given to every radio (`KeptOwnerScope.follow`, `KeptRegion`, `KeptVotes`, `ScopeController.heardByAnother`), the alarm's hold on its radio, and the screens that wrote to "the radio".

## [QA Architect] First review
14 new tests, 26 deliberate faults, 14 caught. Missed were late answers from a radio no longer in use, a group's own region through the second radio, groups copied to the radio in use, timers left behind, and news of an old choice of region.

## [Senior Test Engineer] First round
A test for each. All faults caught but one, which changes nothing the user can see: asking a radio twice at a change, where the second round replaces the first.

## [QA Architect] Second review
An independent reader tried to break five promises: one radio works as before, the change is at once and back after 10 seconds, work stays with its own radio, the regions are right, nothing throws at the close. Seven faults. The worst: an alarm being tried on one radio stopped when the first came back, and could not be cleared. A region learned by one radio was not known to the other.

## [Senior Test Engineer] Second round
The radio that has an alarm stays in use until the all-clear, as long as it is there. Every radio takes in the region announcements any of them hears. The region kept is the one of the radio in use. The battery shown is that of the radio in use. A radio added while the app closes is not started. Two faults concern steps no screen reaches before the list of radios, and are written into that ticket. 10 more deliberate faults, all caught.

## [QA Architect] Third review
The reader read the fixes: they hold, and with one radio nothing changes. One new fault of my own: a region only one radio had learned by itself was lost at a change. Mended with a test and 2 more deliberate faults, caught, together with two small ones, a late answer to "tell people nearby" and a close during an addition. Known and chosen: an alarm that nobody clears keeps its radio in use as long as that radio is there.

## [QA Architect] Verdict
Good and bad paths: half of the new tests are about a radio that goes, comes and goes, does not answer, or answers too late. Not tested on real radios, that is the bench ticket. 2787 tests passed in the whole suite. Approved.
