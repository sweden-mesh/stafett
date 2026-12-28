# Release checklist: Stafett on Google Play (TELAMON)

For the owner. Follows GPSim-lo's checklist (`/code/gps_trickster/gpsim-lo/docs/store/release-checklist.md`):
the TELAMON developer account already exists and is verified (organisation account, so no 12-tester
closed test). Anything marked "check in Play Console" may differ today.

## 0. Before the first upload

- [x] Decided 2026-12-12 (operator via PM): contact stafett@telamon.it; Swedish listing only when the
      app is in Swedish; target age 18+; `allowBackup="false"` (in the manifest); our own key to Play.
- [ ] Publish the privacy policy (`privacy-policy.md`) at https://telamon-it.github.io/stafett/privacy/.
- [ ] Screenshots and graphics (`screenshots.md`), and the foreground-service video (`permissions.md`).
- [x] Release key: `~/.config/stafett/stafett-release.jks` with `key.properties`, backed up in
      `~/.secrets/meshcore/stafett/` (since 2026-12-28). It is the key Play signs with (see below).
      SHA-256 of its certificate: `d5b7ebd1a4fdc8815b0b6923facf35607e0e2659da9f7d442ac727e62b495dc8`.
      The GitHub betas are signed with the same key, so a GitHub install and a Play install are
      the same signature on Play only if Play signs with it: decided 2026-12-12 ("3 yes"), upload this key
      as the **app-signing key** when enrolling in Play App Signing ("Use my own key" / export with the
      PEPK tool, as the Console instructs), so a tester moves from the GitHub APK to Play without
      uninstalling. A separate upload key is then optional.

## 1. Create the app

1. Play Console (TELAMON) > Create app: name "Stafett: MeshCore chat", default language English (US),
   App, Free. Accept the declarations.
2. The application id comes from the first upload: `se.telamon.stafett`. Permanent.

## 2. Build and upload

1. Build the bundle: `flutter build appbundle --release -Pstafett.play=true` with `ANDROID_HOME` set (the
   AAB, not the APK, goes to Play). Without `-Pstafett.play=true` it is the GitHub build, which updates
   itself from GitHub and asks to install packages: never upload that one. The Play build is offered its
   update inside the app by Google Play. Signed with the release key through `android/key.properties`.
   Ready 2026-12-12: `/srv/share/meshcore/stafett/releases/stafett-0.1.0-beta.2-2.aab` (0.1.0-beta.2, versionCode 2,
   commit 521eb1de, signed with the release key, certificate SHA-256 D5:B7:EB:D1...).
2. Version: `pubspec.yaml` `version: <name>+<code>`; every upload needs a higher code than the last.
3. Before each upload: install the release APK of the same commit on a phone and open it once.
4. Before each release, a GitHub beta too: somebody who did not write it has read every change since the last one, the
   fixes from a review included. beta.20 (2026-12-24) went out with a fault that a review's own fix had brought in; the
   next review found it two hours later.
5. Before each release: refresh MeshMapper's country areas for "See where relays are" and commit the
   result if it changed (the header of `lib/src/app/meshmapper_areas.dart` says when it was made):
   `curl -sS -A 'Mozilla/5.0' -o meshmapper.html https://meshmapper.net/` then
   `python3 -I scripts/make-meshmapper-areas.py meshmapper.html > lib/src/app/meshmapper_areas.dart`.
   Since 2026-12-25 MeshMapper answers scripts with "Automated clients are not allowed", so `curl` gives no list: skip
   the step, or save the page from an ordinary browser. The list of 2026-12-22 stands until then.
6. Internal testing > Create release > upload the AAB > roll out to the testers list; then closed or
   production as for GPSim-lo.

## 3. Store listing and App content

From `listing.md`, `data-safety.md`, `permissions.md`, `content-rating.md`. Category Communication.
Contains ads: No. Advertising ID: No.

## 4. After publishing

- Add the Play link to the GitHub README and to the GitHub releases' text.
- GitHub betas can continue beside Play (testers who want the newest build), signed with the same key.
