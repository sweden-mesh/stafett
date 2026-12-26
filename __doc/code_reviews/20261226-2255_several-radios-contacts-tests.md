# Tests: contacts kept on the phone, from every radio

**Scope:** `KeptContacts`, the two new tables in the store (`keptContacts`, `keepContacts`), `AppState.known`, and the screens that list and name people.

## [QA Architect] First review
All existing tests passed unchanged, which says that one radio works as before, but nothing tested the new parts.

## [Senior Test Engineer] First round
27 new tests in all, those of the third round included. The store's rules run against both the real SQLite file and the one in memory. The rest: whose words count when two radios differ, a clock that was put back, a radio that lets go of a contact, a conversation that keeps one, two radios at the same moment, a full phone, a restart, a list never read, and another radio on the same link.

## [QA Architect] Second review
19 deliberate faults, 15 caught. Missed: another radio on the same link, two radios at the same moment, the order of the list, and the same contact given twice.

## [Senior Test Engineer] Second round
Those four tests were made sharper, and all 19 faults are caught. A screen test shows a person whom only the other radio knows.

## [QA Architect] Third review
An independent reader looked for faults in six promises. With one radio everything is as before, nothing is sent because of the change, and nothing secret is kept. With several radios four faults: writing to a person brought an older name back in the title, a radio left alone with an old name did the same, a contact dropped by a radio that had not said which one it is was taken from the one before, and the longer list was not told of when the second radio was added.

## [Senior Test Engineer] Third round
All four mended, each with a test. 6 more deliberate faults, all caught. The reader read the fixes: they hold. One rare case is left and written in the code: a contact whose clock was put back, dropped and taken in again by a radio while the app was away, keeps its old name with several radios until its clock has passed the old time.

## [QA Architect] Verdict
Good and bad paths: about half of the new tests are about something missing, wrong or late. Coverage was not measured as a number, the cases are listed above. Not tested on real radios, that is the bench ticket. 2825 tests passed in the whole suite. Approved.
