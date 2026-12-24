# A radio that learns its region gets it back: test review

**Change.** After an advert with the country's region, a radio set to "Let the radio decide" is first given the region it
held, then told to learn again. The firmware keeps whatever it holds when it is told to learn, so before this it kept the
country's.

[QA Architect] **Review 1.** Found by an independent reader. The old test could not see it, because its made-up radio always
answered with the same region, whatever it was sent.

[Senior Test Engineer] The new tests use a radio that holds what it was last given, as the firmware does. They cover a radio
with a region and one without, the work failing, twice in a row, and a radio that refuses to take the region back.

[QA Architect] **Review 2.** Six deliberate faults. Four were caught at once. One missed line turned out not to be needed and
was removed, after which the last one was caught.

[QA Architect] **Verdict: approved.** 2,297 tests passed before that line was removed, and the 316 tests of the region, the
first run and the radio's page after it. Not tried on a phone with a radio that learns.
