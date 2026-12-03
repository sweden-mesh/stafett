# Stafett

Stafett for MeshCore: a chat app for people who have just got a MeshCore radio. Channels and direct
messages, nothing else. The app sets the radio up and keeps it reachable without asking about presets or
regions.

Status: under construction. No release yet.

- Android first. Free, no account, no purchases, nothing sent anywhere by the app.
- A fork of [meshcore-open](https://github.com/zjs81/meshcore-open) (MIT): its protocol and USB code are
  kept unchanged and followed (`UPSTREAM`, `scripts/sync-upstream.sh`); the rest is written new.
- Not affiliated with the MeshCore project.

## Build

Flutter 3.47.9, Java 17, the Android SDK.

    flutter pub get
    flutter analyze && flutter test
    flutter build apk --debug --target-platform android-arm64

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
