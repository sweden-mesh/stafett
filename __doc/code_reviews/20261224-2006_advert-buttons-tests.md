# Test review: two small faults around the advert buttons

2026-12-24, 20:06. Code: nearby_hello.dart, and the buttons in conversations_screen.dart and new_chat_screen.dart.

## [QA Architect] First review

New: a silent radio, a connection that goes off before the answer, a phone that cannot read its settings, and an unforeseen
error on both screens. Two tests hung: after a silence the app waits for the radio to be quiet before it asks again, and the
tests' clock stood still.

## [Senior Test Engineer] Changes

A small helper lets the time pass until the outcome is there, so both the silence and the pause after it are part of the test.

## [QA Architect] Second review

Nine deliberate faults in a copy of the project, nine caught. A radio silent already at the region command gives "failed", for
no advert was asked for, and that is tested too. Not tested by itself: the warning colour of the new words on the settings
page, which is the same line of code as on the "New chat" page. Not tried on a phone: a radio that stays silent.

## [QA Architect] Verdict: approved

`scripts/test.sh`: 2,299 pass, 1 skipped.
