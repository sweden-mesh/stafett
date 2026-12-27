# Play Console: Data safety form

App content > Data safety. Answers for Stafett's Play build, from the manifest and the code
(2026-12-26). Check each against the Console's wording, which changes.

## What the Play build does on the internet

| Use | When | Who answers | What they can see |
|-----|------|-------------|-------------------|
| Map pictures (`map_tiles.dart`) | A map is shown: by itself on the page of a person whose position is known and of a repeater one has logged in to, and when the way of a message is opened | OpenStreetMap | The phone's internet address and the area looked at |
| Sweden's recommended settings (`national_guidelines.dart`) | The settings check is started, or somebody logs in to a repeater they manage | meshcoresverige.se, run by the maker of Stafett | The phone's internet address |

No name, account, identifier, message or key goes with them; they do say that the app is Stafett. The build from GitHub also asks GitHub for updates
(`app_update.dart`); the Play build asks Google Play on the phone instead.

## Two points to decide

**1. Map pictures.** The area looked at is often where the user is, so OpenStreetMap could tell roughly where they are.
Read the form's help on approximate location, and on data a service only uses to answer, before the answer "No" under
Location is kept. If in doubt, declare Location > Approximate location as shared, optional, purpose "App functionality":
too much said costs a line in the listing, too little can stop the app.

**2. Messages.** Stafett has no server, and no message goes over the internet. But a message the user writes leaves the phone: over Bluetooth or USB to the user's own
radio, and from there over the air to other users' radios. Play's form defines "collected" as data
transmitted off the device by the app.

- **Reading used here:** the transfer is the user's own action, to other people the user chose to
  write to, through the user's own hardware; neither the developer nor a third-party service ever
  receives the message. Play exempts "user-initiated" transfers the user reasonably expects, and data that
  never reaches the developer is not "collected" in the sense of the form. So: no data collected,
  no data shared.
- **Check in Play Console** (the help text beside the "collected" question). If the Console insists
  that messages count, declare: Messages > Other in-app messages: collected (not shared, not
  processed ephemerally, required for the app's function, purpose "App functionality"), and the same
  for Location > Approximate location if the user shares a position (see below). It does not change
  anything in the app.

## Keys of private groups (goes out with several radios)

Since the version that holds several radios, the app keeps the keys of the user's private groups, so that a new or reset
radio gets its groups back. They are encrypted with a key in Android's keystore, in the app's folder that is never backed
up, and go only to the user's own radios and to people the user shares a group with. A group that is deleted takes its key
along. Nothing is collected or shared in the sense of the form, so no answer below changes. The public privacy page gets
these lines on the day of that release, not before:

- English: "Stafett keeps the keys to your private groups on your phone, encrypted, so that a new radio can get your groups.
  They go only to the radios you connect and to people you invite. They are in no backup and no problem report. When you
  delete a group, its key is deleted too."
- Swedish: "Stafett sparar nycklarna till dina privata grupper i telefonen, krypterade, så att en ny radio kan få dina
  grupper. De går bara till radior du ansluter och till dem du bjuder in. De finns inte i någon säkerhetskopia eller
  felrapport. När du raderar en grupp raderas också dess nyckel."

## Overview questions

| Question | Answer | Justification |
|----------|--------|---------------|
| Does your app collect or share any of the required user data types? | No | See above. Messages, contacts and settings are stored in app-private storage (sqflite) and on the user's radio. |
| Is all of the user data collected by your app encrypted in transit? | Not applicable | If the form insists: channel and direct messages are encrypted by MeshCore (AES-128 per channel or per contact); the public channel's key is publicly known. |
| Do you provide a way for users to request that their data is deleted? | Not applicable | Uninstalling deletes the app's data; chats can be deleted in the app. Data in the radio stays in the radio. |
| Account creation | None | No accounts. |

## Data types

| Category | Collected | Shared | Justification |
|----------|-----------|--------|---------------|
| Location | No | No | Only on a phone with no mobile network to say its country, the app asks once for coarse location, and at each such start reads the last position Android knows, looks up the country in its built-in map and forgets the position: never stored, never sent (on-device processing is not collection). Where Android already allows it, the last position is read again for the map of a message's way and for the county in the settings check; it is not stored, and what the map's server can see is point 1 above. ACCESS_FINE_LOCATION is used for a Bluetooth search up to Android 11, and for the alarm when the user has switched on "Send where I am" (off from the start): the exact position is then sent in that alarm, and in a second one if it is found late, over the radio to other users, and never stored. With the switch off, the radio puts its own position in the alarm if it knows one; a permission given for the alarm is used for nothing else. Read Play's rule on user-initiated sharing again before the form is filled in. A position the radio itself shares (its own GPS, or one the user enters in the radio) is the radio's, sent by the radio. |
| Personal info | No | No | No accounts. The user's display name is set in the radio and sent with messages by the radio. |
| Messages | No (see the decision above) | No | Stored on the phone; sent only to the recipients the user writes to, over the radio. |
| Photos, videos, audio, files, calendar, contacts (phone) | No | No | Not accessed. |
| App activity | No | No | No analytics. |
| App info and performance | No | No | No crash upload. After an error the app keeps one readable text, offered at the next start; the user decides whether to send it through the share sheet. |
| Device or other ids | No | No | No advertising id. |

## Facts to have at hand

- `android:allowBackup="false"` (operator 2026-12-12, "2 yes", as GPSim-lo): Android Auto Backup does
  not copy chats or settings to a Google account, so chats do not leave the phone in a backup.
  Android 12 and later can still copy app data in a direct phone-to-phone transfer the user starts.
- After saving, the preview label should read "No data collected" and "No data shared", unless point 1 or 2 was declared.
