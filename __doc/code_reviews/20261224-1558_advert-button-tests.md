# Tests for the advert button in Settings (NEWCOMER-APP-73)

## [QA Architect] Initial review

"Tell people nearby I am here" was tested in New chat, on an empty People list and in the three dots. The new place, the top page of
Settings, had no test. It transmits, so what must hold is: never without a tap, never without the build's switch, one in ten minutes.

## [Senior Test Engineer] First round

Five tests in `my_radio_test.dart`: it stands there with a radio connected and sends nothing before a tap, a tap sends exactly one with
no hop and a second is refused, a radio that refuses shows the fault and may be tried again, it is gone when the switch is off or the
radio is disconnected, and it fits at the largest text. Two of the five are good paths, three are bad paths or limits.

## [QA Architect] Second review

The whole suite found one thing more: the rule that no ordinary sentence says a radio person's word. The word is the point of this
sentence, so `vocabulary_test.dart` lets in that sentence only, and still refuses the word everywhere else.

Seven rules were broken one at a time (`mutations-f24-t11.txt`), and a test failed each time, 7 of 7.

## [QA Architect] Final verdict

`scripts/test.sh`: 2,272 pass, 1 skipped, `flutter analyze` clean. Line coverage was not measured, every branch of the new code is
named above with its test. Approved.
