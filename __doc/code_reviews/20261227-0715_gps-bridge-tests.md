# The GPS bridge, a test app beside Stafett: test review

Code: `lib/bridge/`, `android/app/src/bridge/`, three places in `android/app/build.gradle.kts`. Tests: `test/bridge/`.
The app stands between a radio and our own GPS service: it asks the radio for its position, puts the phone's own beside it,
sends both on, and gives the radio commands from a short list. It is built from a start file of its own.

## [QA Architect] First review

Run: `flutter test test/bridge`. All paths of the list, the guard, the storage, the server calls and the loops were listed and
matched with a test. Planted faults, each in a copy: four of the first 31 in the loops were missed.

| Issue | Severity | What was done | Status |
|---|---|---|---|
| Nothing noticed when a second send ran beside the first | Medium | the test now waits until the second one could have begun | fixed |
| A refused question was tested as a silent radio | Low | a test of its own | fixed |
| Two guards that no input could reach | Low | taken out | fixed |
| A position south or west of zero was shown as none | Low | found while reading the missed faults, mended with a test | fixed |

## [Senior Test Engineer] What was added

The radio in the tests can stay connected and refuse a write, as Android does when it is busy, and the storage can be full. Both
stand-ins fail like the real thing, and both had shown a fault.

## [QA Architect] Second review

A reader who did not write the code tried to get a command through that transmits, tells a secret or changes the radio, also in
the firmware's own code. None got through. The reader found seven other faults:

| Issue | Severity | What was done | Status |
|---|---|---|---|
| One refused write at the start left the app connected and never measuring | High | the start is tried again for as long as the link is there | fixed |
| A full disk ended the sending for good | High | no failure ends a loop | fixed |
| A command that never left the phone was told of as given | Medium | it is taken back, and readings and commands take turns | fixed |
| A wrong device name set the whole pile aside | Medium | the name is checked, a send stops after three, and what was set aside is tried again at the next start | fixed |
| A screen that ended late stopped the new screen's service | Medium | the service belongs to the screen that last started it | fixed |
| The phone's fix was timed by the phone's clock | Low | it has the GPS's own time | fixed |
| A command number the server cannot take stopped all later ones | Low | it is passed over | fixed |

## [QA Architect] Verdict

2729 passed, 60 of them for the bridge. Every planted fault in the final code is caught. The second reading found two small faults, a write that was on its
way when the link went and a command number far ahead, both mended. The third found one
rare case more, a late failure of an older write, mended by giving each write a verdict of its own.

The first full runs of the suite failed twice: a list of the files that may use the network lacked the bridge, and a test took a pause for
the end of a reading. The tests now wait for what they are about, and passed 18 of 18 runs with three at a time on one processor core.
One of them was then made stricter, for a second start loop, and passed 6 of 6.

Not measured: the Android side and the screen, which have run on no phone. They build for the phone, and are tried when the whole chain is
tried on the desk with a real radio.
