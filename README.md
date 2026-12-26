# Stafett

Stafett for MeshCore: a chat app for people who have just got a MeshCore radio. Channels and direct
messages, nothing else. The app sets the radio up and keeps it reachable without asking about presets or
regions.

Status: under construction. No release yet.

- Android first. Free, no account, no purchases, nothing sent anywhere by the app.
- A fork of [meshcore-open](https://github.com/zjs81/meshcore-open) (MIT): its protocol and USB code are
  kept unchanged and followed (`UPSTREAM`, `scripts/sync-upstream.sh`); the rest is written new.
- Not affiliated with the MeshCore project.

## Screenshots

<p>
<img src="docs/screenshots/1-welcome-light.png" width="200" alt="Welcome: connect your radio">
<img src="docs/screenshots/3-set-for-your-country-light.png" width="200" alt="The radio is set for the country the phone is in">
<img src="docs/screenshots/4-chats-light.png" width="200" alt="Chats">
<img src="docs/screenshots/5-chat-dark.png" width="200" alt="A chat with delivery marks, dark theme">
</p>

More, light and dark, in [docs/screenshots](docs/screenshots/). They are the widget tests' golden images
(invented names and messages); `scripts/copy-screenshots.py` copies them again after the goldens change.

## Build

Flutter 3.47.9, Java 17, the Android SDK.

    flutter pub get
    flutter analyze && flutter test
    flutter build apk --debug --target-platform android-arm64

## The country

The region and radio settings follow the country the phone is in (`lib/src/firstrun/country.dart`):
the mobile network's country first (no permission), then, only on a phone without one, the last known
position looked up in a built-in map (`assets/countries.json`, Natural Earth 1:50m, public domain,
made by `scripts/make-country-map.py`) after asking once for coarse location, then the SIM's country,
then the language setting. That position is never stored or sent. The phone's
exact position goes only in an alarm (`lib/src/app/alarm_sender.dart`), when the owner has switched that on.

## Reports

The app sends nothing. After an error it keeps one readable text (version, phone model, radio model, the
error's kind and stack; no message, name, key or position) and offers it at the next start; "Report a problem"
behind the three dots makes the same text by hand. The person reads it and the phone's share sheet sends it.
`--dart-define=STAFETT_REPORT_EMAIL=address` opens a mail app with that address instead. To add a link to
GitHub issues once the repository is public: one more button on `lib/src/ui/screens/report_screen.dart` that
opens `https://github.com/<owner>/<repo>/issues/new` through `Outside.open`, with nothing in the link.

## Languages

Every sentence is in `lib/l10n/app_en.arb`. A second language is one more file beside it, for example
`lib/l10n/app_sv.arb` with the same names: the code under `lib/src/ui/l10n/` is generated from the files by
`flutter pub get` and by every build and test run, and is not kept in git. A sentence a file leaves out is
shown in English.

## Layout

    lib/connector, lib/services, lib/utils   upstream's files, unchanged (see UPSTREAM)
    lib/src/                                 Stafett: link, radio, scope, store, app, ui
    third_party/flserial                     upstream's serial library

## Licence

MIT. See `LICENSE`: upstream's copyright notice stays, with Stafett's added.
