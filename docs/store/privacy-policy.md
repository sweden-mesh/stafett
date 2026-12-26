# Privacy policy at https://telamon-it.github.io/stafett/privacy/

The page is the original: `stafett/privacy/` in English and `stafett/privacy/sv/` in Swedish, in the
TELAMON-IT/TELAMON-IT.github.io repository (`/code/gps_trickster/telamon-pages`). The owner pushes it, with the TELAMON
key. Below is the English page as text. Change both languages of the page first, then this copy, and do it before a
version that uses the internet or a position in a new way goes out, a beta too.

---

## Stafett privacy policy

App: Stafett (`se.telamon.stafett`) · Publisher: TELAMON · Last updated: 26 December 2026 · [På svenska](sv/)

Stafett is a chat app for MeshCore radios: you pair your own radio with the phone and write in channels and direct messages that travel radio to radio. In short: **we never receive your messages, contacts or settings, and the app never sends messages over the internet.** There is no account. The app does use the internet for three things: map pictures, updates, and Sweden's recommended radio settings. They are described below.

### What the app does not do

- No ads, no ad networks and no advertising ID.
- No analytics or usage statistics, and no automatic crash reporting.
- No tracking or third-party data-collection SDKs.
- No account, sign-in or email collection.
- No location tracking, and no location in the background.
- No access to contacts, photos, camera or microphone.
- No selling of data.

### Data that stays on your phone

- **Messages, contacts, channels, settings and the time of your latest alarm** are stored in the app's private storage on your phone and in your MeshCore radio. The phone also keeps your notes about people and groups, the earlier names of your contacts, how each message reached you and, if you ask for it, the password of a repeater you manage, encrypted. They are not included in Android's cloud backup.
- **Your country.** The app needs the country you are in to choose the right radio region and settings. It asks Android for the mobile network's country, which needs no permission. Only when the phone has no mobile network (no SIM card, Wi-Fi only, flight mode) does it use approximate location, and it asks for that permission once. If you allow it, the last position the phone already knows is looked up at each such start in a map built into the app, and then forgotten. Otherwise the SIM card's country or the phone's language is used.
- **Your position, where Android already allows it.** The map of the way a message took ends where your phone is, and the check of your radio's settings uses the county you are in. Both read the last position the phone already knows. Stafett does not ask for permission for this, and does not store the position or send it.

Uninstalling the app deletes what it stored on the phone. What is stored in your radio stays there until you change it in the radio.

### When the app uses the internet

As with any website, whoever answers can see your phone's internet address (IP address). The requests say that the app is Stafett. They carry no name, no account, no identifier and no messages.

- **Map pictures, when a map is shown.** They are fetched from OpenStreetMap, which can then see which area is shown. That may be where you, or the person or radio on the map, are. Some pages show a small map by themselves: the page of a person whose position is known, and the page of a repeater you have logged in to. If no map is shown, nothing is fetched. The pictures are kept on the phone only if you switch on "Keep map tiles for offline use", and you can delete them there. See [OpenStreetMap's privacy policy](https://osmfoundation.org/wiki/Privacy_Policy).
- **Updates.** If you installed Stafett from GitHub, the app asks GitHub for a newer version when you open it, at most every 15 minutes while it is on the screen, and each time you open Settings. The new version is fetched from GitHub when you choose to update. See [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement). If you installed it from Google Play, the app asks Google Play on your phone instead.
- **Sweden's recommended settings.** When you check your radio's settings, or log in to a repeater you manage, the app fetches the current recommendations from meshcoresverige.se, a website run by the maker of Stafett. The request says nothing about you or your radio. The comparison is made on the phone.

### What else leaves your phone

- **What you send to other people.** A message you write goes over Bluetooth or USB to your own radio, and your radio sends it over the air to other people's radios. Channel and direct messages are encrypted by MeshCore, but the public channel's key is publicly known, and anyone who knows the name of a hashtag group, such as #sos, can read it. Other people's radios can pass on what they hear, also to the internet. Your radio's name, and a position if your radio is set to share one, are sent by your radio as part of how MeshCore works.
- **Your region.** The country, or the county, found from your position can become your radio's region. The region is stored, and your radio sends it with your messages. For the county this happens only if you press Fix in the check of your radio's settings.
- **An emergency alarm.** It goes to everyone in reach who has the group #sos, with your radio's name and battery level, and your radio's position if the radio knows one. If you have switched on "Send where I am", it says exactly where your phone is instead. The phone's position is then read from the moment you hold the alarm button, while the app tries to send the alarm (at most ten minutes), and after that while it looks for your position (about ten minutes more). If the position is found late, it goes in a second alarm. Stafett does not store it. A permission you give for this is used for nothing else.
- **Reports, only if you choose.** After an error the app keeps one short text (time, app and Android version, phone model, radio model and firmware, the kind of error and where in the code it happened; no messages, names, keys or positions) and offers it at the next start. You can also write a report yourself. It is sent only if you send it, for example by email; we then receive the text and your email address.
- **Links.** The app links to websites, such as those of MeshCore communities. They open in your browser and have their own privacy policies. The link to MeshMapper, a map of radios, names the area for your country, never anything more precise.

### Permissions

- **Nearby devices (Bluetooth)**: to find and connect to your radio.
- **Approximate location**: only when the phone has no mobile network, asked once, to find your country (see above).
- **Exact location**: if you switch on "Send where I am" for the alarm. On Android 11 and older also for the Bluetooth search, because Android requires it.
- **Internet**: for the three things above.
- **Install apps**, only in the version from GitHub: to install an update you have chosen. Android asks you first.
- **Notifications** and a **foreground service (connected device)**: to show new messages and keep the connection to your radio open with the screen off, with a visible notification.

### Children

Stafett is not directed at children.

### Changes

If a future version handles data differently, this page will be updated before that version is released, and the date above will change.

26 December 2026: this page said that Stafett does not use the internet. That has not been true since test version 0.1.0-beta.9 of 20 December 2026. The page now says what the app does. The part about "Send where I am" applies from the version after 0.1.0-beta.21.

### Contact

Stafett is published by TELAMON (AB TELAMON IT KONSULT, Sweden). Questions about this policy: [stafett@telamon.it](mailto:stafett@telamon.it).
