# Several radios, messages wait for each radio's own groups: tests

The mend from main (report 20261227-0825) merged into the branch. Command: `scripts/test.sh`, 3306 passed. Coverage in percent: not measured,
planted faults instead.

[QA Architect] **Report 1.** After the merge 12 tests failed. They let a radio go before its groups were read, and expected its messages in
the phone's memory. Now the messages are still in the radio, which also survives that the app is closed.

[Senior Test Engineer] The memory is still needed when a radio answers that it cannot tell its groups. The tests reach it that way now. New: a
second radio that goes at its first start, with no and with one lost answer before, still has both its messages, does not hold the first
radio up, and gives them when it is back.

[QA Architect] **Report 2.** 5 faults planted: no wait, a wait that never ends, no second reading, a wait at every start, and no memory. All
caught. A reader tried several radios with the link cut at every question: no fault from there, and one gap that main had too, mended there
(report 20261227-0925).
