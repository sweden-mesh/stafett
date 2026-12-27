# Tests: private groups follow, their keys kept on the phone

Sprint F40, T-04, branch `several-radios`. Commands: `scripts/test.sh` in two shards, `planning/tools/break-check.py`.

## [QA Architect] First review
Four older tests held that a private group stays on its own radio. The operator chose otherwise, so they now hold that it goes
along, and that a name with # whose key is not its name still stays. The new tests found one fault in the code before anybody
read it: a private group that did not fit was named "#family" instead of "Family".

## [Senior Test Engineer] What was added
`group_keys_test.dart`: what is kept and what is not, a new name, a restart, forgetting while writing, joining again. A keystore
that keeps nothing, deletes nothing, or cannot open what it holds. In the app: a radio that was reset, another radio, two
radios, a full one, an archived group, a deleted one with no radio connected, and an app that is cut off in the middle of a
deletion. That no key is among the settings, chats or errors looked at.
`phone_secrets_test.dart`: a phone that never answers, one that fails, one without a keystore.

## [QA Architect] Second review
Faults that were missed at first led to four sharper tests, and to one guard being removed as it did nothing.

## Read by somebody who did not write it
The task was to get a key out, or to get a deleted group back, by reading the code. Three readings. No way to get a key out
was found: settings hold ids only, reports hold only the kind of an error, and the folder is in no backup.

1. Seven other findings. Mended: a group deleted just before the app was cut off came back, its deletion is now noted before
   the chat goes. A phone that never answers is given up after five seconds. A group joined again had no key kept until the
   next start. A good key could be lost in a failed rewrite. A key that cannot be opened no longer counts as had.
2. Four more, two of them brought by the mending: a locked copy could be left behind. The design was changed instead of
   patched: a key counts as gone only when the phone confirms it.
3. Nothing serious left. The group page now says that the key is kept only when it is.

Known and left: a private group whose name starts with #, or was cut in the middle of a sign, stays on its radio.
Not tried on a phone, that is part of the bench ticket. The Android code itself has no test of its own, it was read and compiled.

## Result
| Check | Result |
| --- | --- |
| Whole suite | 2940 passed |
| Deliberate faults | 35 planted, the final tests catch every one that is still in the code |
| Android code | Compiled in a debug build |
| Coverage | Not measured, each changed path was judged by the deliberate faults |

Verdict: approved.
