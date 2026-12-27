# Tests: which radio a message was sent from

Sprint F40, T-08, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
A message could go through another radio than the owner's first, under a name the owner did not see. The store kept that radio's key
and showed it nowhere. "Send again" already used the radio in use, but no test held it with two radios.

## [Senior Test Engineer] What was added
The name is kept with the message. Tests hold it in a group and to a person, through a change of order before the message is stored,
through every later report of its delivery, and across a restart of the app. With one radio nothing is kept, also after the other was
removed. "Send again" goes through the radio in use, and in an hour nothing is sent by itself. In a problem report each other radio
has one line, also one that is away, and its name and key are searched for in the text and are not there.

## [QA Architect] Second review
Of 14 deliberate faults 13 were caught. The one missed was the line after a pause in the chat, where a new group of bubbles begins. It
got a test, and the fault was planted again and caught. The three new pictures (light, dark, large text) were looked at.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 3131 passed |
| Deliberate faults | 14, all caught |
| Read by somebody else | No, the sprint's closing review does that |
| Real radios and a phone | Not tried, that is the bench (NEWCOMER-APP-9m) |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
