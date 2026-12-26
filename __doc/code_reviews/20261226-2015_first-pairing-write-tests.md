# Tests: the first connection waits while the phone asks for the PIN

An ESP32 radio lets the app subscribe unpaired and asks for the PIN at the first write. The link now makes that write itself, inside the 60 seconds for the pairing, and a failure there is judged in one place after half a second.

**[QA Architect] First review.** The first fix waited, but an independent reader found that a wrong PIN could be told as a Bluetooth fault and asked for again and again. The stand-in for the radio failed with a code that the real package never gives.

**[Senior Test Engineer]** Five ways a wrong PIN can be told, a lost radio, Bluetooth off, and a close during the write.

**[QA Architect] Second review.** A second reader found the opposite: a lost link or a right PIN told as a wrong one, because the phone tells its events in no fixed order. The design was changed instead of patched, and each story is now told in both orders.

**[Senior Test Engineer]** Twelve cases in two orders each. A third reader found four narrow holes, closed with tests, except the separate queue for the pairing question, which the stand-in cannot show. A fourth reader found no fault.

| Check | Result |
| --- | --- |
| `scripts/test.sh` | 2,607 passed, 2 skipped |
| `flutter analyze` | no issues |
| Deliberate faults (`break-check.py`, `flutter test test/link`) | 17 of 17 caught |
| Pixel 6 and a Heltec V4 | PIN sent 18 s after the tap connected by itself, a wrong PIN gave the PIN page and no new question |
| Coverage | not measured, the branches of the new code are held by the deliberate faults |

**Verdict:** approved after four cycles.
