# Play Console: permissions and declarations

Source: `android/app/src/main/AndroidManifest.xml` and, for the Play build, `android/app/src/play/` (targetSdk 36, minSdk 24),
2026-12-26.

## Permissions the release declares

| Permission | Up to | Use |
|------------|-------|-----|
| BLUETOOTH_SCAN (flag `neverForLocation`) | all | Find the user's radio. The flag tells Android the scan is never used to derive a location. |
| BLUETOOTH_CONNECT | all | Connect to the radio and talk to it. |
| BLUETOOTH, BLUETOOTH_ADMIN | Android 11 (`maxSdkVersion 30`) | The older names for the two above. |
| ACCESS_FINE_LOCATION | all | (1) An alarm on the emergency group says where the phone is, only when the user has switched that on beside the alarm (off from the start). The switch asks; the position is read only while the alarm is held or is out, never stored, and at most two minutes old when it goes. The screen stays on while the alarm is tried or the place looked for, up to ten minutes for each, about twenty in all. When the switch is what gave the permission, nothing else in the app reads the position (`lib/src/app/alarm_sender.dart`, `PhonePlace.kt`). (2) Android 6 to 11 allow a Bluetooth search only with the location permission; there the app asks for it at the first start (`lib/src/firstrun/phone_permissions.dart`, `scanNeedsLocation`). |
| ACCESS_COARSE_LOCATION | all | Asked for once, and only when the phone has no mobile network country (no SIM, Wi-Fi only): the last known position is looked up in the built-in map (`assets/countries.json`) to find the country, for the right region and radio settings, and is then forgotten (`lib/src/firstrun/phone_country.dart`). Where the permission is already there, the last known position is read again, without asking, for the map of a message's way (`chat_screen.dart`) and for the county in the settings check (`companion_check.dart`). Never stored or sent; the map's pictures come from OpenStreetMap, which sees the area shown. |
| FOREGROUND_SERVICE, FOREGROUND_SERVICE_CONNECTED_DEVICE | all | Keep the link to the radio while the app is in the background, so messages arrive. |
| POST_NOTIFICATIONS | all | New messages, and the notification of the foreground service. |
| INTERNET | all | Map pictures from OpenStreetMap when a map is shown (a small one shows by itself on the page of a person whose position is known and of a repeater one has logged in to), and Sweden's recommended settings from meshcoresverige.se when a radio's settings are checked or somebody logs in to a repeater they manage. In the build from GitHub also the update check and the update itself, from GitHub. Never messages. |
| REQUEST_INSTALL_PACKAGES | all, not in the Play build | Install the update from GitHub that the user has chosen; Android asks first. |

Not declared: ACCESS_BACKGROUND_LOCATION, contacts, camera,
microphone, storage. `DUMP` appears in the merged manifest only as a protection on a library's
exported component (`android:permission="android.permission.DUMP"`), not as a permission the app
requests.

## Location permission declaration

Four uses, all in the foreground only. Text, if the Console asks:

```
Stafett uses location in four narrow ways, never in the background. (1) Country: the app needs the country the phone is in to choose the radio region and settings. It first asks Android for the mobile network's country, which needs no permission. Only on a phone without one (no SIM card, Wi-Fi only) does it ask once for coarse location, read the last position Android already knows, look up the country in a map built into the app, and discard the position. The position is never stored and never sent. (2) Bluetooth on Android 6 to 11: Android allows a Bluetooth device search only with the location permission, so it is asked for on those versions. On Android 12 and later the search uses BLUETOOTH_SCAN with neverForLocation. (3) Emergency alarm: a user can send an alarm over their own radio to people nearby. If they have switched on "Send where I am", the alarm carries the phone's exact position, so that help can find them. It is off from the start, asked for only by that switch, read only while an alarm is being sent or is out, sent only in that alarm, and never stored. A permission given for the alarm is used for nothing else. (4) Where coarse location is already allowed, the last position Android knows is read when the user opens the map of the way a message took, which ends at the phone, and when they check their radio's settings, to choose the county. It is not stored or sent. The map's pictures come from OpenStreetMap, which sees which area is shown.
```

## Foreground service declaration (type: connectedDevice)

One service, `se.telamon.stafett.LinkService`, `foregroundServiceType="connectedDevice"`, not exported.

```
Stafett is a messaging app for a MeshCore radio, a separate LoRa device the user pairs over Bluetooth or connects by USB. The foreground service of type connectedDevice keeps the connection to that radio open while the app is in the background or the screen is off, so incoming messages are received and shown as notifications, and messages the user wrote are delivered. It runs only while a radio is connected, shows a persistent notification, and stops when the user disconnects the radio or closes the app. Without it Android would close the Bluetooth connection and messages would be missed.
```

Video for the declaration (unlisted YouTube): 30 to 60 s, one take on a phone with a radio:
1. Open Stafett, the radio connects; the service's notification appears.
2. Leave the app (home screen, screen off).
3. A message from a second radio arrives as a notification while the app is in the background.
4. Disconnect the radio in the app; the notification goes away.

Use invented names on both radios and a test channel. Never show real people's names, positions or
messages.

## Notes for review (App access)

The app needs a MeshCore radio to do anything beyond the first-run screens. Text:

```
Stafett is a chat app for MeshCore LoRa radios (separate hardware). Without a radio the app shows its first-run screens and the search for a radio. A demonstration video of a full session (pairing, sending and receiving a message, the background notification) is linked here: <link>. The app has no login and no server. It uses the internet only for map pictures and for Sweden's recommended radio settings, never for messages.
```

Lending Google a radio is not an option; the video is what reviewers get.
