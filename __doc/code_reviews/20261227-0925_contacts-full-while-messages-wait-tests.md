# Messages wait in the radio, also when it says "contacts full": tests

Command: `scripts/test.sh`, 2753 passed. Coverage in percent: not measured, a planted fault instead.

[QA Architect] **Report 1.** A reader found the gap: a radio that says "contacts full" while its groups are read at a start made the app tidy
the contacts, which takes the messages first, before the groups are known.

[Senior Test Engineer] The tidying now skips its turn while the messages wait. The start tidies by itself when they are let go. The new test
cuts the link right after "contacts full": the message is still in the radio, and comes in its group at the next start.

[QA Architect] **Report 2.** The condition taken out again: caught.
