# Release checklist: Stafett on Google Play (TELAMON)

For the owner. Follows GPSim-lo's checklist (`/code/gps_trickster/gpsim-lo/docs/store/release-checklist.md`):
the TELAMON developer account already exists and is verified (organisation account, so no 12-tester
closed test). Anything marked "check in Play Console" may differ today.

## 0. Before the first upload

- [ ] Decide the open points: contact email (`listing.md`), Swedish listing now or later, target age
      (`content-rating.md`), `allowBackup="false"` (`data-safety.md`).
- [ ] Publish the privacy policy (`privacy-policy.md`) at https://telamon-it.github.io/stafett/privacy/.
- [ ] Screenshots and graphics (`screenshots.md`), and the foreground-service video (`permissions.md`).
- [x] Release key: `~/.config/stafett/stafett-release.jks` with `key.properties`, backed up in
      `/srv/share/hosting/stafett/` (2026-12-12). It becomes the **upload key** under Play App Signing.
      SHA-256 of its certificate: `d5b7ebd1a4fdc8815b0b6923facf35607e0e2659da9f7d442ac727e62b495dc8`.
      The GitHub betas are signed with the same key, so a GitHub install and a Play install are
      different signatures only after Play re-signs with its own app-signing key: a tester moving from
      the GitHub APK to Play must uninstall first (loses chats and settings), unless the key is uploaded
      to Play as the app-signing key (Play Console offers "use my own key"; **Decide**).

## 1. Create the app

1. Play Console (TELAMON) > Create app: name "Stafett: MeshCore chat", default language English (US),
   App, Free. Accept the declarations.
2. The application id comes from the first upload: `se.telamon.stafett`. Permanent.

## 2. Build and upload

1. Build the bundle: `flutter build appbundle --release` with `ANDROID_HOME` set (the AAB, not the APK,
   goes to Play). Signed with the release key through `android/key.properties`.
2. Version: `pubspec.yaml` `version: <name>+<code>`; every upload needs a higher code than the last.
3. Before each upload: install the release APK of the same commit on a phone and open it once.
4. Internal testing > Create release > upload the AAB > roll out to the testers list; then closed or
   production as for GPSim-lo.

## 3. Store listing and App content

From `listing.md`, `data-safety.md`, `permissions.md`, `content-rating.md`. Category Communication.
Contains ads: No. Advertising ID: No.

## 4. After publishing

- Add the Play link to the GitHub README and to the GitHub releases' text.
- GitHub betas can continue beside Play (testers who want the newest build), signed with the same key.
