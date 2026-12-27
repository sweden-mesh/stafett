# A radio's key noted later when the phone was full: tests and review

Code: `OwnRadios._noteKey`, `keep`, and what it listens to.
Commands: `flutter test test/firstrun/own_radios_test.dart`, then `scripts/test.sh`. Coverage is not measured, the paths are listed.

## [QA Architect] First review
The key was saved only when a radio started. If the phone was full just then, and the radio never came back, the people only that radio knew could not be forgotten with it. They stayed in the list with nobody to reach them through.

## [Senior Test Engineer] What was added
A full phone at the start: the key is saved with the radio's next news, and a radio removed later while away takes those it knew with it. A key that is saved is not looked up again with every change. The same radio moved from Bluetooth to a cable on a full phone gets its new place saved as well.

## [QA Architect] Second review, by a reader who had not written it
No finding. Looked for: a key under the wrong radio, somebody else's contacts forgotten, a loop, work after the app is closed, and a stopped queue. An older limit stays: if the phone is full when a radio is kept, the radio itself is not saved until the next time the list is.

The third planted fault was missed at first. It needs the same radio in another place, which became the last of the three tests.

## Result
Three faults planted in a copy, all caught in the last version. The whole suite: 3204 passed. Not tried on a phone.
