# Tests: the store knows which radio a message went through

Schema 8. A message keeps the public key of the owner's radio it went through, and an outgoing one is found by its outbox and the id in it, since each radio's outbox counts from 1.

**[QA Architect] First review.** The same rules run against the SQLite store and the one in memory. Of 14 deliberate faults 12 were caught, but two of those only failed to compile and proved nothing, and two were missed: the radio of a message from an unknown sender, and of a message whose radio went before it answered.

**[Senior Test Engineer]** A test for each miss, and the two faults written again so that they compile.

**[QA Architect] Second review.** 5 of 5 caught. The good and the bad paths are both there: two outboxes with the same id, one settled and the other not, no radio known, a radio that is not a key, a link that goes before the message is stored, a file from version 7. A reader who did not write it cut the upgrade off after every statement from versions 1 to 7, and every message and index held. Its two remarks were wording, corrected here.

| Check | Result |
| --- | --- |
| `scripts/test.sh` | all passed, before the last change of comments; the store and app tests again after it |
| `flutter analyze` | no issues |
| Deliberate faults (`break-check.py`) | all 15 caught in the end |
| Coverage | not measured, every new branch has a deliberate fault |

**Found beside it:** the retry of a group message can go out through another radio, a row of its own.

**Verdict:** approved after two cycles.
