# The GPS bridge for several radios: tests

Scope: `lib/bridge/radios.dart`, `sender.dart`, `main.dart` and `test/bridge/radios_test.dart`. Coverage from `flutter test --coverage test/bridge`.

## [QA Architect] First review

The list of radios, the pile left by the other radio and the screen's choice were tested, 13 tests. Nine faults planted, eight caught. Missed: the
measured radio counted as "the other one". Not covered: a refused permission, Bluetooth off, the change from one radio to another.

## [Senior Test Engineer] What was done

- A test with a pile on both shelves and the server away: the screen shows 3 for the measured radio and 1 for the other.
- A refused permission and Bluetooth switched off, each with the way on from there.
- A change of radio in the middle: what the first one left goes under its own name, what the second one makes goes under its own.
- An answer the server could not take now stays for the next try.
- A second tap on the list could start two measurements. The list is now gone at the first tap.
- A getter that nothing used was removed.

## [QA Architect] Second review and verdict

Four more faults planted, all caught, and the missed one from the first round too. 76 tests in `test/bridge`, the whole suite 2768 passed.
Every line of `radios.dart` and `sender.dart` is covered, `main.dart` 75 of 88. Not covered: `main()` itself and the calls to Android's
own side, which need a phone. They are tried on the Pixel 6 with the next ticket. Approved.
