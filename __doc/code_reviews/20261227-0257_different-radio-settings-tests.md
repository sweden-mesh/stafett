# Tests: a radio that is not set like the first, in the list of the owner's radios

Sprint F40, T-07, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
Nothing said that two of the owner's radios had different radio settings. The first tests covered each setting, three radios, another
first radio, and one that is away. Of 16 deliberate faults 11 were caught. One missed guard did nothing, since a radio always agrees
with itself, and it was removed. A subscription that would have followed the wrong radio after a change of order was removed too,
because the list is already drawn again when the radio in use changes its region.

## [Senior Test Engineer] What was added
A radio that has just come back and has not said its region again is not compared, tried for the first and for the second. A region
that changes on the second radio alone is shown without anything else happening. A radio that has no region, on a phone without a
country, is not compared with what the first one learned.

## [QA Architect] Second review
The faults that were missed and still apply were planted again, and all are caught. The three new pictures (light, dark, large text)
were looked at.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 3117 passed |
| Deliberate faults | 15 that apply, all caught |
| Read by somebody else | No, the sprint's closing review does that |
| Real radios and a phone | Not tried, that is the bench (NEWCOMER-APP-9m) |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
