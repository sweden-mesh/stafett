# Play Store listing: Stafett

Published by TELAMON, as GPSim-lo is (same developer account). Paste each block into Play Console >
Grow > Store presence > Main store listing. Character counts are measured; Play counts characters.

Decisions of 2026-12-12 (operator via PM) are written where they apply.

## App name (max 30)

```
Stafett: MeshCore chat
```
22 characters.

## Short description (max 80)

```
Chat over your MeshCore radio. No mobile network, no account, no ads.
```
69 characters.

## Full description (max 4000), English (en-US, the default language)

2169 characters including line breaks.

```
Stafett is a chat app for people who have just got a MeshCore radio. Pair the radio over Bluetooth or plug it in with USB, and write in channels and direct messages that travel radio to radio, with no mobile network or internet connection.

Stafett sets the radio up for you: it chooses the right radio settings for your country and keeps the radio reachable, without asking you about presets or regions.

NO ACCOUNT. NOTHING ABOUT YOU SENT TO US.
The app never sends messages over the internet. Your messages, contacts and settings stay on your phone and on your radio.
- The app uses the internet for two things: map pictures from OpenStreetMap when a map is shown, and Sweden's recommended radio settings when you check a radio or log in to a repeater you manage
- No ads
- No analytics or usage statistics
- No crash reporting upload: after an error the app keeps a short text that you can read and send yourself, if you want to
- No account or sign-in
- No location tracking: the country comes from the mobile network; only a phone without one is asked once for a coarse position. If Android already allows it, the last position is also used for a message's way on the map and to find your county. Your phone's exact position goes only in an alarm you send, if you have switched that on

WHAT YOU CAN DO
- Channels: the public channel, hashtag channels, and private groups you join by code or QR.
- Direct messages to other MeshCore users, with delivery ticks.
- Works with any MeshCore companion radio.

WITH A LOU COMPANION RADIO
Radios with the lou companion firmware have more settings in the app:
- Power saving, with ready-made profiles.
- Quiet hours, and no beeps from the radio while the app is open.
- Blocked senders, kept in the radio.
- An alarm on the #sos channel, sent to everyone nearby who has that channel. It is not a replacement for emergency services.

WHAT YOU NEED
A MeshCore radio with companion firmware, over Bluetooth or USB. Stafett is not affiliated with the MeshCore project.

Stafett is open source (MIT), a fork of meshcore-open: https://github.com/sweden-mesh/stafett

Privacy policy: https://telamon-it.github.io/stafett/privacy/
```

## Full description, Swedish (sv-SE, a translation in Play Console)

2202 characters including line breaks.

```
Stafett är en chattapp för dig som just har skaffat en MeshCore-radio. Para ihop radion med Bluetooth eller koppla in den med USB, och skriv i kanaler och direktmeddelanden som går från radio till radio, utan mobilnät eller internet.

Stafett ställer in radion åt dig: den väljer rätt radioinställningar för ditt land och håller radion nåbar, utan att fråga om förinställningar eller regioner.

INGET KONTO. INGENTING OM DIG SKICKAS TILL OSS.
Appen skickar aldrig meddelanden över internet. Dina meddelanden, kontakter och inställningar stannar i telefonen och i radion.
- Appen använder internet till två saker: kartbilder från OpenStreetMap när en karta visas, och Sveriges rekommenderade radioinställningar när du kontrollerar en radio eller loggar in på en repeater du sköter
- Ingen reklam
- Ingen statistik eller analys
- Inga automatiska felrapporter: efter ett fel sparar appen en kort text som du själv kan läsa och skicka om du vill
- Inget konto eller inloggning
- Ingen platsspårning: landet tas från mobilnätet; bara en telefon utan mobilnät tillfrågas en gång om ungefärlig position. Om Android redan tillåter det används den senaste positionen också för ett meddelandes väg på kartan och för att hitta ditt län. Telefonens exakta position följer bara med ett larm du skickar, om du har slagit på det

DET HÄR KAN DU GÖRA
- Kanaler: den publika kanalen, hashtag-kanaler och privata grupper som du går med i via kod eller QR.
- Direktmeddelanden till andra MeshCore-användare, med leveransbockar.
- Fungerar med alla MeshCore-companionradior.

MED EN LOU-COMPANION
Radior med lou-companion-firmware har fler inställningar i appen:
- Strömsparläge, med färdiga profiler.
- Tysta timmar, och inga pip från radion medan appen är öppen.
- Blockerade avsändare, sparade i radion.
- Ett larm på kanalen #sos, som går till alla i närheten som har den kanalen. Det ersätter inte larmnumret 112.

DET HÄR BEHÖVER DU
En MeshCore-radio med companion-firmware, via Bluetooth eller USB. Stafett har ingen koppling till MeshCore-projektet.

Stafett är öppen källkod (MIT), en fork av meshcore-open: https://github.com/sweden-mesh/stafett

Integritetspolicy: https://telamon-it.github.io/stafett/privacy/
```

The app itself is in English only today (`lib/l10n/app_en.arb`). Decided 2026-12-12 (operator, "8 b"):
the Swedish listing is added only when the app has Swedish text; until then the store lists English only.

## Other listing fields

| Field | Value |
|-------|-------|
| App or game | App |
| Category | Communication |
| Tags | Check in Play Console (fixed list): messaging, offline, radio. |
| Default language | English (United States) |
| Free or paid | Free, no in-app products |
| Contains ads | No |
| Developer name | TELAMON |
| Contact email (public) | stafett@telamon.it (operator 2026-12-12) |
| Website | https://github.com/sweden-mesh/stafett |
| Privacy policy URL | https://telamon-it.github.io/stafett/privacy/ (`privacy-policy.md`) |
| Application id | se.telamon.stafett (permanent after the first upload) |
| Version | 0.1.0-beta.1 (versionCode 1) on GitHub; the first Play upload needs versionCode 2 or higher only if 1 was ever uploaded |

## Claims and where they were checked (2026-12-26, code of 6452910f)

| Claim | Source |
|-------|--------|
| The internet is used for two things in the Play build | Every `HttpClient` in `lib/`: `map_tiles.dart` (OpenStreetMap), `national_guidelines.dart` (meshcoresverige.se) and `app_update.dart` (GitHub, not in the Play build, `main.dart`). |
| The app never sends messages over the internet | Messages go only to the link to the radio (`lib/src/radio/`); neither of the two requests carries any. |
| A position is read four ways | `phone_country.dart`, `chat_screen.dart` (a message's way), `companion_check.dart` (the county), `alarm_sender.dart`. |
| No ads, analytics, crash upload | No such SDK in the dependencies. Reports: README "Reports" (kept locally, sent only by the user through the share sheet). |
| Bluetooth and USB | `universal_ble`, `flserial`; manifest `bluetooth_le` and `usb.host` features, both optional. |
| Country settings, no preset questions | README first paragraph; `lib/src/app/radio_map.dart`. |
| lou settings: power saving, quiet hours, blocked senders, #sos alarm | `lib/src/ui/screens/my_radio_lou.dart`, strings in `lib/l10n/app_en.arb`. |
| The alarm is sent only after a 3 s hold and a confirmation | `alarmHold`, `alarmConfirmTitle` in `app_en.arb`; a debug build never sends it (`alarmArmed = !kDebugMode`). |
| Links on the first-run screen open the browser | `lib/src/app/radio_map.dart` (meshcoresverige.se and others); opened by the system browser, not the app. |

## Policy notes

- The #sos alarm: describe it as a message to nearby radio users, never as an emergency service.
  Play's policies on emergency claims are strict; the text above says it does not replace 112.
- Reviewers cannot use the app without a MeshCore radio. See `release-checklist.md` (review notes
  and the demo video).
