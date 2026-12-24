# Test review: "last heard" by your own radio, and names with a cut emoji (F24 T-05, T-06)

Scope: `Contact.lastHeard`, `wholeName` and the places that use them. Commands: `scripts/test.sh`, `scripts/mutation-check.py
test/ui/mutations-f24-t05-t06.txt`.

## [QA Architect] V1

- The first mutation run was made while two test files did not compile, so its "caught" said nothing for them. Repeated.
- Survivor: the time written in a repeater's row could still be the repeater's own. The order was tested, the text was not.

## [Senior Test Engineer] V1

- A row for a repeater whose clock says 2024, heard ten minutes ago, shows the time it was heard.

## [QA Architect] V2

- 10 of 10 caught. Looked for: a clock years ahead, a contact put in by hand and never heard, a radio that kept no time, an
  emoji cut after 1, 2 and 3 of its 4 bytes, a name that is only a cut emoji, a mark in the middle of a name, and a name kept
  on the phone before this change. Nothing more found.

## [QA Architect] Verdict

Approved after two cycles. The whole suite: 2,260 pass, 1 skipped, 0 fail (2,254 before).
Coverage: not measured this time, every changed line has a mutation that a test catches.

## Commits

1. F24 T-05, T-06: a repeater is dated by when your radio heard it; no half emoji in a name
