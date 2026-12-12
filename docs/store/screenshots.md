# Play Console: screenshots, icon and feature graphic

Same rules as GPSim-lo (`/code/gps_trickster/gpsim-lo/docs/store/screenshots.md`): 2 to 8 phone
screenshots, PNG or JPEG, no alpha, each side 320 to 3840 px, the long side at most twice the short
one (crop a 1080 x 2400 phone shot to 1080 x 2160 or 1080 x 1920). Icon 512 x 512 PNG; feature
graphic 1024 x 500.

## Test data

- Two radios on the bench with invented names (for example "Anna" and "Bertil"), a test channel
  `#stafett-demo` and a private group "Familjen". Never show a real person's name, position or message,
  or real node names from the mesh.
- English, light theme, full battery, no other notifications.

## Shot list

| # | Screen | State |
|---|--------|-------|
| 1 | Conversations | Public, `#stafett-demo`, the group, one direct message; unread counts |
| 2 | Chat | A short conversation in the test channel with delivery ticks |
| 3 | First run | The country and radio set-up step |
| 4 | Join a group | The QR code of the test group |
| 5 | Settings with a lou radio | Power saving and quiet hours |
| 6 | Settings, the alarm | The #sos alarm control (not pressed) |

## Graphics

Not made yet: the 512 px icon can be cut from `android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png`
only if it is redrawn at 512 px (the launcher icon is 192 px). The feature graphic: plain, the app name and
one line, no device frames, no claims (see the ai-design-tells rules).
