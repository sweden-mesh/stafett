# Play Console: screenshots, icon and feature graphic

Same rules as GPSim-lo (`/code/gps_trickster/gpsim-lo/docs/store/screenshots.md`): 2 to 8 phone
screenshots, PNG or JPEG, no alpha, each side 320 to 3840 px, the long side at most twice the short
one (crop a 1080 x 2400 phone shot to 1080 x 2160 or 1080 x 1920). Icon 512 x 512 PNG; feature
graphic 1024 x 500.

## How they are made

The app's own screens draw them in a test, with a scripted radio, so no phone, no radio and no real person is involved. Run both
again when a screen in the list has changed:

```
STORE_PICTURES=<folder> flutter test test/store/pictures_test.dart
FLUTTER_ROOT=<flutter> node scripts/store-graphics.js <folder>
```

The first gives six pictures of 1080 x 2160, the second `icon.png` (512 x 512) and `feature-graphic.png` (1024 x 500) from the
app's own vector icon, and takes the alpha channel out of the six pictures. The pictures have no status bar. They are not kept in the repository.

- Invented names only: Karin, Nils and Elsa, the test channel `#stafett-demo` and the private group "Family". Never a real
  person's name, position or message, or real names from the mesh.
- English, light theme.

## Shot list

| # | File | Screen |
|---|------|--------|
| 1 | `1-people` | Conversations with people, one unread |
| 2 | `2-groups` | Groups: Public, `#stafett-demo` and Family, one unread |
| 3 | `3-chat` | A chat with one person, with delivery ticks |
| 4 | `4-group-chat` | The same in a group |
| 5 | `5-join-a-group` | The QR code others scan to join a group |
| 6 | `6-radio` | My radio's page |

The first run and the alarm are not among them: the first is seen by everybody once, and an alarm in a shop window invites a try.
