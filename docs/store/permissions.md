# Play Console: permissions and declarations

Source: the release merged manifest of 0.1.0-beta.1 (targetSdk 36, minSdk 24), 2026-12-12.

## Permissions the release declares

| Permission | Up to | Use |
|------------|-------|-----|
| BLUETOOTH_SCAN (flag `neverForLocation`) | all | Find the user's radio. The flag tells Android the scan is never used to derive a location. |
| BLUETOOTH_CONNECT | all | Connect to the radio and talk to it. |
| BLUETOOTH, BLUETOOTH_ADMIN | Android 11 (`maxSdkVersion 30`) | The older names for the two above. |
| ACCESS_FINE_LOCATION | Android 11 (`maxSdkVersion 30`) | Android 6 to 11 allow a Bluetooth search only with the location permission. The app asks for it only on those versions (`lib/src/firstrun/phone_permissions.dart`, `scanNeedsLocation`) and never reads a location. |
| FOREGROUND_SERVICE, FOREGROUND_SERVICE_CONNECTED_DEVICE | all | Keep the link to the radio while the app is in the background, so messages arrive. |
| POST_NOTIFICATIONS | all | New messages, and the notification of the foreground service. |

Not declared: INTERNET (no network use at all), ACCESS_BACKGROUND_LOCATION, contacts, camera,
microphone, storage. `DUMP` appears in the merged manifest only as a protection on a library's
exported component (`android:permission="android.permission.DUMP"`), not as a permission the app
requests.

## Location permission declaration

Only on Android 11 and older, only for finding the radio over Bluetooth. Text, if the Console asks:

```
Stafett connects to the user's MeshCore radio over Bluetooth Low Energy. On Android 6 to 11, Android allows a Bluetooth device search only when the app holds the location permission, so Stafett requests ACCESS_FINE_LOCATION on those versions only (maxSdkVersion 30). The app never reads, stores or sends the phone's location. On Android 12 and later it uses BLUETOOTH_SCAN with neverForLocation and does not request location at all.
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
Stafett is a chat app for MeshCore LoRa radios (separate hardware). Without a radio the app shows its first-run screens and the search for a radio. A demonstration video of a full session (pairing, sending and receiving a message, the background notification) is linked here: <link>. The app has no login, no server and no internet permission.
```

**Decide:** whether to lend Google a radio is not an option; the video is what reviewers get.
