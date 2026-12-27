import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/group_links.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/phone_permissions.dart';
import 'package:stafett/src/link/ble_faults.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/ui/screens/chat_screen.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';
import 'package:stafett/src/ui/screens/my_radio_screen.dart';
import 'package:stafett/src/ui/screens/new_chat_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/strings.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';

import '../link/slow_link.dart';
import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show setScope;
import 'first_run_support.dart';
import 'support.dart';

const kept = KeptRadio(RadioKind.bluetooth, boxId, name: boxName);
const cmdSetChannel = 32;

/// The words of the text with [key], or of the one text inside the widget with it.
String words(WidgetTester tester, String key) {
  final keyed = find.byKey(Key(key));
  final text = tester.widget(keyed) is Text ? keyed : find.descendant(of: keyed, matching: find.byType(Text));
  final found = tester.widget<Text>(text);
  return found.data ?? found.textSpan!.toPlainText();
}

/// A sentence with a part in bold is one text of several spans.
Finder sentence(String words) => find.textContaining(words, findRichText: true);

bool enabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>())).enabled;

/// How much of the quiet bar at the top is filled.
double progress(WidgetTester tester) => tester
    .widget<FractionallySizedBox>(find.descendant(of: find.byKey(const Key('progress')), matching: find.byType(FractionallySizedBox)))
    .widthFactor!;

/// The person comes back to the app from the phone's settings.
Future<void> comeBack(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await settle(tester);
}

/// The words nobody who has only used a chat app knows. None may stand in the first run.
const radioWords = [
  'bond', 'pairing', 'paired', 'gatt', 'code ', 'status', 'lora', 'repeater', 'preset', 'frequency', 'region',
  'firmware', 'node', 'flood', 'advert', 'mesh', 'permission ', 'device ', 'link', 'scan',
];

void main() {
  setUpAll(loadFonts);

  group('the welcome', () {
    testWidgets('the app\'s name, one sentence on what it does, and one button that starts setup', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.bluetooth = false;
      await showShell(tester, rig);
      expect(find.text('Stafett'), findsOneWidget);
      expect(
        words(tester, 'welcome'),
        'Chat with people nearby through small radios, with no mobile coverage and no internet.',
      );
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.byKey(const Key('status-line')), findsNothing, reason: 'the welcome is all of the screen');
      expect(find.byKey(const Key('new-chat')), findsNothing);
      expect(find.byKey(const Key('progress')), findsNothing);
      expect(rig.permissions.calls, isEmpty, reason: 'nothing is asked before the button');
      await tester.tap(find.widgetWithText(FilledButton, 'Connect your radio'));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(FirstRunScreen), findsOneWidget);
      // The way back: the arrow leads to the welcome again.
      await tester.pageBack();
      await closed(tester);
      expect(find.byKey(const Key('welcome')), findsOneWidget);
    });

    testWidgets('is not shown once there is a radio, or a chat', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await showShell(tester, rig);
      expect(find.byKey(const Key('welcome')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final alone = await openRig(tester);
      await tester.runAsync(() => alone.store.keepConversation(ConversationId.channel(publicSlot), title: 'Public'));
      await showShell(tester, alone);
      expect(find.byKey(const Key('welcome')), findsNothing);
      expect(statusLine(tester), 'No radio connected');
    });
  });

  group('the Bluetooth permission', () {
    testWidgets('one screen says what the phone will ask and why, and Android is asked at the press of the button', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.bluetooth = false;
      await startPairing(tester, rig);
      expect(find.text('Let Stafett look for your radio'), findsOneWidget);
      expect(
        find.text('Your phone will now ask if Stafett may find nearby devices. Allow it, so the app can find your radio.'),
        findsOneWidget,
      );
      expect(find.byType(FilledButton), findsOneWidget);
      expect(rig.permissions.calls, isEmpty);
      expect(rig.ble.calls, isNot(contains('startScan')));
      await press(tester, 'Continue');
      expect(rig.permissions.calls, ['askBluetooth']);
      expect(rig.ble.calls, contains('startScan'));
      expect(find.text('Looking for your radio'), findsOneWidget);
    });

    testWidgets('Android 12 and newer: the sentence says nothing about location', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.bluetooth = false;
      await startPairing(tester, rig);
      expect(find.text(strings.bluetoothWhy), findsOneWidget);
      expect(find.text(strings.locationWhy), findsNothing);
      expect(find.textContaining('ocation'), findsNothing);
    });

    testWidgets('Android 11 and older: location is what the phone asks about, and Stafett does not read the position', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..oldAndroid = true
        ..bluetooth = false;
      await startPairing(tester, rig);
      expect(find.text(strings.locationWhy), findsOneWidget);
      expect(find.text(strings.bluetoothWhy), findsNothing);
      expect(strings.locationWhy, startsWith('Your phone will now ask about your location'));
      expect(strings.locationWhy, endsWith('Stafett does not keep your position.'));
      expect('. '.allMatches(strings.locationWhy).length, 1, reason: 'two sentences');
      expect(rig.permissions.calls, isEmpty);
      expect(rig.ble.calls, isNot(contains('startScan')));
      await press(tester, 'Continue');
      expect(rig.permissions.calls, ['askBluetooth']);
      expect(rig.ble.calls, contains('startScan'));
    });

    testWidgets('Android 11 and older, location given before: no sentence, the search starts at once', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.oldAndroid = true;
      await startPairing(tester, rig);
      expect(find.text(strings.locationWhy), findsNothing);
      expect(rig.permissions.calls, isEmpty);
      expect(rig.ble.calls, contains('startScan'));
    });

    testWidgets('Android 11 and older, location refused: the same words as for Bluetooth, the cable still offered', (tester) async {
      final rig = await openRig(tester);
      rig.usbPorts = [usbPort];
      rig.permissions
        ..oldAndroid = true
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refused;
      await startPairing(tester, rig);
      await press(tester, 'Continue');
      expect(find.text('Stafett cannot look for your radio'), findsOneWidget);
      expect(words(tester, 'refused'), strings.bluetoothRefused);
      expect(find.text(strings.locationWhy), findsNothing);
      expect(find.text('Ask again'), findsOneWidget);
      expect(rig.ble.calls, isNot(contains('startScan')));
      await press(tester, 'Radio on the USB cable');
      await closed(tester);
      expect(rig.ble.calls, isNot(contains('startScan')));
      expect(statusLine(tester), 'Connected');
    });

    testWidgets('given before: no sentence, the search starts at once', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      expect(find.text(strings.bluetoothWhy), findsNothing);
      expect(rig.permissions.calls, isEmpty);
      expect(rig.ble.calls, contains('startScan'));
    });

    testWidgets('refused: what to do, a cable is said to work too, and asking again works', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refused;
      await startPairing(tester, rig);
      await press(tester, 'Continue');
      expect(find.text('Stafett cannot look for your radio'), findsOneWidget);
      expect(words(tester, 'refused'), 'Without a yes to the phone\'s question, the app cannot find your radio. Ask again and allow it.');
      expect(find.text(strings.usbHint), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(rig.ble.calls, isNot(contains('startScan')));
      rig.permissions.bluetoothAnswer = Permit.granted;
      await press(tester, 'Ask again');
      expect(rig.permissions.calls, ['askBluetooth', 'askBluetooth']);
      expect(find.text('Looking for your radio'), findsOneWidget);
    });

    testWidgets('refused for good: the settings are offered with the way through them, and a later try asks again', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refusedForGood;
      await startPairing(tester, rig);
      await press(tester, 'Continue');
      expect(
        words(tester, 'refused'),
        'The phone no longer asks. Open the settings, tap Permissions, then allow Nearby devices.',
      );
      expect(find.text('Ask again'), findsNothing);
      await press(tester, 'Open settings');
      expect(rig.permissions.calls.last, 'openAppSettings');
      rig.permissions.bluetoothAnswer = Permit.granted;
      await press(tester, 'Try again');
      expect(find.text('Looking for your radio'), findsOneWidget);
    });

    testWidgets('Android 11 and older, refused for good: the settings\' name for it is "Location"', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..oldAndroid = true
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refusedForGood;
      await startPairing(tester, rig);
      await press(tester, 'Continue');
      expect(words(tester, 'refused'), 'The phone no longer asks. Open the settings, tap Permissions, then allow Location.');
      expect(find.textContaining('Nearby devices'), findsNothing);
    });

    testWidgets('refused for good, then allowed in the settings: the search starts when the person comes back', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refusedForGood;
      await startPairing(tester, rig);
      await press(tester, 'Continue');
      await press(tester, 'Open settings');
      await comeBack(tester);
      expect(rig.ble.calls, isNot(contains('startScan')), reason: 'still refused');
      expect(find.byKey(const Key('refused')), findsOneWidget);
      rig.permissions.bluetooth = true;
      await comeBack(tester);
      expect(rig.ble.calls, contains('startScan'));
      expect(find.text('Looking for your radio'), findsOneWidget);
      expect(rig.permissions.calls.where((c) => c == 'askBluetooth').length, 1, reason: 'Android is not asked again');
    });

    testWidgets('refused, with a radio on the cable: the cable needs no permission', (tester) async {
      final rig = await openRig(tester);
      rig.usbPorts = [usbPort];
      rig.permissions
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refused;
      await startPairing(tester, rig);
      expect(find.text('Radio on the USB cable'), findsOneWidget, reason: 'offered before anything is asked');
      await press(tester, 'Continue');
      expect(find.text(strings.usbHint), findsNothing, reason: 'the radio on the cable is there to tap');
      await press(tester, 'Radio on the USB cable');
      await closed(tester);
      expect(rig.ble.calls, isNot(contains('startScan')));
      expect(statusLine(tester), 'Connected');
      expect(await rig.store.loadKeptRadio(), const KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'));
    });

    testWidgets('a phone that cannot search with what the app may ask for: what to do, the cable still offered', (tester) async {
      final rig = await openRig(tester);
      rig.ble.scanError = const BleFailure(BleFailureKind.permission);
      await startPairing(tester, rig);
      expect(words(tester, 'fault-happened'), 'Stafett cannot look for your radio');
      expect(words(tester, 'fault-todo'), 'The phone no longer asks. Open the settings, tap Permissions, then allow Nearby devices.');
      expect(find.byKey(const Key('fault-details')), findsNothing);
      expect(find.text(strings.usbHint), findsOneWidget);
      await press(tester, 'Open settings');
      expect(rig.permissions.calls, ['openAppSettings']);
      rig.usbPorts = [usbPort];
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(find.text(strings.usbHint), findsNothing);
      expect(find.text('Radio on the USB cable'), findsOneWidget);
    });

    testWidgets('the same on Android 11 and older says "Location"', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.oldAndroid = true;
      rig.ble.scanError = const BleFailure(BleFailureKind.permission);
      await startPairing(tester, rig);
      expect(words(tester, 'fault-todo'), 'The phone no longer asks. Open the settings, tap Permissions, then allow Location.');
    });
  });

  group('the phone\'s location switch, on Android 11 and older', () {
    Future<Rig> switchedOff(WidgetTester tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..oldAndroid = true
        ..locationOn = false;
      return rig;
    }

    testWidgets('off: no search that would find nothing, one sentence on what to do, and a button to the settings', (tester) async {
      final rig = await switchedOff(tester);
      await startPairing(tester, rig);
      expect(rig.ble.calls, isNot(contains('startScan')));
      expect(find.text('Switch on Location on the phone'), findsOneWidget);
      expect(
        find.text(
          'This phone finds a radio only while its Location is switched on, so switch it on and come back here. '
          'Stafett does not keep your position.',
        ),
        findsOneWidget,
      );
      expect(find.text(strings.usbHint), findsOneWidget);
      await press(tester, 'Open location settings');
      expect(rig.permissions.calls, ['openLocationSettings']);
      expect(find.widgetWithText(FilledButton, 'Open location settings'), findsOneWidget);
    });

    testWidgets('switched on in the settings: the search starts when the person comes back', (tester) async {
      final rig = await switchedOff(tester);
      await startPairing(tester, rig);
      await press(tester, 'Open location settings');
      await comeBack(tester);
      expect(rig.ble.calls, isNot(contains('startScan')), reason: 'still off');
      rig.permissions.locationOn = true;
      await comeBack(tester);
      expect(rig.ble.calls, contains('startScan'));
      expect(find.text('Looking for your radio'), findsOneWidget);
    });

    testWidgets('"Try again" looks at the switch again', (tester) async {
      final rig = await switchedOff(tester);
      await startPairing(tester, rig);
      await press(tester, 'Try again');
      expect(find.text('Switch on Location on the phone'), findsOneWidget);
      expect(rig.ble.calls, isNot(contains('startScan')));
      rig.permissions.locationOn = true;
      await press(tester, 'Try again');
      expect(rig.ble.calls, contains('startScan'));
    });

    testWidgets('it is looked at after the permission too, and before every search', (tester) async {
      final rig = await switchedOff(tester);
      rig.permissions.bluetooth = false;
      await startPairing(tester, rig);
      expect(find.text(strings.locationWhy), findsOneWidget);
      await press(tester, 'Continue');
      expect(find.text('Switch on Location on the phone'), findsOneWidget);
      rig.permissions.locationOn = true;
      await press(tester, 'Try again');
      await tester.pump(const Duration(seconds: 10));
      rig.permissions.locationOn = false;
      await press(tester, 'Search again');
      expect(find.text('Switch on Location on the phone'), findsOneWidget);
    });

    testWidgets('a cable needs neither: the radio on it connects with the switch off', (tester) async {
      final rig = await switchedOff(tester);
      rig.usbPorts = [usbPort];
      await startPairing(tester, rig);
      await press(tester, 'Radio on the USB cable');
      await closed(tester);
      expect(statusLine(tester), 'Connected');
    });

    testWidgets('Android 12 and newer: the switch is nothing to the search', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.locationOn = false;
      await startPairing(tester, rig);
      expect(rig.ble.calls, contains('startScan'));
      expect(find.textContaining('Location'), findsNothing);
    });
  });

  group('the list of radios', () {
    testWidgets('names and how close each is, in the order found; a radio seen again stays one row', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      expect(find.text('Looking for your radio'), findsOneWidget);
      expect(sentence('PIN'), findsNothing, reason: 'nothing to tap yet');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      seeTwo(rig);
      await settle(tester);
      expect(find.text('Which radio is yours?'), findsOneWidget);
      expect(find.text('Looking for your radio'), findsNothing);
      expect(find.text(boxName), findsOneWidget);
      expect(find.text('Very close'), findsOneWidget);
      expect(find.text('Further away'), findsOneWidget);
      expect(find.textContaining('-52'), findsNothing);
      expect(find.textContaining('dBm'), findsNothing);
      expect(find.textContaining('ignal'), findsNothing);
      rig.ble.see(const FoundRadio(id: boxId, name: boxName, signal: -75));
      rig.ble.see(const FoundRadio(id: 'C4:5B:BE:00:00:01', name: '', signal: -60));
      await settle(tester);
      expect(find.text(boxName), findsOneWidget);
      expect(find.text('Close by'), findsOneWidget);
      expect(find.text('Radio without a name'), findsOneWidget);
      expect(tester.getTopLeft(find.text(boxName)).dy, lessThan(tester.getTopLeft(find.text(otherName)).dy));
      expect(tester.getTopLeft(find.text(otherName)).dy, lessThan(tester.getTopLeft(find.text('Radio without a name')).dy));
    });

    testWidgets('over the list: which radio to pick, and nothing about a PIN, which nothing asks for yet', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      expect(find.byKey(const Key('pick-closest')), findsNothing, reason: 'nothing to pick yet');
      seeTwo(rig);
      await settle(tester);
      expect(words(tester, 'pick-closest'), 'The radio that says “Very close” is most likely yours.');
      expect(find.text('Very close'), findsOneWidget, reason: 'the words the sentence points at are on a row');
      expect(tester.getTopLeft(find.byKey(const Key('pick-closest'))).dy, lessThan(tester.getTopLeft(find.text(boxName)).dy));
      expect(sentence('PIN'), findsNothing);
      expect(sentence('123456'), findsNothing);
    });

    testWidgets('a row has an arrow, and the line between two rows stops at both margins', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      seeTwo(rig);
      await settle(tester);
      expect(find.descendant(of: find.byKey(const Key('radio-$boxId')), matching: find.byIcon(Icons.chevron_right)), findsOneWidget);
      final line = tester.widget<Divider>(find.byType(Divider).first);
      expect(line.indent, Space.m);
      expect(line.endIndent, Space.m);
    });

    testWidgets('a radio on the cable stands first, in plain words, and needs no PIN sentence', (tester) async {
      final rig = await openRig(tester);
      rig.usbPorts = [usbPort];
      await startPairing(tester, rig);
      expect(find.text('Which radio is yours?'), findsOneWidget);
      expect(find.text('Heltec V3, plugged into the phone'), findsOneWidget);
      expect(sentence('PIN'), findsNothing);
      seeTwo(rig);
      await settle(tester);
      expect(tester.getTopLeft(find.text('Radio on the USB cable')).dy, lessThan(tester.getTopLeft(find.text(boxName)).dy));
      expect(strings.usbDetail(''), 'Plugged into the phone');
    });

    testWidgets('with none found, one line on what to do comes after 4 seconds, not at once, and goes when one shows up', (tester) async {
      expect(FirstRunScreen.sayHoldCloseAfter, const Duration(seconds: 4));
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      // One second has gone by in the screen change.
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('hold-close')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(words(tester, 'hold-close'), 'Switch the radio on and hold it near your phone.');
      expect(find.text('Looking for your radio'), findsOneWidget);
      seeTwo(rig);
      await settle(tester);
      expect(find.byKey(const Key('hold-close')), findsNothing);
    });

    testWidgets('the search ends after 10 seconds; with nothing found the screen says so, with one button', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      expect(rig.ble.scanTimeout, const Duration(seconds: 10));
      expect(find.text('Search again'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
      expect(find.byKey(const Key('no-radio')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Your radio did not show up'), findsOneWidget);
      expect(words(tester, 'no-radio'), 'Check that it is switched on and near your phone, then search again.');
      expect(find.byKey(const Key('hold-close')), findsNothing);
      expect(find.text(strings.usbHint), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Search again'), findsOneWidget);
      final scans = rig.ble.calls.where((c) => c == 'startScan').length;
      await press(tester, 'Search again');
      expect(rig.ble.calls.where((c) => c == 'startScan').length, scans + 1);
      expect(find.text('Looking for your radio'), findsOneWidget);
      expect(find.byKey(const Key('hold-close')), findsNothing, reason: 'the wait starts over');
    });

    testWidgets('the search ended with radios found: they stay, and searching again is a quiet button', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      seeTwo(rig);
      await settle(tester);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text(boxName), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Search again'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('with animations removed on the phone, the word stands alone', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig, still: true);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Searching'), findsOneWidget);
    });

    testWidgets('leaving the list stops the search', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      expect(rig.ble.scanning, isTrue);
      await tester.pageBack();
      await closed(tester);
      expect(rig.ble.scanning, isFalse);
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.text('Connect your radio'), findsOneWidget);
    });
  });

  group('connecting', () {
    testWidgets('a tap connects, the radio is remembered, and the list of chats shows', (tester) async {
      final rig = await openRig(tester);
      await pairBox(tester, rig);
      await closed(tester);
      expect(rig.ble.scanning, isFalse);
      expect(await rig.store.loadKeptRadio(), kept);
      expect(rig.link.hasRadio, isTrue);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected');
      expect(find.byKey(const Key('new-chat')), findsOneWidget);
      expect(find.text('Connect your radio'), findsNothing);
    });

    testWidgets('while it connects, the screen says to which radio and where the PIN is', (tester) async {
      final rig = await openRig(tester);
      rig.box
        ..isBonded = true
        ..connectGate = Completer<void>();
      await pairBox(tester, rig);
      expect(find.text('Connecting to $boxName…'), findsOneWidget);
      final pin = tester.widget<Text>(find.descendant(of: find.byKey(const Key('pin-where')), matching: find.byType(Text)));
      expect(
        pin.textSpan!.toPlainText(),
        'When the phone asks for a PIN, on its screen or among its notifications, type the number on the radio\'s screen. If your radio has no screen, type 123456.',
      );
      final spans = (pin.textSpan! as TextSpan).children!.cast<TextSpan>();
      expect([for (final span in spans) if (span.style?.fontWeight == FontWeight.w700) span.text], ['123456']);
      // The phone's own PIN question opens over the middle of the screen: the sentence is above it.
      expect(tester.getBottomLeft(find.byKey(const Key('pin-where'))).dy, lessThan(844 / 3));
      expect(
        tester.getTopLeft(find.byKey(const Key('pin-where'))).dy,
        closeTo(tester.getBottomLeft(find.text('Connecting to $boxName…')).dy + Space.m, 1),
        reason: 'right under the title',
      );
      // The ring is not alone: a word stands under it, both in the middle of the space below the text.
      final ring = find.byType(CircularProgressIndicator);
      final word = find.text('Connecting');
      expect(tester.getSize(ring), const Size(48, 48), reason: 'large enough to be seen at arm\'s length');
      expect(tester.getCenter(ring).dx, closeTo(195, 1));
      expect(tester.getCenter(word).dx, closeTo(195, 1));
      expect(tester.getTopLeft(word).dy, greaterThan(tester.getBottomLeft(ring).dy), reason: 'the word under the ring');
      final above = tester.getBottomLeft(find.byKey(const Key('pin-where'))).dy;
      expect(tester.getTopLeft(ring).dy, greaterThan(above));
      final middle = (tester.getTopLeft(ring).dy + tester.getBottomLeft(word).dy) / 2;
      expect(middle, closeTo((above + 844) / 2, 24), reason: 'centred in the space under the text');
      rig.box.connectGate!.complete();
      await closed(tester);
      expect(find.text('Connecting to $boxName…'), findsNothing);
    });

    testWidgets('a radio that has forgotten the phone: what to tap in the Bluetooth settings, and the way there', (tester) async {
      final rig = await openRig(tester);
      rig.box
        ..isBonded = true
        ..subscribeError = const BleFailure(BleFailureKind.gatt, code: 5);
      await pairBox(tester, rig);
      expect(words(tester, 'fault-happened'), 'The radio no longer knows this phone');
      expect(
        words(tester, 'fault-todo'),
        'In the phone\'s Bluetooth settings, find the radio and choose Forget or Unpair. Then come back here and try again.',
      );
      expect(find.byKey(const Key('fault-details')), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Open Bluetooth settings'), findsOneWidget);
      await press(tester, 'Open Bluetooth settings');
      expect(rig.permissions.calls, ['openBluetoothSettings']);
      expect(rig.link.hasRadio, isFalse, reason: 'a radio that did not connect is not the app\'s radio');
      expect(await rig.store.loadKeptRadio(), isNull);
      rig.box
        ..isBonded = false
        ..subscribeError = null;
      await press(tester, 'Try again');
      expect(find.text('Looking for your radio'), findsOneWidget);
    });

    testWidgets('a wrong PIN: where the PIN is, and one button', (tester) async {
      final rig = await openRig(tester);
      rig.box.subscribeError = const BleFailure(BleFailureKind.gatt, code: 5);
      await pairBox(tester, rig);
      expect(words(tester, 'fault-happened'), 'The PIN step did not finish');
      expect(
        words(tester, 'fault-todo'),
        'The PIN may have been wrong or came too late: the phone\'s question can be waiting in the notifications, so swipe down from the top when you try again. '
        'The PIN is the number on the radio\'s screen, or 123456 if your radio has no screen.',
      );
      expect(find.text('Open Bluetooth settings'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);
    });

    const notification =
        'No question on the screen? Swipe down from the top of the phone and tap the Bluetooth notification there.';

    testWidgets('a first pairing: while the phone pairs the screen says where its question is, and a PIN typed after 28 s connects', (
      tester,
    ) async {
      final rig = await openRig(tester);
      rig.box.connectTakes = const Duration(seconds: 28);
      await pairBox(tester, rig);
      expect(words(tester, 'pin-notification'), notification);
      expect(
        tester.getTopLeft(find.byKey(const Key('pin-notification'))).dy,
        greaterThan(tester.getBottomLeft(find.byKey(const Key('pin-where'))).dy),
        reason: 'under the PIN',
      );
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.text('Connecting to $boxName…'), findsOneWidget, reason: 'past the 15 s of a radio already paired');
      expect(find.byKey(const Key('pin-notification')), findsOneWidget);
      rig.box.paired(true);
      await settle(tester);
      expect(find.byKey(const Key('pin-notification')), findsNothing, reason: 'the PIN is typed');
      await tester.pump(const Duration(seconds: 8));
      await closed(tester);
      expect(find.text('Connecting to $boxName…'), findsNothing);
      expect(find.byKey(const Key('fault-happened')), findsNothing);
      expect((await tester.runAsync(rig.store.loadKeptRadio))?.id, boxId);
    });

    testWidgets('a radio already paired gives up after 15 s as before, and says nothing of a notification', (tester) async {
      final rig = await openRig(tester);
      rig.box
        ..isBonded = true
        ..connectTakes = const Duration(seconds: 28);
      await pairBox(tester, rig);
      expect(find.byKey(const Key('pin-notification')), findsNothing);
      await tester.pump(const Duration(seconds: 14));
      await settle(tester);
      expect(find.text('Connecting to $boxName…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(words(tester, 'fault-happened'), 'The radio did not answer');
    });

    testWidgets('a pairing that fails: the PIN step did not finish, and Try again', (tester) async {
      final rig = await openRig(tester);
      rig.box.connectGate = Completer<void>();
      await pairBox(tester, rig);
      expect(words(tester, 'pin-notification'), notification);
      rig.box.paired(false);
      await settle(tester);
      expect(words(tester, 'fault-happened'), 'The PIN step did not finish');
      expect(find.byKey(const Key('pin-notification')), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
      rig.box.connectGate!.complete();
      await settle(tester);
    });

    testWidgets('a pairing not made in 60 s: the PIN step did not finish, not "did not answer"', (tester) async {
      final rig = await openRig(tester);
      rig.box.connectGate = Completer<void>();
      await pairBox(tester, rig);
      await tester.pump(const Duration(seconds: 59));
      await settle(tester);
      expect(find.byKey(const Key('pin-notification')), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(words(tester, 'fault-happened'), 'The PIN step did not finish');
      expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
      rig.box.connectGate!.complete();
      await settle(tester);
    });

    testWidgets('a radio that is not found', (tester) async {
      final rig = await openRig(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await pairBox(tester, rig);
      expect(words(tester, 'fault-happened'), 'The radio did not answer');
      expect(
        words(tester, 'fault-todo'),
        'It may be switched off or too far away. Switch it on, hold it near your phone, and try again.',
      );
    });

    testWidgets('Bluetooth switched off: found at the search, with the settings offered', (tester) async {
      final rig = await openRig(tester);
      rig.ble.adapterNow = BleAdapter.off;
      await startPairing(tester, rig);
      expect(words(tester, 'fault-happened'), 'Bluetooth is off');
      expect(words(tester, 'fault-todo'), 'Stafett talks to your radio over Bluetooth. Switch Bluetooth on, then try again.');
      await press(tester, 'Open Bluetooth settings');
      expect(rig.permissions.calls, ['openBluetoothSettings']);
      rig.ble.adapterNow = BleAdapter.on;
      await press(tester, 'Try again');
      expect(find.text('Looking for your radio'), findsOneWidget);
    });

    testWidgets('a connection that drops while connecting', (tester) async {
      final rig = await openRig(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.link, code: 19);
      await pairBox(tester, rig);
      expect(words(tester, 'fault-happened'), 'The connection was lost');
      expect(words(tester, 'fault-todo'), 'Hold the radio near your phone and try again.');
      expect(find.byKey(const Key('fault-details')), findsNothing);
    });

    testWidgets('a fault with no plain words: what to do, and the link\'s own words only in a small details line', (tester) async {
      final rig = await openRig(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.notMeshCore);
      await pairBox(tester, rig);
      expect(words(tester, 'fault-happened'), 'The radio could not be connected');
      expect(words(tester, 'fault-todo'), 'Switch the radio off and on, then try again.');
      expect(words(tester, 'fault-details'), 'Details: $notMeshCoreWords');
      // A status the phone gives no name for: its number is in the details line, and nowhere else.
      rig.box.connectError = const BleFailure(BleFailureKind.link, code: 77);
      await press(tester, 'Try again');
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      expect(words(tester, 'fault-happened'), 'The radio could not be connected');
      expect(words(tester, 'fault-todo'), 'Switch the radio off and on, then try again.');
      expect(words(tester, 'fault-details'), 'Details: Bluetooth failed (code 77).');
      final details = tester.widget<Text>(find.descendant(of: find.byKey(const Key('fault-details')), matching: find.byType(Text)));
      expect(details.style!.fontSize, 15);
      expect(find.textContaining('77'), findsOneWidget);
    });

    testWidgets('a radio that connects and does not answer', (tester) async {
      final rig = await openRig(tester);
      rig.radio.rest.silent = true;
      await pairBox(tester, rig);
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 6)));
      await settle(tester);
      expect(words(tester, 'fault-happened'), 'The radio connected but did not answer');
      // Do not disturb puts the phone's PIN question among the notifications without showing it.
      expect(
        words(tester, 'fault-todo'),
        'Swipe down from the top of the phone and answer the Bluetooth notification if one is waiting there. If not, switch the radio off and on, then try again.',
      );
      expect(rig.link.hasRadio, isFalse);
      expect(await rig.store.loadKeptRadio(), isNull);
    });

    testWidgets('a radio on the cable that does not answer has no PIN question to look for', (tester) async {
      final rig = await openRig(tester);
      rig.usbPorts = [usbPort];
      rig.radio.rest.silent = true;
      await startPairing(tester, rig);
      await press(tester, 'Radio on the USB cable');
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 6)));
      await settle(tester);
      expect(words(tester, 'fault-happened'), 'The radio connected but did not answer');
      expect(words(tester, 'fault-todo'), 'Switch the radio off and on, then try again.');
    });

    testWidgets('a cable that cannot be opened', (tester) async {
      final rig = await openRig(tester);
      rig
        ..usbPorts = [usbPort]
        ..usbBroken = true;
      await startPairing(tester, rig);
      await press(tester, 'Radio on the USB cable');
      expect(words(tester, 'fault-happened'), 'The radio on the cable did not answer');
      expect(
        words(tester, 'fault-todo'),
        'Unplug the cable and plug it in again. If the phone asks whether Stafett may use the radio, allow it.',
      );
      expect(sentence('PIN'), findsNothing);
    });

    testWidgets('pairing another radio that fails leaves the remembered one in place', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'));
      rig.usbBroken = true;
      rig.usbLinks.single.refuseOpen = LinkFault.other;
      await showShell(tester, rig);
      expect(statusLine(tester), 'Radio out of reach');
      await searchFromStatus(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      expect(words(tester, 'fault-happened'), 'The radio did not answer');
      expect(rig.link.hasRadio, isTrue);
      expect(rig.link.chosen, same(rig.usbLinks.last));
      expect((await rig.store.loadKeptRadio())!.kind, RadioKind.usb);
    });
  });

  group('the words of the first run', () {
    test('the PIN line and both faults say that the question can wait in the notifications', () {
      for (final said in [strings.pinWhere, strings.faultPin, strings.faultSilent]) {
        expect(said.toLowerCase(), matches('notification'), reason: said);
      }
      for (final said in [strings.pinNotification, strings.faultPin, strings.faultSilent]) {
        expect(said.toLowerCase(), contains('swipe down from the top'), reason: said);
      }
    });

    test('no sentence has a radio word, a Bluetooth word or a code in it', () {
      final said = [
        strings.welcome, strings.welcomeReady, strings.pairRadio,
        strings.findRadio, strings.bluetoothWhy, strings.locationWhy,
        strings.bluetoothRefusedTitle, strings.bluetoothRefused,
        strings.refusedForGood(location: true), strings.refusedForGood(location: false),
        strings.locationOffTitle, strings.locationOff,
        strings.lookingForRadio, strings.whichRadio, strings.holdClose, strings.noRadioTitle, strings.noRadioFound,
        strings.pinWhere, strings.pinNotification, strings.usbRadio, strings.usbDetail('Heltec V3'), strings.usbHint,
        strings.signalStrong, strings.signalGood, strings.signalWeak,
        strings.faultAwayTitle, strings.faultAway, strings.faultPinTitle, strings.faultPin,
        strings.faultForgottenTitle, strings.faultBluetoothOffTitle, strings.faultBluetoothOff,
        strings.faultDroppedTitle, strings.faultDropped, strings.faultOtherTitle, strings.faultSilentTitle,
        strings.faultRestart, strings.faultSilent, strings.faultUsbTitle, strings.faultUsb,
        strings.notificationsTitle, strings.notificationsWhy, strings.notificationsOffTitle, strings.notificationsOff,
        strings.nameTitle, strings.nameWhy, strings.busyConnecting, strings.yourName, strings.skipForNow,
        strings.areaTitle, strings.areaWhy('SE'), strings.areaSafe, strings.areaSwitch('SE'), strings.areaKeep,
        strings.pickClosest, strings.peopleHow,
        strings.emptyPeople, strings.emptyGroups, strings.emptyGroupsWith('Public'), strings.openGroup('Public'),
      ];
      for (final words in said) {
        final lower = '${words.toLowerCase()} ';
        for (final word in radioWords) {
          expect(lower, isNot(contains(word)), reason: '"$words" says "$word"');
        }
        expect(words, isNot(contains('!')));
        expect(words, isNot(contains('—')));
        expect(RegExp(r'[.?] ').allMatches(words).length, lessThanOrEqualTo(1), reason: 'at most two sentences: "$words"');
      }
      // "Unpair" is the word on the button the person has to find in the phone's own settings.
      expect(strings.faultForgotten, isNot(contains('bond')));
      expect(strings.faultForgotten.toLowerCase(), isNot(contains('pairing')));
    });
  });

  group('notifications', () {
    testWidgets('one screen first; allowed, and setup goes on; never asked twice', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.notifications = false;
      await pairBox(tester, rig);
      expect(find.text('Know when a message comes'), findsOneWidget);
      expect(
        find.text(
          'Your phone will now ask if Stafett may show notifications. '
          'There is one when a message comes, and a quiet one that shows Stafett is connected to your radio.',
        ),
        findsOneWidget,
      );
      expect(rig.permissions.calls, isEmpty);
      await press(tester, 'Continue');
      expect(rig.permissions.calls, ['askNotifications']);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(await rig.store.notificationsAsked(), isTrue);
    });

    testWidgets('refused: what that means, and setup goes on without them', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..notifications = false
        ..notificationAnswer = Permit.refused;
      await pairBox(tester, rig);
      await press(tester, 'Continue');
      expect(find.text('Notifications are off'), findsOneWidget);
      expect(
        find.text('You will see new messages only when you open Stafett. You can allow notifications later in the phone\'s settings.'),
        findsOneWidget,
      );
      await press(tester, 'Ask again');
      expect(rig.permissions.calls, ['askNotifications', 'askNotifications']);
      await press(tester, 'Continue');
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected');
    });

    testWidgets('refused for good: the settings are offered', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..notifications = false
        ..notificationAnswer = Permit.refusedForGood;
      await pairBox(tester, rig);
      await press(tester, 'Continue');
      expect(find.text('Ask again'), findsNothing);
      await press(tester, 'Open settings');
      expect(rig.permissions.calls.last, 'openAppSettings');
      await press(tester, 'Continue');
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
    });

    testWidgets('"Not now" asks nothing, and the screen does not come back', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.notifications = false;
      await pairBox(tester, rig);
      await press(tester, 'Not now');
      expect(rig.permissions.calls, isEmpty);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      // The link is lost, and the same radio is paired again.
      rig.box.drop(19);
      await settle(tester);
      await searchFromStatus(tester);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await closed(tester);
      expect(find.text(strings.notificationsWhy), findsNothing);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected');
    });
  });

  group('the name', () {
    Future<Rig> factoryRig(WidgetTester tester) async {
      final rig = await openRig(tester);
      rig.radio.name = rig.radio.factoryName;
      return rig;
    }

    testWidgets('a radio with the firmware\'s name: the person is asked what to be called, and the radio gets it', (tester) async {
      final rig = await factoryRig(tester);
      await pairBox(tester, rig);
      expect(find.text('What should people call you?'), findsOneWidget);
      expect(tester.widget<Text>(find.descendant(of: find.byKey(const Key('name-why')), matching: find.byType(Text))).data, 'Others see this name next to your messages.');
      expect(find.textContaining(rig.radio.factoryName), findsNothing, reason: 'the radio\'s own row of letters and digits is not shown to the person');
      expect(find.text('Your name'), findsOneWidget, reason: 'the field says what goes in it');
      expect(find.byKey(const Key('name-room')), findsNothing, reason: 'the limit is not said before it is near');
      expect(enabled(tester, 'Continue'), isFalse, reason: 'no name yet');
      await tester.enterText(find.byKey(const Key('name')), ' Ida Lund ');
      await tester.pump();
      await press(tester, 'Continue');
      expect(rig.sent.where((f) => f[0] == cmdSetName).single, [cmdSetName, ...utf8.encode('Ida Lund')]);
      expect(rig.app.status.radioName, 'Ida Lund');
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
    });

    testWidgets('a radio that has a name is not asked', (tester) async {
      final rig = await openRig(tester);
      await pairBox(tester, rig);
      expect(find.text('What should people call you?'), findsNothing);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(rig.count(cmdSetName), 0);
    });

    testWidgets('31 bytes fit, 32 do not, and the room is said from 8 left, under the field', (tester) async {
      final rig = await factoryRig(tester);
      await pairBox(tester, rig);
      final field = find.byKey(const Key('name'));
      await tester.enterText(field, 'a' * 22);
      await tester.pump();
      expect(find.byKey(const Key('name-room')), findsNothing);
      await tester.enterText(field, 'a' * 23);
      await tester.pump();
      expect(words(tester, 'name-room'), 'Room for about 8 more letters.');
      expect(tester.getTopLeft(find.byKey(const Key('name-room'))).dy, greaterThan(tester.getBottomLeft(field).dy - 1));
      await tester.enterText(field, 'a' * 31);
      await tester.pump();
      expect(words(tester, 'name-room'), 'No room for more.');
      expect(enabled(tester, 'Continue'), isTrue);
      await tester.enterText(field, 'a' * 32);
      await tester.pump();
      expect(words(tester, 'name-room'), 'Too long by 1 letter.');
      expect(enabled(tester, 'Continue'), isFalse);
      await tester.enterText(field, 'å' * 16);
      await tester.pump();
      expect(words(tester, 'name-room'), 'Too long by 1 letter.', reason: '16 letters are 32 bytes');
      expect(enabled(tester, 'Continue'), isFalse);
      await tester.enterText(field, '${'å' * 15}a');
      await tester.pump();
      expect(enabled(tester, 'Continue'), isTrue);
      await tester.enterText(field, '   ');
      await tester.pump();
      expect(enabled(tester, 'Continue'), isFalse);
    });

    testWidgets('a radio that refuses the name: said in words, and the name can be sent again', (tester) async {
      final rig = await factoryRig(tester);
      rig.radio.refuseName = true;
      await pairBox(tester, rig);
      await tester.enterText(find.byKey(const Key('name')), 'Ida L.');
      await tester.pump();
      await press(tester, 'Continue');
      expect(words(tester, 'problem'), strings.radioNoAnswer);
      expect(find.text('What should people call you?'), findsOneWidget);
      rig.radio.refuseName = false;
      await press(tester, 'Continue');
      await closed(tester);
      expect(find.text('What should people call you?'), findsNothing);
      expect(rig.radio.name, 'Ida L.');
    });

    testWidgets('"Skip for now" sends nothing, and the question is asked once per radio', (tester) async {
      final rig = await factoryRig(tester);
      await pairBox(tester, rig);
      expect(find.widgetWithText(TextButton, 'Skip for now'), findsOneWidget, reason: 'the quiet one of the two');
      await press(tester, 'Skip for now');
      expect(rig.count(cmdSetName), 0);
      expect(await rig.store.nameAsked(rig.radio.key), isTrue);
      await closed(tester);
      rig.box.drop(19);
      await settle(tester);
      await searchFromStatus(tester);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await closed(tester);
      expect(find.text('What should people call you?'), findsNothing);
      expect(find.byType(FirstRunScreen), findsNothing);
    });
  });

  group('a radio set for another area', () {
    Future<Rig> americanRig(WidgetTester tester, {String? country = 'SE'}) async {
      final rig = await openRig(tester, country: country);
      rig.radio
        ..frequencyKhz = 910525
        ..spreadingFactor = 7
        ..codingRate = 5;
      return rig;
    }

    testWidgets('what it means for the person, one main button that sets it right, and no numbers', (tester) async {
      final rig = await americanRig(tester);
      await pairBox(tester, rig);
      expect(find.text('Your radio is set for another area'), findsOneWidget);
      expect(
        find.text('People in Sweden will not hear you, and you will not hear them. Stafett can set the radio for Sweden now.'),
        findsOneWidget,
      );
      // What the button does and leaves alone. No promise of a way back: the app has none.
      expect(words(tester, 'area-safe'), 'Only how the radio listens and sends is changed. Your name and your chats stay as they are.');
      expect(words(tester, 'area-safe').toLowerCase(), isNot(matches(RegExp('undo|undone|back|restore|revert'))));
      expect(find.textContaining('MHz'), findsNothing);
      expect(find.textContaining('SF'), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Keep as it is'), findsOneWidget);
      await press(tester, 'Set it for Sweden');
      expect(rig.sent.where((f) => f[0] == cmdSetRadio).single, [cmdSetRadio, ...u32(869618), ...u32(62500), 8, 8]);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
    });

    testWidgets('the numbers are behind "Details", which opens and closes', (tester) async {
      final rig = await americanRig(tester);
      await pairBox(tester, rig);
      final details = find.byKey(const Key('details'));
      expect(tester.getSize(details).height, greaterThanOrEqualTo(56));
      await tester.tap(details);
      await tester.pump();
      expect(words(tester, 'area-now'), 'Now: 910.525 MHz, 62.5 kHz, SF7, CR5');
      expect(words(tester, 'area-then'), 'For Sweden: 869.618 MHz, 62.5 kHz, SF8, CR8');
      await tester.tap(details);
      await tester.pump();
      expect(find.textContaining('MHz'), findsNothing);
    });

    testWidgets('"Keep as it is" sends nothing', (tester) async {
      final rig = await americanRig(tester);
      await pairBox(tester, rig);
      await press(tester, 'Keep as it is');
      expect(rig.count(cmdSetRadio), 0);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
    });

    testWidgets('a radio that refuses the change: said in words', (tester) async {
      final rig = await americanRig(tester);
      rig.radio.refuseSettings = true;
      await pairBox(tester, rig);
      await press(tester, 'Set it for Sweden');
      expect(words(tester, 'problem'), strings.radioNoAnswer);
      expect(find.text('Your radio is set for another area'), findsOneWidget);
    });

    testWidgets('an unknown country, or one with no usual settings: nothing is said', (tester) async {
      for (final country in [null, 'US']) {
        final rig = await americanRig(tester, country: country);
        await pairBox(tester, rig);
        expect(find.text('Your radio is set for another area'), findsNothing, reason: '$country');
        await closed(tester);
        expect(find.byType(FirstRunScreen), findsNothing, reason: '$country');
        expect(rig.count(cmdSetRadio), 0);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('settings as the country\'s: nothing is said', (tester) async {
      final rig = await openRig(tester);
      await pairBox(tester, rig);
      expect(find.text('Your radio is set for another area'), findsNothing);
    });
  });

  group('the end of setup', () {
    testWidgets('nothing is explained first: a radio that needs nothing goes from the tap to the list of chats', (tester) async {
      final rig = await openRig(tester);
      await pairBox(tester, rig);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(await rig.store.stepsShown(), isFalse, reason: 'there are no steps to have shown');
      expect(find.text('No group chats yet.\nTap the plus to join a group.'), findsOneWidget);
    });

    testWidgets('a radio with a group already: the group is a row of the list, and nothing is joined (NEWCOMER-APP-47)', (tester) async {
      final rig = await openRig(tester);
      rig.radio.rest.slots = {0: channelFrame(0, 'Public', secret: publicSecret)};
      await pairBox(tester, rig);
      await closed(tester);
      // The radio's groups are read after its people.
      await settle(tester);
      expect(find.text('Public'), findsOneWidget);
      expect(find.byKey(const Key('open-group')), findsNothing);
      expect(find.byKey(const Key('new-chat')), findsOneWidget);
      expect([for (final c in (await tester.runAsync(() => rig.store.conversations()))!) c.title], ['Public']);
      await tester.tap(find.text('Public'));
      await closed(tester);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(rig.count(cmdSetChannel), 0, reason: 'the radio had the group; nothing was joined');
    });

    testWidgets('left while the phone starts the search, no search is left running', (tester) async {
      final rig = await openRig(tester);
      final gate = rig.ble.scanGate = Completer<void>();
      await startPairing(tester, rig);
      expect(rig.ble.calls, contains('startScan'));
      await tester.pageBack();
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      gate.complete();
      await settle(tester);
      expect(rig.ble.scanning, isFalse);
    });

    testWidgets('setup can be left by the back arrow, with the radio still paired', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.notifications = false;
      await pairBox(tester, rig);
      expect(find.text('Know when a message comes'), findsOneWidget);
      await tester.pageBack();
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected');
      expect(find.byKey(const Key('new-chat')), findsOneWidget);
    });
  });

  group('a setup that is left while it connects', () {
    Future<Rig> connecting(WidgetTester tester) async {
      final rig = await openRig(tester);
      rig.box.connectGate = Completer<void>();
      await startPairing(tester, rig);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      return rig;
    }

    testWidgets('and answers while the screen slides away: the list of chats is there', (tester) async {
      final rig = await connecting(tester);
      await tester.pageBack();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byType(FirstRunScreen), findsOneWidget);
      rig.box.connectGate!.complete();
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(pumpEventQueue);
        await tester.pump(const Duration(milliseconds: 5));
      }
      await closed(tester);
      await closed(tester);
      expect((find.byType(FirstRunScreen).evaluate().length, find.byKey(const Key('new-chat')).evaluate().length), (0, 1));
      expect((await rig.store.loadKeptRadio())?.name, boxName);
    });

    testWidgets('and has something over it when it ends: it closes itself, not that', (tester) async {
      final rig = await connecting(tester);
      tester.state<NavigatorState>(find.byType(Navigator).first).push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('over it'))),
      ).ignore();
      await closed(tester);
      rig.box.connectGate!.complete();
      await settle(tester);
      await closed(tester);
      expect((find.text('over it').evaluate().length, find.byType(FirstRunScreen, skipOffstage: false).evaluate().length), (1, 0));
    });

    testWidgets('while the old link still closes: its radio is asked to connect once, and kept', (tester) async {
      final rig = await openRig(tester);
      final slow = SlowToClose();
      await startPairing(tester, rig);
      await tester.runAsync(() => rig.link.choose(slow));
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await tester.pageBack();
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      slow.gone.complete();
      await settle(tester);
      await settle(tester);
      expect(rig.box.connectCalls, 1);
      expect(((await rig.store.loadKeptRadio())?.name, statusLine(tester)), (boxName, 'Connected'));
    });

    testWidgets('while the one that was forgotten still closes, with a radio on a cable: it is opened again when the cable has been out', (tester) async {
      final rig = await openRig(tester);
      rig.usbPorts = [usbPort];
      final slow = SlowToClose();
      late Future<void> letting;
      await tester.runAsync(() async {
        await rig.link.choose(slow);
        letting = rig.own.letGo(rig.own.all.single);
        await pumpEventQueue();
      });
      await startPairing(tester, rig);
      await press(tester, 'Radio on the USB cable');
      expect(rig.own.hasRadio, isFalse);
      await tester.pageBack();
      await closed(tester);
      await tester.runAsync(() async {
        slow.gone.complete();
        await letting;
      });
      await settle(tester);
      await settle(tester);
      expect(statusLine(tester), 'Connected');
      rig.usbLinks.single.drop(LinkFault.radioGone);
      await settle(tester);
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() async {
          rig.timers.elapse(const Duration(seconds: 5));
          await pumpEventQueue();
        });
        await settle(tester);
      }
      expect(statusLine(tester), 'Connected');
    });

    testWidgets('and fails: the radio from before is connected again', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.bluetooth, otherId, name: otherName));
      final old = rig.ble.devices[otherId] = AnsweringDevice(rig.ble.calls, rig.radio);
      await showShell(tester, rig);
      await settle(tester);
      expect(statusLine(tester), 'Connected');
      old.drop();
      await settle(tester);
      rig.box.connectGate = Completer<void>();
      await searchFromStatus(tester);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await tester.pageBack();
      await closed(tester);
      rig.box.connectGate!.completeError(const BleFailure(BleFailureKind.pairing));
      await settle(tester);
      await settle(tester);
      expect((statusLine(tester), old.connected), ('Connected', true));
    });

    testWidgets('and is still open when it fails: the radio from before is left alone until it is closed', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.bluetooth, otherId, name: otherName));
      final old = rig.ble.devices[otherId] = AnsweringDevice(rig.ble.calls, rig.radio);
      await showShell(tester, rig);
      await settle(tester);
      old
        ..connectError = const BleFailure(BleFailureKind.pairing)
        ..drop();
      await settle(tester);
      await searchFromStatus(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.pairing);
      seeTwo(rig);
      await settle(tester);
      final before = old.connectCalls;
      await press(tester, boxName);
      await settle(tester);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(old.connectCalls, before);
    });

    testWidgets('and forgotten: the radio from before does not come back in its place', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.bluetooth, otherId, name: otherName));
      rig.ble.devices[otherId] = AnsweringDevice(rig.ble.calls, rig.radio)..connectError = const BleFailure(BleFailureKind.pairing);
      await showShell(tester, rig);
      await settle(tester);
      rig.box.connectGate = Completer<void>();
      await searchFromStatus(tester);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await tester.pageBack();
      await closed(tester);
      // While a radio connects, the way to another setup is to forget it.
      await tester.tap(find.byKey(const Key('status-line')));
      await closed(tester);
      for (final step in ['Radio', 'Use another radio', 'Forget this radio']) {
        await tester.ensureVisible(find.text(step));
        await tester.tap(find.text(step));
        await closed(tester);
      }
      expect((rig.link.hasRadio, (await rig.store.loadKeptRadio())), (false, null));
      // And the next setup is not ended by the one that was left.
      rig.box.connectGate = null;
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await settle(tester);
      expect(find.byKey(const Key('fault-happened')), findsNothing);
      expect((await rig.store.loadKeptRadio())?.name, boxName);
    });
  });

  group('the quiet bar at the top', () {
    testWidgets('fills as setup goes on, has no numbers, and a fault stands where the search does', (tester) async {
      final rig = await openRig(tester);
      rig.radio.name = rig.radio.factoryName;
      rig.permissions
        ..bluetooth = false
        ..notifications = false;
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await startPairing(tester, rig);
      final steps = [progress(tester)];
      await press(tester, 'Continue');
      steps.add(progress(tester));
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      expect(find.byKey(const Key('fault-happened')), findsOneWidget);
      expect(progress(tester), steps.last);
      rig.box.connectError = null;
      await press(tester, 'Try again');
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      expect(find.text('Know when a message comes'), findsOneWidget);
      steps.add(progress(tester));
      await press(tester, 'Not now');
      expect(find.text('What should people call you?'), findsOneWidget);
      steps.add(progress(tester));
      expect(steps, [...steps]..sort());
      expect(steps.toSet().length, steps.length, reason: 'every part is further along than the one before');
      expect(steps.first, greaterThan(0));
      expect(steps.last, lessThan(1));
      expect(find.textContaining(RegExp(r'\d of \d|Step')), findsNothing);
      expect(tester.getSize(find.byKey(const Key('progress'))).height, 4);
      expect(tester.getCenter(find.byKey(const Key('progress'))).dx, 195, reason: 'in the middle of the top bar');
    });
  });

  group('at a large text size', () {
    testWidgets('a heading grows to 1.6 times and no further, so that "Connecting" fits on a line', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig, textScale: 2);
      final heading = tester.widget<Text>(find.byWidgetPredicate((w) => w is Text && w.style?.fontSize == StafettType.display.fontSize).first);
      expect(heading.textScaler!.scale(10), 16);
    });

    testWidgets('the welcome, a page with two buttons and the list of radios keep every word on the screen', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refusedForGood;
      await showShell(tester, rig, textScale: 1.6);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await startPairing(tester, rig, textScale: 1.6);
      await press(tester, 'Continue');
      expect(find.text('Open settings'), findsOneWidget);
      expect(tester.takeException(), isNull);
      rig.permissions.bluetooth = true;
      await comeBack(tester);
      seeTwo(rig);
      await settle(tester);
      expect(find.text('Which radio is yours?'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('the setup advert', () {
    testWidgets('is off unless it is switched on: setup ends and nothing is sent', (tester) async {
      final rig = await openRig(tester);
      expect(rig.firstRun.advert.enabled, isFalse);
      expect(FirstRun(radios: rig.radios, permissions: rig.permissions, countryCode: null).advert.enabled, isFalse);
      await pairBox(tester, rig);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(rig.count(cmdSelfAdvert), 0);
      expect(await rig.store.advertSent(rig.radio.key), isFalse);
    });

    testWidgets('switched on, on a fake radio: one flood advert at the end of setup, with the country\'s scope', (tester) async {
      final rig = await openRig(tester, advert: true);
      rig.permissions.notifications = false;
      await pairBox(tester, rig);
      expect(rig.count(cmdSelfAdvert), 0, reason: 'not before setup is over');
      await press(tester, 'Not now');
      await closed(tester);
      final onAir = rig.sent.where((f) => f[0] == cmdSelfAdvert || f[0] == cmdSetScope).toList();
      expect(onAir.sublist(onAir.length - 2), [
        setScope('se'),
        [cmdSelfAdvert, 1],
      ]);
      expect(rig.count(cmdSelfAdvert), 1);
      // The same radio, paired once more: no second advert.
      rig.box.drop(19);
      await settle(tester);
      await searchFromStatus(tester);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(rig.count(cmdSelfAdvert), 1);
    });
  });

  group('the app around the first run', () {
    testWidgets('with chats and no radio, the status line opens the first run', (tester) async {
      final rig = await openRig(tester);
      await tester.runAsync(() => rig.store.keepConversation(ConversationId.channel(publicSlot), title: 'Public'));
      await showShell(tester, rig);
      expect(statusLine(tester), 'No radio connected');
      await tester.tap(find.byKey(const Key('status-line')));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(FirstRunScreen), findsOneWidget);
    });

    testWidgets('a later start with the remembered radio connects by itself, without the list', (tester) async {
      final rig = await openRig(tester, kept: kept);
      expect(rig.link.state, LinkState.off);
      await showShell(tester, rig);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected');
      expect(rig.ble.calls, isNot(contains('startScan')));
      expect(find.byKey(const Key('new-chat')), findsOneWidget);
    });

    testWidgets('a remembered radio that is away is tried again, and the status line follows', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await showShell(tester, rig);
      expect(statusLine(tester), 'Radio out of reach');
      rig.box.connectError = null;
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 1)));
      await settle(tester);
      expect(statusLine(tester), 'Connected');
    });

    testWidgets('a fault the person must act on: the status line says so, and the first run is two taps away', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.ble.adapterNow = BleAdapter.off;
      await showShell(tester, rig);
      expect(statusLine(tester), 'Bluetooth is off · Tap to fix');
      await searchFromStatus(tester);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(words(tester, 'fault-happened'), 'Bluetooth is off');
      // Left without a new radio: the remembered one is tried again.
      rig.ble.adapterNow = BleAdapter.on;
      await tester.pageBack();
      await closed(tester);
      expect(statusLine(tester), 'Connected');
    });

    group('a private group\'s link, from the phone', () {
      // An invented key: no real group's.
      const groupLink = 'meshcore://channel/add?name=Family&secret=000102030405060708090a0b0c0d0e0f';
      final keyBytes = List<int>.generate(16, (i) => i);

      testWidgets('asks before anything is joined; "Join" sets the group on the radio with the link\'s key and opens it', (tester) async {
        final rig = await openRig(tester, kept: kept);
        final links = GroupLinks();
        await showShell(tester, rig, links: links);
        links.offer(groupLink);
        await settle(tester);
        expect(find.text('Join the private group Family?'), findsOneWidget);
        expect(rig.count(cmdSetChannel), 0, reason: 'a link alone joins nothing');
        await tester.tap(find.widgetWithText(FilledButton, 'Join'));
        // The radio's groups are read, the group is set and read back: several turns with the radio.
        for (var i = 0; i < 4; i++) {
          await settle(tester);
        }
        await tester.pumpAndSettle();
        final set = rig.sent.singleWhere((f) => f[0] == cmdSetChannel);
        expect(set.sublist(34, 50), keyBytes);
        expect(find.byKey(const Key('join-group')), findsNothing);
        expect(find.descendant(of: find.byType(AppBar), matching: find.text('Family')), findsOneWidget);
      });

      testWidgets('closed before the radio answered, the group it then has is kept', (tester) async {
        final rig = await openRig(tester, kept: kept);
        // Else the app keeps every group of the radio by itself.
        await rig.app.setAutoAddChannels(false);
        final links = GroupLinks();
        await showShell(tester, rig, links: links);
        links.offer(groupLink);
        await settle(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Join'));
        Navigator.of(tester.element(find.byKey(const Key('join-group')))).pop();
        for (var i = 0; i < 4; i++) {
          await settle(tester);
        }
        await tester.pumpAndSettle();
        expect(rig.count(cmdSetChannel), 1);
        expect((await rig.app.store.conversations()).map((c) => c.title), contains('Family'));
      });

      testWidgets('"Not now" joins nothing', (tester) async {
        final rig = await openRig(tester, kept: kept);
        final links = GroupLinks();
        await showShell(tester, rig, links: links);
        links.offer(groupLink);
        await settle(tester);
        await tester.tap(find.widgetWithText(TextButton, 'Not now'));
        await settle(tester);
        expect(find.byKey(const Key('join-group')), findsNothing);
        expect(rig.count(cmdSetChannel), 0);
      });

      testWidgets('a link the app was started with is asked about as soon as there is a screen', (tester) async {
        final rig = await openRig(tester, kept: kept);
        final links = GroupLinks()..offer(groupLink);
        await showShell(tester, rig, links: links);
        await settle(tester);
        expect(find.text('Join the private group Family?'), findsOneWidget);
      });

      testWidgets('with no radio connected, "Join" says so and the question stays', (tester) async {
        final rig = await openRig(tester);
        final links = GroupLinks();
        await showShell(tester, rig, links: links);
        links.offer(groupLink);
        await settle(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Join'));
        await settle(tester);
        expect(tester.widget<Text>(find.byKey(const Key('join-group-fault'))).data, 'Your radio is not connected. Connect it, then press Join again.');
        expect(find.byKey(const Key('join-group')), findsOneWidget);
        expect(rig.count(cmdSetChannel), 0);
      });
    });

    testWidgets('"Tell people nearby I am here" is behind the setup announcement\'s switch: off, nothing offers it; on, a tap sends one with no hop', (tester) async {
      for (final on in [false, true]) {
        final rig = await openRig(tester, kept: kept, advert: on);
        await showShell(tester, rig);
        await tester.tap(find.byKey(const Key('tab-1')));
        await settle(tester);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        // People has no plus (NEWCOMER-APP-49): its picking screen is opened as the plus opened it.
        final list = tester.widget<ConversationsScreen>(find.byType(ConversationsScreen));
        Navigator.of(tester.element(find.byType(ConversationsScreen))).push(
          MaterialPageRoute<void>(builder: (_) => NewChatScreen(app: list.app, hello: list.hello, groups: false)),
        );
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const Key('people-how')), findsOneWidget);
        expect(find.byKey(const Key('tell-nearby')), on ? findsOneWidget : findsNothing, reason: 'switch $on');
        expect(rig.count(cmdSelfAdvert), 0, reason: 'nothing is sent before a tap');
        if (on) {
          await tester.tap(find.byKey(const Key('tell-nearby')));
          await settle(tester);
          expect(rig.sent.where((f) => f[0] == cmdSelfAdvert), [
            [cmdSelfAdvert, 0],
          ]);
          expect(find.byKey(const Key('told')), findsOneWidget);
          await tester.tap(find.byKey(const Key('tell-nearby')));
          await settle(tester);
          expect(rig.count(cmdSelfAdvert), 2, reason: 'there is no waiting time');
          expect(words(tester, 'told'), startsWith('Done.'));
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('while connected, a tap on the status line opens "Settings", not the first run', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await showShell(tester, rig);
      await tester.tap(find.byKey(const Key('status-line')));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(find.byType(MyRadioScreen), findsOneWidget);
    });
  });

  group('how the first run looks', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      Future<void> golden(WidgetTester tester, String name) =>
          expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/firstrun_${name}_${mode.name}.png'));

      testWidgets('the welcome, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        await showShell(tester, rig, mode: mode);
        await golden(tester, 'welcome');
      });

      testWidgets('what the phone will ask before the search, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.permissions.bluetooth = false;
        await startPairing(tester, rig, mode: mode);
        await golden(tester, 'permission');
      });

      testWidgets('the same on Android 11 and older, where it asks about location, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.permissions
          ..oldAndroid = true
          ..bluetooth = false;
        await startPairing(tester, rig, mode: mode);
        await golden(tester, 'location_old_android');
      });

      testWidgets('the location switch off on Android 11 and older, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.permissions
          ..oldAndroid = true
          ..locationOn = false;
        await startPairing(tester, rig, mode: mode);
        await golden(tester, 'location_off_old_android');
      });

      testWidgets('refused for good, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.permissions
          ..bluetooth = false
          ..bluetoothAnswer = Permit.refusedForGood;
        await startPairing(tester, rig, mode: mode);
        await press(tester, 'Continue');
        await golden(tester, 'refused_for_good');
      });

      testWidgets('searching with none found yet, after the wait, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        await startPairing(tester, rig, mode: mode);
        // A little past the wait, so that the turning ring is caught as a ring.
        await tester.pump(const Duration(milliseconds: 4100));
        await tester.pump(const Duration(milliseconds: 450));
        await golden(tester, 'scan_waiting');
      });

      testWidgets('no radio found when the search has ended, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        await startPairing(tester, rig, mode: mode);
        await tester.pump(const Duration(seconds: 10));
        await golden(tester, 'no_radio');
      });

      testWidgets('two radios found and one on the cable, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.usbPorts = [usbPort];
        await startPairing(tester, rig, mode: mode);
        seeTwo(rig);
        await settle(tester);
        // A moment at which the turning ring is caught as most of a ring, not as a speck.
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 800));
        await golden(tester, 'scan');
      });

      testWidgets('connecting: where the PIN is, at the top, while the phone asks for it, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.box
          ..isBonded = true
          ..connectGate = Completer<void>();
        await pairBox(tester, rig, mode: mode);
        await tester.pump(const Duration(milliseconds: 450));
        await golden(tester, 'connecting');
        rig.box.connectGate!.complete();
        await closed(tester);
      });

      testWidgets('connecting for the first time: where the phone\'s question is when it is only a notification, ${mode.name}', (
        tester,
      ) async {
        final rig = await openRig(tester);
        rig.box.connectGate = Completer<void>();
        await pairBox(tester, rig, mode: mode);
        await tester.pump(const Duration(milliseconds: 450));
        await golden(tester, 'connecting_pairing');
        rig.box.connectGate!.complete();
        await closed(tester);
      });

      testWidgets('a radio that has forgotten the phone, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.box
          ..isBonded = true
          ..subscribeError = const BleFailure(BleFailureKind.gatt, code: 5);
        await pairBox(tester, rig, mode: mode);
        await golden(tester, 'fault_stale_bond');
      });

      testWidgets('a fault with only a code, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.box.connectError = const BleFailure(BleFailureKind.link, code: 77);
        await pairBox(tester, rig, mode: mode);
        await golden(tester, 'fault_details');
      });

      testWidgets('before the notification question, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.permissions.notifications = false;
        await pairBox(tester, rig, mode: mode);
        await golden(tester, 'notifications');
      });

      testWidgets('the name, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.radio.name = rig.radio.factoryName;
        await pairBox(tester, rig, mode: mode);
        await tester.enterText(find.byKey(const Key('name')), 'Karin');
        await tester.pump();
        // The button's change from switched off to on.
        await tester.pump(const Duration(milliseconds: 300));
        await golden(tester, 'name');
      });

      testWidgets('a radio set for another area, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.radio
          ..frequencyKhz = 910525
          ..spreadingFactor = 7
          ..codingRate = 5;
        await pairBox(tester, rig, mode: mode);
        await golden(tester, 'preset');
        await tester.tap(find.byKey(const Key('details')));
        await tester.pump();
        await golden(tester, 'preset_details');
      });

      testWidgets('the list of chats right after setup, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.radio.rest.slots = {0: channelFrame(0, 'Public', secret: publicSecret)};
        await pairBox(tester, rig, mode: mode);
        await closed(tester);
        await settle(tester);
        await golden(tester, 'done');
      });
    }
  });
}
