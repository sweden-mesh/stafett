# Tests for words on two lines in buttons and in the menu (NEWCOMER-APP-4, round 12)

## [QA Architect] Initial review

The Pixel 6 at the largest text showed two entries of the menu run into each other, and the new button's words touching its outline. No
test looked at the room around words that wrap.

## [Senior Test Engineer] First round

One test for the menu, at double and at usual text size: entries stand at least 16 apart, and an entry of one line is still 56 tall. The
button's test at the largest text now also measures the room above and below, and that the words are centred.

## [QA Architect] Second review and final verdict

Two changes were undone one at a time (`mutations-f24-t12.txt`), and a test failed each time. Not covered by a test: the same room in
the yellow button, which takes its measure from the same line of the theme. Coverage was not measured, there is no new branch. Approved.
