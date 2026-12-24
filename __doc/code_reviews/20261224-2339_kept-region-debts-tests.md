# Test review: a radio gets its own region back after the app was ended

Subject: `lib/src/store/kept_scope_debts.dart` (new) and the parts of `lib/src/scope/scope_controller.dart` that keep
what a radio is owed. Commits 02c48e9d, caecde5c, 8d69cdc7.

Words used here: a radio is "lent" a region when the app sets the country's region for the seconds an advert takes.
It is then "owed" its own region until that has been set back.

## [QA Architect] V1

Command: `flutter test --concurrency=2 test/scope/scope_controller_test.dart test/store/kept_scope_debts_test.dart`.
169 passed. Four deliberate faults, one missed: the line that loads the debts when the app opens could be removed and
every test still passed. The tests attached the store themselves, so they never saw whether the app does it.

## [Senior Test Engineer] V1

A test that opens the whole app state with a stored debt and reads it back, then writes one more. The fault is caught.

## [QA Architect] V2, with an independent reader

The reader ran cases the tests did not have, and found two faults in the code:

| Finding | Severity | What happens | Fix |
|---|---|---|---|
| A store that never answers | Medium | The advert never ends and its button stays off | At most 2 seconds, then the advert goes on |
| Another radio connects while the store writes | Medium, rare | The new radio is lent the region, and nobody owes it its own | The advert fails with "the link was lost" and nothing is set |

One stale entry is accepted: the owner has since fixed, in another app, the very region that was lent. The radio is
then given its older one, once.

## [Senior Test Engineer] V2

One test for each, with a store that behaves like the real fault: one whose write never completes, one whose write
completes after the radios were swapped. Three deliberate faults, all caught. A test for an advert with no radio
connected, which no test had reached.

## [QA Architect] Verdict: approved

- Coverage (`flutter test --branch-coverage test/scope test/store/kept_scope_debts_test.dart`):
  kept_scope_debts.dart 20 of 21 lines, 13 of 14 branches, the missing one is the private constructor that is never
  called. scope_controller.dart 276 of 283 lines and 126 of 136 branches before the last test. None of the missing
  lines belong to this change.
- Good and bad path in the new tests: 9 good (given back, stored first, taken away after, read back), 15 bad (failing
  store, silent store, broken text in the store, swapped radio, no radio, refused region).
- Whole suite on caecde5c: 2,372 passed, 1 skipped. The controller's file with the last test: 160 passed.

## Commits

1. 02c48e9d, the debts are kept, with tests
2. caecde5c, the two faults the reader found, with tests
3. 8d69cdc7, the test with no radio
