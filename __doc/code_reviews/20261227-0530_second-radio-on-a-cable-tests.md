# A second radio on a USB cable is opened again: tests and review

Code: `OwnRadios._onLink`, `_reopen`, `keep`; `FirstRunScreen.onSettled`; `StafettShell._settled`; the "Connect" button in the list of radios.
Commands: `flutter test test/firstrun/own_radios_test.dart test/ui/own_radios_list_test.dart test/ui/first_run_test.dart`, then `scripts/test.sh`. Coverage is not measured, the paths are listed.

## [QA Architect] First review
A Bluetooth link tries again by itself, a cable's does not. The first radio has `StartConnect` for that, the others had nobody, and an older test held it as a fact: "nothing else tries it".

## [Senior Test Engineer] What was added
A second radio's cable is pulled and stays out: one try at once, then after 1, 2, 5, 10 and 30 s, and it is there when the cable is. Twice in a row gives one set of tries.
Closed on purpose, disconnected and let go of: no try. Pulled out while disconnected: there with the next "Connect". In its own setup: no try behind the setup's back.
Put first in the order: looked after by one, not two. The older test now holds that the row has no button of its own and that the radio comes back.
The only radio, on a cable, whose setup was left while the one that was forgotten still closed. A setup that failed and is still open: the radio from before is left alone.

The planted faults found two weak places in the first version: main's test for the setup that was left did not bite here, and nothing held that a failed setup leaves the old radio alone. A guard for the first radio seemed to make no difference in these tests and was taken out. The whole suite then showed one try too many at each drop, in `test/background/reconnect_test.dart`, and it was put back.

## [QA Architect] Second review, by a reader who had not written it
| Issue | Severity | Description | Fix | Status |
|---|---|---|---|---|
| Pulled out before it was remembered | Low | A cable that went between the radio's answer and the saving was tried by nobody. | It is looked at once more when it is remembered. | Fixed, with a test |

Read without a fault found: two sets of tries at once, order against the first radio, the first one let go of, the app's start, a setup that fails, a setup after "Disconnect".

## Result
Faults planted in a copy: 7 in the last version, all caught. The whole suite: 3189 passed. Not tried with a real cable.
