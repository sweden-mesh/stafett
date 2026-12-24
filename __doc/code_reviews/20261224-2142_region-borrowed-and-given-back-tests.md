# The region an advert borrows is given back in the same turn: test review

**Change.** Replaces the first attempt of the same evening (region-given-back-tests). The app now reads what the radio holds,
sets the country's region only when the radio holds another, sends the advert, and gives the radio its own back before
anything else has its turn. If the radio refuses, the app remembers what it owes and gives it back before learning is
turned on again.

[QA Architect] **Review 1.** An independent reader broke the first attempt with seven orders of events, two of them ordinary
taps. The old tests tried only one order.

[Senior Test Engineer] One test for each order, and a made-up radio that holds, learns and refuses as the firmware does.

[QA Architect] **Review 2.** The reader found four more faults in the rewrite: a region learned since the last look was
lost, an answer without the learning byte hid that the radio can learn, a refused choice cancelled the debt, and an error
that is not the radio's stopped the queue for good. All four are fixed and tested, with a sweep that refuses each command in
turn in all four modes.

[QA Architect] **Review 3.** One of those fixes could rewrite a stock radio every minute. Fixed with the reader's own one
line correction, which the reader had tried, and tested with both choices.

[QA Architect] **Verdict: approved.** Twenty-one deliberate faults, all caught in the end, three of them only after a test was
added. The setup advert's tests changed in three places, because a radio that holds the right region already is now left as
it is, which saves a write to its memory. Not tried on a phone with a radio that learns. One rare case is left, in the
backlog as NEWCOMER-APP-81.
