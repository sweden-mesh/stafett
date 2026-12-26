# The Play build's update inside the app

Scope: `play_update.dart`, `phone_play.dart`, what they changed in `app_update.dart` and `update_offer.dart`, and `StoreUpdate.kt`, read but not run.

## [QA Architect] First review

`scripts/test.sh`: 2,447 passed. `scripts/mutation-check.py test/app/mutations-play-update.txt`: 12 of 12 faults caught. Offered, declined, failed, fetched, fetched before the app was closed, and a restart that Play refuses each have a test.

## [Senior Test Engineer] Then

Nothing left to add from the list, so the second review looked at what happens in the middle of a fetch.

## [QA Architect] Second review

| Issue | Severity | Status |
|---|---|---|
| A still newer build found during a fetch set the page back to "Update", and a second press started a second fetch beside the first. The app looks each time it returns to the screen, also from Play's own question. | Medium, older for GitHub's updates too | Fixed: the running fetch ends first |
| Play says 0 bytes in all until it knows the size. The app handled it, no test held it. | Low | Test added |
| A fetch that ends past the size it was said to have | Low | Test added |
| Two comments said that the Play build asks nothing | Low | Corrected |

## [Senior Test Engineer] Then

Two tests and three deliberate faults added. For junior developers: a stream tells its listeners a moment later. The new test first stopped listening too early and missed the last event, although the app was right. Wait for the event queue before you stop.

## [QA Architect] Verdict

Approved. 15 of 15 faults caught. Lines covered: `play_update.dart` 13 of 13, `phone_play.dart` 19 of 19, `update_offer.dart` 82 of 82, `app_update.dart` 152 of 203. The rest of the last file is mostly the class that talks to GitHub over the network, older than this change.

Not measured: `StoreUpdate.kt`. Google's library only answers an app that was installed from Play, so the try on a Play test track stays open (NEWCOMER-APP-23). Both builds compile: the sideloaded APK has none of Google's classes, the Play APK has them and no permission to install packages.
