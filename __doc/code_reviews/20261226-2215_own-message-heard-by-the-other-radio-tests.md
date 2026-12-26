# Tests: the owner's own message, heard by another of their radios

**Scope:** `OwnMessages` (new), its two places in `AppState`, and `sentAt` in both stores.

## [QA Architect] First review
The first version was a method in `AppState` that compared with the names of the radios that were on. Eight deliberate faults, one missed. Reading the code showed that a radio with a colon or a bracket in its name was never recognised.

## [Senior Test Engineer] First round
The owner's text is taken apart by the same code as the message heard before the two are compared. Four more tests, 7 of 7 faults caught.

## [QA Architect] Second review
An independent reader tried to break two promises: nobody else's message is hidden, and the owner's own is not shown twice. Five faults were found. The two likely ones: a radio that was off or renamed was not recognised. The most serious one: somebody with the owner's name, the same words and the same second was hidden, even with one radio.

## [Senior Test Engineer] Second round
The design was changed instead of patched. Every name a radio has sent under is kept by its key, the radio that hands a message over is never taken for its sender, a store that cannot be read hides nothing, and the store is asked for the exact second. A class of its own, tested alone, and two tests through the whole app for a renamed and switched-off radio and for a namesake with one radio.

## [QA Architect] Third review
14 deliberate faults, 13 caught. The one missed was a line that threw away names which could be read, it was removed. The reader read the new design: all five closed, and no new way to hide somebody else's message. Three rare leftovers, each can only show the owner's message once more, are accepted: one sent before this version and handed over after it, a name whose saving failed, and a chat deleted before the late message came.

## [QA Architect] Verdict
Good and bad paths: 9 tests where the message is known, 17 where it must be shown or the kept names cannot be read. Known and left: with several radios, a namesake's message with the same group, second and words, heard by the other radio, cannot be told from the owner's own. 2755 tests passed in the whole suite. Approved.
