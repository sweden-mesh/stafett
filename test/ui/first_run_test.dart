import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/phone_permissions.dart';
import 'package:stafett/src/link/ble_faults.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';
import 'package:stafett/src/ui/screens/my_radio_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/strings.dart';

import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show setScope;
import 'first_run_support.dart';
import 'support.dart';

const kept = KeptRadio(RadioKind.bluetooth, boxId, name: boxName);

String words(WidgetTester tester, String key) {
  final keyed = find.byKey(Key(key));
  final text = tester.widget(keyed) is Text ? keyed : find.descendant(of: keyed, matching: find.byType(Text));
  return tester.widget<Text>(text).data!;
}

bool enabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>())).enabled;

void main() {
  setUpAll(loadFonts);

  group('the Bluetooth permission', () {
    testWidgets('one sentence comes first, and Android is asked at the press of the button', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.bluetooth = false;
      await startPairing(tester, rig);
      expect(find.text(Strings.bluetoothWhy), findsOneWidget);
      expect(rig.permissions.calls, isEmpty);
      expect(rig.ble.calls, isNot(contains('startScan')));
      await press(tester, 'Search for radios');
      expect(rig.permissions.calls, ['askBluetooth']);
      expect(rig.ble.calls, contains('startScan'));
      expect(find.text('Radios nearby'), findsOneWidget);
    });

    testWidgets('Android 12 and newer: the sentence says nothing about location', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.bluetooth = false;
      await startPairing(tester, rig);
      expect(find.text(Strings.bluetoothWhy), findsOneWidget);
      expect(find.text(Strings.locationWhy), findsNothing);
      expect(find.textContaining('location'), findsNothing);
    });

    testWidgets('Android 11 and older: one sentence about location comes first, then Android is asked', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..oldAndroid = true
        ..bluetooth = false;
      await startPairing(tester, rig);
      expect(find.text(Strings.locationWhy), findsOneWidget);
      expect(find.text(Strings.bluetoothWhy), findsNothing);
      expect(Strings.locationWhy, contains('location permission'));
      expect(Strings.locationWhy, contains('Stafett does not read or keep your position'));
      expect(rig.permissions.calls, isEmpty);
      expect(rig.ble.calls, isNot(contains('startScan')));
      await press(tester, 'Search for radios');
      expect(rig.permissions.calls, ['askBluetooth']);
      expect(rig.ble.calls, contains('startScan'));
      expect(find.text('Radios nearby'), findsOneWidget);
    });

    testWidgets('Android 11 and older, location given before: no sentence, the search starts at once', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.oldAndroid = true;
      await startPairing(tester, rig);
      expect(find.text(Strings.locationWhy), findsNothing);
      expect(rig.permissions.calls, isEmpty);
      expect(rig.ble.calls, contains('startScan'));
    });

    testWidgets('Android 11 and older, location refused: the same words as for Bluetooth, the cable still offered', (tester) async {
      final rig = await openRig(tester);
      await rig.store.markStepsShown();
      rig.usbPorts = [usbPort];
      rig.permissions
        ..oldAndroid = true
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refused;
      await startPairing(tester, rig);
      await press(tester, 'Search for radios');
      expect(find.text('Bluetooth is not allowed'), findsOneWidget);
      expect(find.text(Strings.bluetoothRefused), findsOneWidget);
      expect(find.text(Strings.locationWhy), findsNothing);
      expect(find.text('Ask again'), findsOneWidget);
      expect(rig.ble.calls, isNot(contains('startScan')));
      await press(tester, 'Radio on the USB cable');
      await closed(tester);
      expect(rig.ble.calls, isNot(contains('startScan')));
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
    });

    testWidgets('given before: no sentence, the search starts at once', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      expect(find.text(Strings.bluetoothWhy), findsNothing);
      expect(rig.permissions.calls, isEmpty);
      expect(rig.ble.calls, contains('startScan'));
    });

    testWidgets('refused: what to do, and asking again works', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refused;
      await startPairing(tester, rig);
      await press(tester, 'Search for radios');
      expect(find.text('Bluetooth is not allowed'), findsOneWidget);
      expect(find.text(Strings.bluetoothRefused), findsOneWidget);
      expect(rig.ble.calls, isNot(contains('startScan')));
      rig.permissions.bluetoothAnswer = Permit.granted;
      await press(tester, 'Ask again');
      expect(rig.permissions.calls, ['askBluetooth', 'askBluetooth']);
      expect(find.text('Radios nearby'), findsOneWidget);
    });

    testWidgets('refused for good: the settings are offered, and a later search asks again', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refusedForGood;
      await startPairing(tester, rig);
      await press(tester, 'Search for radios');
      expect(find.text(Strings.bluetoothRefusedForGood), findsOneWidget);
      expect(find.text('Ask again'), findsNothing);
      await press(tester, 'Open settings');
      expect(rig.permissions.calls.last, 'openAppSettings');
      rig.permissions.bluetoothAnswer = Permit.granted;
      await press(tester, 'Search again');
      expect(find.text('Radios nearby'), findsOneWidget);
    });

    testWidgets('refused, with a radio on the cable: the cable needs no permission', (tester) async {
      final rig = await openRig(tester);
      await rig.store.markStepsShown();
      rig.usbPorts = [usbPort];
      rig.permissions
        ..bluetooth = false
        ..bluetoothAnswer = Permit.refused;
      await startPairing(tester, rig);
      expect(find.text('Radio on the USB cable'), findsOneWidget, reason: 'offered before anything is asked');
      await press(tester, 'Search for radios');
      await press(tester, 'Radio on the USB cable');
      await closed(tester);
      expect(rig.ble.calls, isNot(contains('startScan')));
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
      expect(await rig.store.loadKeptRadio(), const KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'));
    });

    testWidgets('a phone that cannot scan with what the app may ask for: the fault in words, the cable still offered', (tester) async {
      final rig = await openRig(tester);
      rig.ble.scanError = const BleFailure(BleFailureKind.permission);
      await startPairing(tester, rig);
      expect(find.text('Not connected'), findsOneWidget);
      expect(words(tester, 'fault-happened'), 'The app is not allowed to use Bluetooth.');
      expect(words(tester, 'fault-todo'), 'Allow "Nearby devices" for it in the phone\'s settings. A radio on a USB cable needs no permission.');
      expect('${words(tester, 'fault-happened')} ${words(tester, 'fault-todo')}', startsWith(permissionMissingWords));
      expect(find.text(Strings.usbHint), findsOneWidget);
      await press(tester, 'Open settings');
      expect(rig.permissions.calls, ['openAppSettings']);
      rig.usbPorts = [usbPort];
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(find.text(Strings.usbHint), findsNothing);
      expect(find.text('Radio on the USB cable'), findsOneWidget);
    });
  });

  group('the list of radios', () {
    testWidgets('names and the signal in words, in the order found; a radio seen again stays one row', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      expect(find.text(Strings.pinWhere), findsOneWidget, reason: 'where the PIN is, before Android asks for it');
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      seeTwo(rig);
      await settle(tester);
      expect(find.text(boxName), findsOneWidget);
      expect(find.text('Strong signal'), findsOneWidget);
      expect(find.text('Weak signal'), findsOneWidget);
      expect(find.textContaining('-52'), findsNothing);
      expect(find.textContaining('dBm'), findsNothing);
      rig.ble.see(const FoundRadio(id: boxId, name: boxName, signal: -75));
      rig.ble.see(const FoundRadio(id: 'C4:5B:BE:00:00:01', name: '', signal: -60));
      await settle(tester);
      expect(find.text(boxName), findsOneWidget);
      expect(find.text('Good signal'), findsOneWidget);
      expect(find.text('Radio without a name'), findsOneWidget);
      expect(tester.getTopLeft(find.text(boxName)).dy, lessThan(tester.getTopLeft(find.text(otherName)).dy));
      expect(tester.getTopLeft(find.text(otherName)).dy, lessThan(tester.getTopLeft(find.text('Radio without a name')).dy));
    });

    testWidgets('a radio on the cable stands first', (tester) async {
      final rig = await openRig(tester);
      rig.usbPorts = [usbPort];
      await startPairing(tester, rig);
      seeTwo(rig);
      await settle(tester);
      expect(find.text('Heltec V3'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Radio on the USB cable')).dy, lessThan(tester.getTopLeft(find.text(boxName)).dy));
    });

    testWidgets('the search ends after 10 seconds; with nothing found it says what to do', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig);
      expect(rig.ble.scanTimeout, const Duration(seconds: 10));
      expect(find.text('Search again'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
      expect(find.text(Strings.noRadioFound), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text(Strings.noRadioFound), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final scans = rig.ble.calls.where((c) => c == 'startScan').length;
      await press(tester, 'Search again');
      expect(rig.ble.calls.where((c) => c == 'startScan').length, scans + 1);
      expect(find.text(Strings.noRadioFound), findsNothing);
    });

    testWidgets('with animations removed on the phone, the word stands in for the bar', (tester) async {
      final rig = await openRig(tester);
      await startPairing(tester, rig, still: true);
      expect(find.byType(LinearProgressIndicator), findsNothing);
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
      expect(statusLine(tester), 'No radio yet. Tap to pair one.');
    });
  });

  group('connecting', () {
    testWidgets('a tap connects, the radio is remembered, and the list of chats shows', (tester) async {
      final rig = await openRig(tester);
      await rig.store.markStepsShown();
      await pairBox(tester, rig);
      await closed(tester);
      expect(rig.ble.scanning, isFalse);
      expect(await rig.store.loadKeptRadio(), kept);
      expect(rig.link.hasRadio, isTrue);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
      expect(find.byKey(const Key('new-chat')), findsOneWidget);
      expect(find.text('Pair a radio'), findsNothing);
    });

    testWidgets('while it connects, the screen says to which radio and where the PIN is', (tester) async {
      final rig = await openRig(tester);
      rig.box.connectGate = Completer<void>();
      await pairBox(tester, rig);
      expect(find.text('Connecting to $boxName…'), findsOneWidget);
      expect(find.text(Strings.pinWhere), findsOneWidget);
      rig.box.connectGate!.complete();
      await settle(tester);
      expect(find.text('Connecting to $boxName…'), findsNothing);
    });

    testWidgets('a pairing the radio has forgotten: the link\'s words, and the Bluetooth settings', (tester) async {
      final rig = await openRig(tester);
      rig.box
        ..isBonded = true
        ..subscribeError = const BleFailure(BleFailureKind.gatt, code: 5);
      await pairBox(tester, rig);
      expect(find.text('Not connected'), findsOneWidget);
      expect('${words(tester, 'fault-happened')} ${words(tester, 'fault-todo')}', staleBondWords);
      await press(tester, 'Open Bluetooth settings');
      expect(rig.permissions.calls, ['openBluetoothSettings']);
      expect(rig.link.hasRadio, isFalse, reason: 'a radio that did not connect is not the app\'s radio');
      expect(await rig.store.loadKeptRadio(), isNull);
      rig.box
        ..isBonded = false
        ..subscribeError = null;
      await press(tester, 'Search again');
      expect(find.text('Radios nearby'), findsOneWidget);
    });

    testWidgets('a wrong PIN: the link\'s words, and where the PIN is', (tester) async {
      final rig = await openRig(tester);
      rig.box.subscribeError = const BleFailure(BleFailureKind.gatt, code: 5);
      await pairBox(tester, rig);
      expect(words(tester, 'fault-happened'), pairingRefusedWords);
      expect(words(tester, 'fault-todo'), 'The radio shows the PIN on its screen. A radio without a screen uses 123456.');
      expect(find.text('Open Bluetooth settings'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Search again'), findsOneWidget);
    });

    testWidgets('a radio that is not found', (tester) async {
      final rig = await openRig(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await pairBox(tester, rig);
      expect(words(tester, 'fault-happened'), 'The radio was not found.');
      expect(words(tester, 'fault-todo'), 'It may be switched off or too far away. Switch it on and hold it close to the phone.');
    });

    testWidgets('Bluetooth switched off: found at the search, with the settings offered', (tester) async {
      final rig = await openRig(tester);
      rig.ble.adapterNow = BleAdapter.off;
      await startPairing(tester, rig);
      expect(words(tester, 'fault-happened'), bluetoothOffWords);
      expect(words(tester, 'fault-todo'), 'Switch it on to reach the radio.');
      await press(tester, 'Open Bluetooth settings');
      expect(rig.permissions.calls, ['openBluetoothSettings']);
      rig.ble.adapterNow = BleAdapter.on;
      await press(tester, 'Search again');
      expect(find.text('Radios nearby'), findsOneWidget);
    });

    testWidgets('a link that drops while connecting, and a fault with no name', (tester) async {
      final rig = await openRig(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.link, code: 19);
      await pairBox(tester, rig);
      expect(words(tester, 'fault-happened'), radioGoneWords);
      expect(words(tester, 'fault-todo'), Strings.doHoldClose);
      rig.box.connectError = const BleFailure(BleFailureKind.notMeshCore);
      await press(tester, 'Search again');
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      expect(words(tester, 'fault-happened'), notMeshCoreWords);
      expect(words(tester, 'fault-todo'), Strings.doRestartRadio);
    });

    testWidgets('a radio that connects and does not answer', (tester) async {
      final rig = await openRig(tester);
      rig.radio.rest.silent = true;
      await pairBox(tester, rig);
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 6)));
      await settle(tester);
      expect(words(tester, 'fault-happened'), Strings.radioSilent);
      expect(rig.link.hasRadio, isFalse);
      expect(await rig.store.loadKeptRadio(), isNull);
    });

    testWidgets('a cable that cannot be opened', (tester) async {
      final rig = await openRig(tester);
      rig
        ..usbPorts = [usbPort]
        ..usbBroken = true;
      await startPairing(tester, rig);
      await press(tester, 'Radio on the USB cable');
      expect(words(tester, 'fault-happened'), Strings.usbFailed);
      expect(words(tester, 'fault-todo'), Strings.doReplug);
      expect(find.text(Strings.pinWhere), findsNothing);
    });

    testWidgets('pairing another radio that fails leaves the remembered one in place', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'));
      await rig.store.markStepsShown();
      rig.usbBroken = true;
      rig.usbLinks.single.refuseOpen = LinkFault.other;
      await showShell(tester, rig);
      expect(statusLine(tester), 'Radio out of reach. Trying again.');
      await searchFromStatus(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      expect(words(tester, 'fault-happened'), 'The radio was not found.');
      expect(rig.link.hasRadio, isTrue);
      expect(rig.link.chosen, same(rig.usbLinks.last));
      expect((await rig.store.loadKeptRadio())!.kind, RadioKind.usb);
    });
  });

  group('notifications', () {
    testWidgets('one sentence first; allowed, and setup goes on; never asked twice', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.notifications = false;
      await pairBox(tester, rig);
      expect(find.text(Strings.notificationsWhy), findsOneWidget);
      expect(rig.permissions.calls, isEmpty);
      await press(tester, 'Allow notifications');
      expect(rig.permissions.calls, ['askNotifications']);
      expect(find.text('How a message gets there'), findsOneWidget);
      expect(await rig.store.notificationsAsked(), isTrue);
    });

    testWidgets('refused: what that means, and setup goes on without them', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..notifications = false
        ..notificationAnswer = Permit.refused;
      await pairBox(tester, rig);
      await press(tester, 'Allow notifications');
      expect(find.text('Notifications are off'), findsOneWidget);
      expect(find.text(Strings.notificationsOff), findsOneWidget);
      await press(tester, 'Ask again');
      expect(rig.permissions.calls, ['askNotifications', 'askNotifications']);
      await press(tester, 'Continue without notifications');
      expect(find.text('How a message gets there'), findsOneWidget);
    });

    testWidgets('refused for good: the settings are offered', (tester) async {
      final rig = await openRig(tester);
      rig.permissions
        ..notifications = false
        ..notificationAnswer = Permit.refusedForGood;
      await pairBox(tester, rig);
      await press(tester, 'Allow notifications');
      expect(find.text('Ask again'), findsNothing);
      await press(tester, 'Open settings');
      expect(rig.permissions.calls.last, 'openAppSettings');
      await press(tester, 'Continue without notifications');
      expect(find.text('How a message gets there'), findsOneWidget);
    });

    testWidgets('"Not now" asks nothing, and the sentence does not come back', (tester) async {
      final rig = await openRig(tester);
      rig.permissions.notifications = false;
      await pairBox(tester, rig);
      await press(tester, 'Not now');
      expect(rig.permissions.calls, isEmpty);
      expect(find.text('How a message gets there'), findsOneWidget);
      await press(tester, 'Open the chats');
      await closed(tester);
      // The link is lost, and the same radio is paired again.
      rig.box.drop(19);
      await settle(tester);
      await searchFromStatus(tester);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await closed(tester);
      expect(find.text(Strings.notificationsWhy), findsNothing);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
    });
  });

  group('the name', () {
    Future<Rig> factoryRig(WidgetTester tester) async {
      final rig = await openRig(tester);
      rig.radio.name = rig.radio.factoryName;
      return rig;
    }

    testWidgets('a radio with the firmware\'s name is asked for one, and the radio gets it', (tester) async {
      final rig = await factoryRig(tester);
      await pairBox(tester, rig);
      expect(find.text('Name your radio'), findsOneWidget);
      expect(find.text('This is the name other people see when you write. The radio came with the name A0A1A2A3.'), findsOneWidget);
      expect(enabled(tester, 'Save the name'), isFalse, reason: 'no name yet');
      await tester.enterText(find.byKey(const Key('name')), ' Tall-7 Mobile ');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(rig.sent.where((f) => f[0] == cmdSetName).single, [cmdSetName, ...utf8.encode('Tall-7 Mobile')]);
      expect(rig.app.status.radioName, 'Tall-7 Mobile');
      expect(find.text('How a message gets there'), findsOneWidget);
    });

    testWidgets('a radio that has a name is not asked', (tester) async {
      final rig = await openRig(tester);
      await pairBox(tester, rig);
      expect(find.text('Name your radio'), findsNothing);
      expect(find.text('How a message gets there'), findsOneWidget);
      expect(rig.count(cmdSetName), 0);
    });

    testWidgets('31 bytes fit, 32 do not, and the room is said from 8 left', (tester) async {
      final rig = await factoryRig(tester);
      await pairBox(tester, rig);
      final field = find.byKey(const Key('name'));
      await tester.enterText(field, 'a' * 22);
      await tester.pump();
      expect(find.byKey(const Key('name-room')), findsNothing);
      await tester.enterText(field, 'a' * 23);
      await tester.pump();
      expect(words(tester, 'name-room'), 'Room for 8 more.');
      await tester.enterText(field, 'a' * 31);
      await tester.pump();
      expect(words(tester, 'name-room'), 'No room for more.');
      expect(enabled(tester, 'Save the name'), isTrue);
      await tester.enterText(field, 'a' * 32);
      await tester.pump();
      expect(words(tester, 'name-room'), 'Too long by 1.');
      expect(enabled(tester, 'Save the name'), isFalse);
      await tester.enterText(field, 'å' * 16);
      await tester.pump();
      expect(words(tester, 'name-room'), 'Too long by 1.', reason: '16 letters are 32 bytes');
      expect(enabled(tester, 'Save the name'), isFalse);
      await tester.enterText(field, '${'å' * 15}a');
      await tester.pump();
      expect(enabled(tester, 'Save the name'), isTrue);
      await tester.enterText(field, '   ');
      await tester.pump();
      expect(enabled(tester, 'Save the name'), isFalse);
    });

    testWidgets('a radio that refuses the name: said in words, and the name can be sent again', (tester) async {
      final rig = await factoryRig(tester);
      rig.radio.refuseName = true;
      await pairBox(tester, rig);
      await tester.enterText(find.byKey(const Key('name')), 'Tall-7');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(words(tester, 'problem'), Strings.radioNoAnswer);
      expect(find.text('Name your radio'), findsOneWidget);
      rig.radio.refuseName = false;
      await press(tester, 'Save the name');
      expect(find.text('Name your radio'), findsNothing);
      expect(rig.radio.name, 'Tall-7');
    });

    testWidgets('keeping the firmware\'s name sends nothing, and the question is asked once per radio', (tester) async {
      final rig = await factoryRig(tester);
      await pairBox(tester, rig);
      await press(tester, 'Keep A0A1A2A3');
      expect(rig.count(cmdSetName), 0);
      expect(await rig.store.nameAsked(rig.radio.key), isTrue);
      await press(tester, 'Open the chats');
      await closed(tester);
      rig.box.drop(19);
      await settle(tester);
      await searchFromStatus(tester);
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await closed(tester);
      expect(find.text('Name your radio'), findsNothing);
      expect(find.byType(FirstRunScreen), findsNothing);
    });
  });

  group('the radio\'s settings', () {
    Future<Rig> americanRig(WidgetTester tester, {String? country = 'SE'}) async {
      final rig = await openRig(tester, country: country);
      rig.radio
        ..frequencyKhz = 910525
        ..spreadingFactor = 7
        ..codingRate = 5;
      return rig;
    }

    testWidgets('not the country\'s: one sentence, and one button that switches', (tester) async {
      final rig = await americanRig(tester);
      await pairBox(tester, rig);
      expect(find.text('Radio settings'), findsOneWidget);
      expect(
        find.text('This radio is not set the way radios in Sweden are, and radios only hear each other on the same settings.'),
        findsOneWidget,
      );
      expect(find.text('910.525 MHz, 62.5 kHz, SF7, CR5'), findsOneWidget);
      expect(find.text('Usual in Sweden'), findsOneWidget);
      expect(find.text('869.618 MHz, 62.5 kHz, SF8, CR8'), findsOneWidget);
      await press(tester, 'Switch to the usual settings');
      expect(rig.sent.where((f) => f[0] == cmdSetRadio).single, [cmdSetRadio, ...u32(869618), ...u32(62500), 8, 8]);
      expect(find.text('How a message gets there'), findsOneWidget);
    });

    testWidgets('keeping them sends nothing', (tester) async {
      final rig = await americanRig(tester);
      await pairBox(tester, rig);
      await press(tester, 'Keep these settings');
      expect(rig.count(cmdSetRadio), 0);
      expect(find.text('How a message gets there'), findsOneWidget);
    });

    testWidgets('a radio that refuses the switch: said in words', (tester) async {
      final rig = await americanRig(tester);
      rig.radio.refuseSettings = true;
      await pairBox(tester, rig);
      await press(tester, 'Switch to the usual settings');
      expect(words(tester, 'problem'), Strings.radioNoAnswer);
      expect(find.text('Radio settings'), findsOneWidget);
    });

    testWidgets('an unknown country, or one with no preset: nothing is said', (tester) async {
      for (final country in [null, 'US']) {
        final rig = await americanRig(tester, country: country);
        await pairBox(tester, rig);
        expect(find.text('Radio settings'), findsNothing, reason: '$country');
        expect(find.text('How a message gets there'), findsOneWidget);
        expect(rig.count(cmdSetRadio), 0);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('settings as the country\'s: nothing is said', (tester) async {
      final rig = await openRig(tester);
      await pairBox(tester, rig);
      expect(find.text('Radio settings'), findsNothing);
    });
  });

  group('the three steps', () {
    testWidgets('are shown once, and closed with one button', (tester) async {
      final rig = await openRig(tester);
      await pairBox(tester, rig);
      for (final lead in [Strings.stepRadioLead, Strings.stepRepeaterLead, Strings.stepAnswerLead]) {
        expect(find.textContaining(lead, findRichText: true), findsOneWidget);
      }
      expect(find.text('Sent'), findsOneWidget);
      expect(find.text('Passed on by 2 radios'), findsOneWidget);
      expect(find.text('Delivered'), findsOneWidget);
      expect(await rig.store.stepsShown(), isFalse);
      await press(tester, 'Open the chats');
      await closed(tester);
      expect(await rig.store.stepsShown(), isTrue);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
    });

    testWidgets('can be left by the back arrow, with the radio still paired', (tester) async {
      final rig = await openRig(tester);
      await pairBox(tester, rig);
      await tester.pageBack();
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
      expect(find.byKey(const Key('new-chat')), findsOneWidget);
    });
  });

  group('the setup advert', () {
    testWidgets('is off unless it is switched on: setup ends and nothing is sent', (tester) async {
      final rig = await openRig(tester);
      expect(rig.firstRun.advert.enabled, isFalse);
      expect(FirstRun(radios: rig.radios, permissions: rig.permissions, countryCode: null).advert.enabled, isFalse);
      await pairBox(tester, rig);
      await press(tester, 'Open the chats');
      await closed(tester);
      expect(rig.count(cmdSelfAdvert), 0);
      expect(await rig.store.advertSent(rig.radio.key), isFalse);
    });

    testWidgets('switched on, on a fake radio: one flood advert at the end of setup, with the country\'s scope', (tester) async {
      final rig = await openRig(tester, advert: true);
      await pairBox(tester, rig);
      expect(rig.count(cmdSelfAdvert), 0, reason: 'not before setup is over');
      await press(tester, 'Open the chats');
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
    testWidgets('with no radio, the status line opens the first run too', (tester) async {
      final rig = await openRig(tester);
      await showShell(tester, rig);
      expect(statusLine(tester), 'No radio yet. Tap to pair one.');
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
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
      expect(rig.ble.calls, isNot(contains('startScan')));
      expect(find.byKey(const Key('new-chat')), findsOneWidget);
    });

    testWidgets('a remembered radio that is away is tried again, and the status line follows', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await showShell(tester, rig);
      expect(statusLine(tester), 'Radio out of reach. Trying again.');
      rig.box.connectError = null;
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 1)));
      await settle(tester);
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
    });

    testWidgets('a fault the person must act on: the status line says so, and the first run is two taps away', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.ble.adapterNow = BleAdapter.off;
      await showShell(tester, rig);
      expect(statusLine(tester), 'Bluetooth is off. Tap to fix.');
      await searchFromStatus(tester);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(words(tester, 'fault-happened'), bluetoothOffWords);
      // Left without a new radio: the remembered one is tried again.
      rig.ble.adapterNow = BleAdapter.on;
      await tester.pageBack();
      await closed(tester);
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
    });

    testWidgets('while connected, a tap on the status line opens "My radio", not the first run', (tester) async {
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

      testWidgets('the sentence before the Bluetooth question, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.permissions.bluetooth = false;
        await startPairing(tester, rig, mode: mode);
        await golden(tester, 'permission');
      });

      testWidgets('the sentence before the location question on Android 11 and older, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.permissions
          ..oldAndroid = true
          ..bluetooth = false;
        await startPairing(tester, rig, mode: mode);
        await golden(tester, 'location_old_android');
      });

      testWidgets('two radios found and one on the cable, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.usbPorts = [usbPort];
        await startPairing(tester, rig, mode: mode);
        seeTwo(rig);
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        await golden(tester, 'scan');
      });

      testWidgets('a pairing the radio has forgotten, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.box
          ..isBonded = true
          ..subscribeError = const BleFailure(BleFailureKind.gatt, code: 5);
        await pairBox(tester, rig, mode: mode);
        await golden(tester, 'fault_stale_bond');
      });

      testWidgets('the name, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.radio.name = rig.radio.factoryName;
        await pairBox(tester, rig, mode: mode);
        await tester.enterText(find.byKey(const Key('name')), 'Tall-7 Mobile');
        await tester.pump();
        // The button's change from switched off to on.
        await tester.pump(const Duration(milliseconds: 300));
        await golden(tester, 'name');
      });

      testWidgets('settings that are not the country\'s, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        rig.radio
          ..frequencyKhz = 910525
          ..spreadingFactor = 7
          ..codingRate = 5;
        await pairBox(tester, rig, mode: mode);
        await golden(tester, 'preset');
      });

      testWidgets('the three steps, ${mode.name}', (tester) async {
        final rig = await openRig(tester);
        await pairBox(tester, rig, mode: mode);
        await golden(tester, 'steps');
      });
    }
  });
}
