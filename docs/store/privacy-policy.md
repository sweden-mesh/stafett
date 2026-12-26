# Privacy policy draft for https://telamon-it.github.io/stafett/privacy/

The pages are written and committed in the TELAMON-IT/TELAMON-IT.github.io repository
(`/code/gps_trickster/telamon-pages`, `stafett/privacy/` in English and `stafett/privacy/sv/` in Swedish,
2026-12-12); the owner pushes it, with the TELAMON key. The text below is the English draft they were made from.

---

## Stafett privacy policy

Last updated: 2026-12-12

Stafett is published by TELAMON (AB TELAMON IT KONSULT). This policy covers the Stafett app for Android.

**Summary: Stafett sends nothing to us or to anyone else. It has no server, no account, and does not
use the internet.**

### What the app stores

Your messages, contacts, channels and settings are stored on your phone, in the app's private storage,
and on your MeshCore radio. We never receive them. Uninstalling the app deletes what it stored on the
phone; what is stored in your radio stays there until you change it in the radio.

### What leaves your phone

Only what you send to other people: a message you write goes over Bluetooth or USB to your own radio,
and your radio sends it over the air to other radios. Channel and direct messages are encrypted by
MeshCore; the public channel's key is publicly known, so anyone with a MeshCore radio can read the
public channel. Your radio's name, and a position if your radio is set to share one, are sent by your
radio as part of how MeshCore works.

### Permissions

- Bluetooth (nearby devices): to find and connect to your radio.
- Location (coarse), only if your phone has no mobile network to tell which country it is in: asked once,
  to find your country for the right radio region and settings. The last position the phone knows is looked
  up in a map built into the app and then forgotten: never stored, never sent.
- Location (exact), only if you switch on "Send where I am" beside the alarm: an alarm you send then says where your
  phone is, to everyone nearby who has the emergency group. It is read only while you send an alarm or one is out, for at most ten minutes, and Stafett does not store it. The
  screen stays on while the phone looks. A permission you give for the alarm is used for nothing else.
- Location, on Android 11 and older: Android also requires it for a Bluetooth search.
- Notifications: to show new messages, and while the app keeps the connection to your radio open.

### What the app does not do

No ads, no analytics, no tracking, no advertising ID, no crash reporting upload, no account. The app does
not have Android's internet permission.

### Error reports

After an error the app keeps one short text (app version, phone model, radio model, the kind of error;
no messages, names, keys or positions) and offers it at the next start. Nothing is sent unless you
choose to share it yourself, for example by email.

### Links

The first-run screen links to MeshCore community websites. They open in your browser and have their own
privacy policies. "See where relays are" opens your country's community website or, where there is none,
MeshMapper. Where MeshMapper has an area for your country, the link names that area (for example
`vina.meshmapper.net` for Vietnam), so MeshMapper can tell your country from it: never anything more precise
than the country.

### Children

Stafett is not directed at children.

### Changes

If this policy changes, the new version is published on this page with a new date.

### Contact

TELAMON, stafett@telamon.it
