import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';
import 'package:stafett/src/ui/screens/my_radio_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/status_line.dart';
import 'package:stafett/src/ui/strings.dart';

import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show announcement, setScope;
import 'first_run_support.dart';
import 'support.dart';

const kept = KeptRadio(RadioKind.bluetooth, boxId, name: boxName);
const cmdExportPrivateKey = 23;
const cmdGetChannel = 31;

String words(WidgetTester tester, String key) {
  final keyed = find.byKey(Key(key));
  final text = tester.widget(keyed) is Text ? keyed : find.descendant(of: keyed, matching: find.byType(Text));
  return tester.widget<Text>(text).data!;
}

bool enabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>())).enabled;

/// The app started with a remembered radio, and the status line tapped. [tall] makes the screen
/// long enough to hold all of "Advanced", so that a test need not scroll.
Future<void> openMyRadio(WidgetTester tester, Rig rig, {ThemeMode mode = ThemeMode.light, bool tall = true}) async {
  await showShell(tester, rig, mode: mode);
  if (tall) {
    tester.view.physicalSize = const Size(390, 2600);
    await tester.pump();
  }
  await tester.tap(find.byKey(const Key('status-line')));
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
}

Future<void> openAdvanced(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('advanced')));
  await settle(tester);
}

/// A repeater says its region: one more repeater heard, and one vote for [region].
Future<void> hearRegion(WidgetTester tester, Rig rig, String region, {required int repeater}) async {
  rig.box.notify(announcement(region, repeater: repeater));
  await settle(tester);
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await settle(tester);
}

AppStatus status(LinkState link, {LinkFault? fault, String? name}) =>
    AppStatus(link: link, fault: fault, radioName: name, scope: const ScopeChoice(null, ScopeSource.none));

void main() {
  setUpAll(loadFonts);

  group('the words', () {
    test('the region in use and why, for every source', () {
      expect(Strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.learned)), 'In use: se-xxx, learned from the repeaters nearby.');
      expect(Strings.regionInUse(const ScopeChoice('se', ScopeSource.country)), 'In use: se, the country\'s usual region.');
      expect(Strings.regionInUse(const ScopeChoice(null, ScopeSource.none)), 'In use: no region. No repeater nearby has said one.');
      expect(Strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.chosen)), 'In use: se-xxx, chosen by you.');
      expect(Strings.regionInUse(const ScopeChoice(null, ScopeSource.chosen)), 'In use: no region, chosen by you.');
      expect(Strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.radio)), 'The radio decides. It had se-xxx when Stafett last asked it.');
      expect(Strings.regionInUse(const ScopeChoice(null, ScopeSource.radio)), 'The radio decides. It had no region when Stafett last asked it.');
    });

    test('a typed region is taken as the controller takes it, or not at all', () {
      expect(regionNameTyped('se-xxx'), 'se-xxx');
      expect(regionNameTyped('  #SE-Xxx '), 'se-xxx');
      expect(regionNameTyped('a' * 30), 'a' * 30);
      for (final bad in ['', '   ', '#', 'se xxx', 'se_xxx', '-se', 'se--xxx', 'sé', '<auto>', 'a' * 31, '##se']) {
        expect(regionNameTyped(bad), isNull, reason: bad);
      }
    });

    test('the repeaters heard', () {
      expect(Strings.repeatersHeard(0), 'No repeaters heard in the last 30 minutes.');
      expect(Strings.repeatersHeard(1), '1 repeater heard in the last 30 minutes.');
      expect(Strings.repeatersHeard(2), '2 repeaters heard in the last 30 minutes.');
    });

    test('the contacts, with and without a known room', () {
      expect(Strings.contactsOnRadio(41, 350), 'The radio holds 41 of 350 contacts.');
      expect(Strings.contactsOnRadio(41, 0), 'The radio holds 41 contacts.');
      expect(Strings.contactsTidy(80), startsWith('When the list is 80 % full, Stafett removes'));
    });

    test('a key is shown in groups of 8 and copied unbroken', () {
      final key = List<int>.generate(32, (i) => i * 8 + 1);
      expect(keyHex(key).length, 64);
      expect(keyHex(key), startsWith('010911'));
      expect(keyInGroups(key).split(' ').length, 8);
      expect(keyInGroups(key).replaceAll(' ', ''), keyHex(key));
      expect(keyInGroups([0xAB, 0x0C]), 'ab0c');
    });

    test('the link\'s state is the status line\'s, without the repeaters and without "Tap to"', () {
      expect(linkWords(status(LinkState.connected, name: 'R')), const StatusWords('Connected.'));
      expect(linkWords(status(LinkState.connected)).words, 'Connecting…');
      expect(linkWords(status(LinkState.connecting)).words, 'Connecting…');
      expect(linkWords(status(LinkState.off)), const StatusWords('Not connected.'));
      expect(linkWords(status(LinkState.off, fault: LinkFault.outOfRange)), const StatusWords('Radio out of reach. Trying again.', isFault: true));
      expect(linkWords(status(LinkState.off, fault: LinkFault.bluetoothOff)), const StatusWords('Bluetooth is off.', isFault: true));
    });

    test('what to do about a link that is off', () {
      expect(linkTodo(status(LinkState.connected, name: 'R')), isNull);
      expect(linkTodo(status(LinkState.connecting)), isNull);
      expect(linkTodo(status(LinkState.off)), isNull, reason: 'closed on purpose');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.bluetoothOff)), 'Switch it on to reach the radio.');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.staleBond)), 'Search for radios to pair it again.');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.pairingRefused)), 'Search for radios to pair it again.');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.permissionMissing)), 'Search for radios, and allow it when Android asks.');
      for (final away in [LinkFault.outOfRange, LinkFault.radioGone, LinkFault.other]) {
        expect(linkTodo(status(LinkState.off, fault: away)), 'Switch it on and hold it close to the phone.');
      }
    });
  });

  group('the plain part', () {
    testWidgets('what the radio is, as the radio says it, with "Advanced" closed', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(find.widgetWithText(AppBar, 'My radio'), findsOneWidget);
      expect(words(tester, 'radio-name'), 'Tall-7 Mobile');
      expect(words(tester, 'model'), 'Heltec V3, firmware v1.17.1.');
      expect(words(tester, 'link'), 'Connected. The radio is paired over Bluetooth.');
      expect(words(tester, 'repeaters'), 'No repeaters heard in the last 30 minutes.');
      expect(words(tester, 'settings'), 'Radio settings: 869.618 MHz, 62.5 kHz, SF8, CR8. They are the usual ones in Sweden.');
      expect(find.text('Switch to the usual settings'), findsNothing);
      expect(find.text('Search for radios'), findsNothing, reason: 'the radio is here');
      expect(find.text('Use another radio'), findsOneWidget);
      expect(find.text('Advanced'), findsOneWidget);
      expect(find.text('Region'), findsNothing);
      expect(find.byKey(const Key('public-key')), findsNothing);
      expect(find.byType(FilledButton), findsNothing, reason: 'no yellow button without something to mend');
    });

    testWidgets('a radio on the cable says so', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'));
      await openMyRadio(tester, rig);
      expect(words(tester, 'link'), 'Connected. The radio is on the USB cable.');
    });

    testWidgets('the repeaters heard follow what the radio hears while the screen is open', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'repeaters'), '1 repeater heard in the last 30 minutes.');
      await hearRegion(tester, rig, 'se-xxx', repeater: 2);
      expect(words(tester, 'repeaters'), '2 repeaters heard in the last 30 minutes.');
    });

    testWidgets('nothing is asked of the radio that this screen has no business with', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(rig.count(cmdExportPrivateKey), 0);
      for (final never in ['Telemetry', 'Position', 'Latitude', 'Battery', 'Private key']) {
        expect(find.textContaining(never), findsNothing, reason: never);
      }
    });
  });

  group('the name', () {
    testWidgets('is changed on the radio, and the screen shows the new one', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(find.byKey(const Key('name')), findsNothing);
      await press(tester, 'Change the name');
      expect(tester.widget<TextField>(find.byKey(const Key('name'))).controller!.text, 'Tall-7 Mobile');
      expect(enabled(tester, 'Save the name'), isFalse, reason: 'it is the name the radio has');
      await tester.enterText(find.byKey(const Key('name')), ' Tall-8 Cabin ');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(rig.sent.where((f) => f[0] == cmdSetName).single, [cmdSetName, ...utf8.encode('Tall-8 Cabin')]);
      expect(words(tester, 'radio-name'), 'Tall-8 Cabin');
      expect(find.byKey(const Key('name')), findsNothing);
      expect(find.text('Change the name'), findsOneWidget);
    });

    testWidgets('31 bytes fit, 32 do not, an empty one does not, and the room is said from 8 left', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await press(tester, 'Change the name');
      final field = find.byKey(const Key('name'));
      await tester.enterText(field, 'a' * 22);
      await tester.pump();
      expect(find.byKey(const Key('name-room')), findsNothing);
      expect(enabled(tester, 'Save the name'), isTrue);
      await tester.enterText(field, 'a' * 23);
      await tester.pump();
      expect(words(tester, 'name-room'), 'Room for 8 more.');
      await tester.enterText(field, 'a' * 31);
      await tester.pump();
      expect(words(tester, 'name-room'), 'No room for more.');
      expect(enabled(tester, 'Save the name'), isTrue);
      await tester.enterText(field, '${'a' * 29}é ');
      await tester.pump();
      expect(enabled(tester, 'Save the name'), isTrue, reason: 'é is two bytes, the space does not count');
      await tester.enterText(field, '${'a' * 30}é');
      await tester.pump();
      expect(words(tester, 'name-room'), 'Too long by 1.');
      expect(enabled(tester, 'Save the name'), isFalse);
      await tester.enterText(field, '  ');
      await tester.pump();
      expect(enabled(tester, 'Save the name'), isFalse);
      expect(rig.count(cmdSetName), 0);
    });

    testWidgets('a radio that does not take it: two sentences, and the field stays', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio.refuseName = true;
      await openMyRadio(tester, rig);
      await press(tester, 'Change the name');
      await tester.enterText(find.byKey(const Key('name')), 'Tall-8 Cabin');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(words(tester, 'name-problem'), Strings.radioNoAnswer);
      expect(find.byKey(const Key('name')), findsOneWidget);
      expect(words(tester, 'radio-name'), 'Tall-7 Mobile');
      rig.radio.refuseName = false;
      await press(tester, 'Save the name');
      expect(words(tester, 'radio-name'), 'Tall-8 Cabin');
      expect(find.byKey(const Key('name-problem')), findsNothing);
    });

    testWidgets('"Keep" leaves the name as it is and sends nothing', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await press(tester, 'Change the name');
      await tester.enterText(find.byKey(const Key('name')), 'Tall-8 Cabin');
      await tester.pump();
      await press(tester, 'Keep Tall-7 Mobile');
      expect(find.byKey(const Key('name')), findsNothing);
      expect(words(tester, 'radio-name'), 'Tall-7 Mobile');
      expect(rig.count(cmdSetName), 0);
      // Opened again, the field holds the radio's name, not what was typed and left.
      await press(tester, 'Change the name');
      expect(tester.widget<TextField>(find.byKey(const Key('name'))).controller!.text, 'Tall-7 Mobile');
    });
  });

  group('the radio settings', () {
    Future<Rig> otherSettings(WidgetTester tester, {String? country = 'SE'}) async {
      final rig = await openRig(tester, kept: kept, country: country);
      rig.radio
        ..frequencyKhz = 910525
        ..spreadingFactor = 7
        ..codingRate = 5;
      return rig;
    }

    testWidgets('not the country\'s: the sentence and the one button of the first run, which sets them', (tester) async {
      final rig = await otherSettings(tester);
      await openMyRadio(tester, rig);
      expect(words(tester, 'settings'), 'Radio settings: 910.525 MHz, 62.5 kHz, SF7, CR5.');
      expect(words(tester, 'settings-differ'), Strings.presetWhy('SE'));
      expect(find.text('Usual in Sweden'), findsOneWidget);
      expect(find.text('869.618 MHz, 62.5 kHz, SF8, CR8'), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      await press(tester, 'Switch to the usual settings');
      expect(rig.sent.where((f) => f[0] == cmdSetRadio).single, [cmdSetRadio, ...u32(869618), ...u32(62500), 8, 8]);
      expect(words(tester, 'settings'), 'Radio settings: 869.618 MHz, 62.5 kHz, SF8, CR8. They are the usual ones in Sweden.');
      expect(find.text('Switch to the usual settings'), findsNothing);
      expect(find.byKey(const Key('settings-differ')), findsNothing);
    });

    testWidgets('a radio that does not take them: two sentences, and the button stays', (tester) async {
      final rig = await otherSettings(tester);
      rig.radio.refuseSettings = true;
      await openMyRadio(tester, rig);
      await press(tester, 'Switch to the usual settings');
      expect(words(tester, 'settings-problem'), Strings.radioNoAnswer);
      expect(enabled(tester, 'Switch to the usual settings'), isTrue);
      rig.radio.refuseSettings = false;
      await press(tester, 'Switch to the usual settings');
      expect(find.byKey(const Key('settings-problem')), findsNothing);
      expect(find.text('Switch to the usual settings'), findsNothing);
    });

    testWidgets('a country with no preset, or none: the line and nothing more', (tester) async {
      for (final country in ['NO', null]) {
        final rig = await otherSettings(tester, country: country);
        await openMyRadio(tester, rig);
        expect(words(tester, 'settings'), 'Radio settings: 910.525 MHz, 62.5 kHz, SF7, CR5.', reason: '$country');
        expect(find.byKey(const Key('settings-differ')), findsNothing);
        expect(find.text('Switch to the usual settings'), findsNothing);
        expect(rig.count(cmdSetRadio), 0);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('"Use another radio"', () {
    testWidgets('asks with one sentence, and "Keep this radio" changes nothing', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(find.byKey(const Key('forget-why')), findsNothing);
      await press(tester, 'Use another radio');
      expect(words(tester, 'forget-why'), 'Stafett then forgets Tall-7 Mobile and looks for radios nearby. Your chats stay on the phone.');
      expect(find.text('Use another radio'), findsNothing);
      expect(rig.link.hasRadio, isTrue, reason: 'nothing happens before the answer');
      await press(tester, 'Keep this radio');
      expect(find.byKey(const Key('forget-why')), findsNothing);
      expect(find.text('Use another radio'), findsOneWidget);
      expect(rig.link.hasRadio, isTrue);
      expect(rig.link.state, LinkState.connected);
      expect(await rig.store.loadKeptRadio(), kept);
    });

    testWidgets('"Forget this radio" disconnects, forgets it and opens the pairing', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await rig.store.markStepsShown();
      await openMyRadio(tester, rig);
      await press(tester, 'Use another radio');
      await press(tester, 'Forget this radio');
      await tester.pump(const Duration(seconds: 1));
      expect(rig.link.hasRadio, isFalse);
      expect(rig.link.state, LinkState.off);
      expect(rig.box.calls, contains('disconnect'));
      expect(await rig.store.loadKeptRadio(), isNull);
      expect(find.byType(MyRadioScreen), findsNothing);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(find.text('Looking for your radio'), findsOneWidget);
      // A radio is picked there, and it is the app's radio from then on.
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(find.byType(MyRadioScreen), findsNothing);
      expect(statusLine(tester), 'Connected. No other radios heard yet.');
      expect(await rig.store.loadKeptRadio(), kept);
    });

    testWidgets('the pairing left without a radio: there is none, and nothing is tried', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await press(tester, 'Use another radio');
      await press(tester, 'Forget this radio');
      await tester.pump(const Duration(seconds: 1));
      await tester.pageBack();
      await closed(tester);
      expect(find.byKey(const Key('status-line')), findsNothing, reason: 'no radio and no chat: the welcome');
      expect(find.text('Connect your radio'), findsOneWidget);
      await tester.runAsync(() async => rig.timers.elapse(const Duration(minutes: 5)));
      await settle(tester);
      expect(rig.link.state, LinkState.off);
    });
  });

  group('a radio that is not connected', () {
    testWidgets('out of reach: its remembered name, the state, what to do, and no "Advanced"', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      expect(find.byType(MyRadioScreen), findsOneWidget);
      expect(words(tester, 'radio-name'), boxName);
      expect(words(tester, 'link'), 'Radio out of reach. Trying again.');
      expect(words(tester, 'link-todo'), 'Switch it on and hold it close to the phone. The radio is paired over Bluetooth.');
      expect(find.text(Strings.restWhenConnected), findsOneWidget);
      for (final gone in ['model', 'repeaters', 'settings', 'advanced']) {
        expect(find.byKey(Key(gone)), findsNothing, reason: gone);
      }
      expect(find.text('Change the name'), findsNothing);
      expect(find.text('Use another radio'), findsOneWidget);
    });

    testWidgets('"Search for radios" opens the pairing and keeps the remembered radio', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      await press(tester, 'Search for radios');
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(find.byType(MyRadioScreen), findsNothing);
      expect(rig.link.hasRadio, isTrue);
      expect(await rig.store.loadKeptRadio(), kept);
    });

    testWidgets('Bluetooth off: the fault in the status line\'s words, and what to do', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.ble.adapterNow = BleAdapter.off;
      await openMyRadio(tester, rig);
      expect(words(tester, 'link'), 'Bluetooth is off.');
      expect(words(tester, 'link-todo'), 'Switch it on to reach the radio. The radio is paired over Bluetooth.');
      expect(find.textContaining('Tap to'), findsNothing);
    });

    testWidgets('a radio with no remembered name is not left without one', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.bluetooth, boxId));
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      expect(words(tester, 'radio-name'), 'Radio without a name');
    });

    testWidgets('it comes back while the screen is open, and the screen fills in', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      rig.box.connectError = null;
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 1)));
      await settle(tester);
      expect(words(tester, 'radio-name'), 'Tall-7 Mobile');
      expect(words(tester, 'link'), 'Connected. The radio is paired over Bluetooth.');
      expect(find.text('Search for radios'), findsNothing);
      expect(find.text(Strings.restWhenConnected), findsNothing);
      expect(find.byKey(const Key('advanced')), findsOneWidget);
    });
  });

  group('"Advanced"', () {
    bool chosen(WidgetTester tester, String key) =>
        find.descendant(of: find.byKey(Key(key)), matching: find.text('Chosen')).evaluate().isNotEmpty;

    List<String> chosenOf(WidgetTester tester) => [
      for (final key in ['region-automatic', 'region-none', 'region-radio', 'region-named'])
        if (chosen(tester, key)) key,
    ];

    testWidgets('opens and closes at a tap, one level deep', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(find.text('Show'), findsOneWidget);
      await openAdvanced(tester);
      expect(find.text('Hide'), findsOneWidget);
      for (final part in ['Region', 'Public key', 'Contacts']) {
        expect(find.text(part), findsOneWidget);
      }
      expect(find.byKey(const Key('advanced')), findsOneWidget, reason: 'no second corner inside');
      await openAdvanced(tester);
      expect(find.text('Region'), findsNothing);
      expect(find.text('Show'), findsOneWidget);
    });

    testWidgets('the region in use and why: the country\'s, then learned from the repeaters', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-in-use'), 'In use: se, the country\'s usual region.');
      expect(chosenOf(tester), ['region-automatic']);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'region-in-use'), 'In use: se-xxx, learned from the repeaters nearby.');
      expect(chosenOf(tester), ['region-automatic']);
      for (final what in [Strings.regionAutomaticWhat, Strings.regionNoneWhat, Strings.regionRadioCannot, Strings.regionNamedWhat]) {
        expect(find.text(what), findsOneWidget);
      }
    });

    testWidgets('no country and nothing heard: no region', (tester) async {
      final rig = await openRig(tester, kept: kept, country: null);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-in-use'), 'In use: no region. No repeater nearby has said one.');
    });

    testWidgets('"No region" takes the scope off the radio and is remembered', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      await tapKey(tester, 'region-none');
      expect(rig.sent.where((f) => f[0] == cmdSetScope).last, [cmdSetScope]);
      expect(rig.radio.scope, isNull);
      expect(words(tester, 'region-in-use'), 'In use: no region, chosen by you.');
      expect(chosenOf(tester), ['region-none']);
      await tester.runAsync(() => rig.app.settled);
      expect(await rig.store.loadOwnerScope(), const OwnerScope.noScope());
      // A repeater's region does not replace the owner's choice.
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'region-in-use'), 'In use: no region, chosen by you.');
      expect(rig.radio.scope, isNull);
    });

    testWidgets('"Decide for me" hands the choice back', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      await tapKey(tester, 'region-none');
      await tapKey(tester, 'region-automatic');
      expect(rig.radio.scope, 'se');
      expect(words(tester, 'region-in-use'), 'In use: se, the country\'s usual region.');
      expect(chosenOf(tester), ['region-automatic']);
      await tester.runAsync(() => rig.app.settled);
      expect(await rig.store.loadOwnerScope(), const OwnerScope.automatic());
    });

    testWidgets('a region the owner types is set on the radio, in the radio\'s form, and remembered', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-form'), Strings.regionNameForm);
      expect(enabled(tester, 'Use this region'), isFalse, reason: 'nothing typed');
      await tester.enterText(find.byKey(const Key('region-name')), ' #SE-Xxx ');
      await tester.pump();
      expect(words(tester, 'region-form'), Strings.regionNameForm);
      await press(tester, 'Use this region');
      expect(rig.sent.where((f) => f[0] == cmdSetScope).last, setScope('se-xxx'));
      expect(words(tester, 'region-in-use'), 'In use: se-xxx, chosen by you.');
      expect(chosenOf(tester), ['region-named']);
      expect(enabled(tester, 'Use this region'), isFalse, reason: 'it is the one in use');
      await tester.runAsync(() => rig.app.settled);
      expect(await rig.store.loadOwnerScope(), OwnerScope.named('se-xxx'));
    });

    testWidgets('a name that is not a region\'s: the sentence says the form, and nothing can be sent', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      final before = rig.count(cmdSetScope);
      for (final bad in ['Se xxx!', 'se_xxx', '-se', 'a' * 31]) {
        await tester.enterText(find.byKey(const Key('region-name')), bad);
        await tester.pump();
        expect(words(tester, 'region-form'), Strings.regionNameBad, reason: bad);
        expect(enabled(tester, 'Use this region'), isFalse, reason: bad);
      }
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(rig.count(cmdSetScope), before);
      expect(chosenOf(tester), ['region-automatic']);
      await tester.enterText(find.byKey(const Key('region-name')), 'a' * 30);
      await tester.pump();
      expect(words(tester, 'region-form'), Strings.regionNameForm);
      expect(enabled(tester, 'Use this region'), isTrue);
    });

    testWidgets('a chosen name is in the field when the screen opens', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await rig.store.saveOwnerScope(OwnerScope.named('se-xxx'));
      await tester.runAsync(() async => rig.app.scope.chooseScope('se-xxx'));
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('region-name'))).controller!.text, 'se-xxx');
      expect(chosenOf(tester), ['region-named']);
      // With a name chosen, one that is not a region's still cannot be sent.
      await tester.enterText(find.byKey(const Key('region-name')), 'Se xxx!');
      await tester.pump();
      expect(enabled(tester, 'Use this region'), isFalse);
    });

    testWidgets('"Let the radio decide" on a radio that learns: <auto>, and Stafett sets no scope after it', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio
        ..learns = true
        ..learning = true;
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(rig.radio.scope, 'se');
      expect(find.text(Strings.regionRadioWhat), findsOneWidget);
      expect(find.text(Strings.regionRadioCannot), findsNothing);
      await tapKey(tester, 'region-radio');
      expect(rig.sent.where((f) => f[0] == cmdSetScope).last, setScope('<auto>'));
      expect(rig.radio.learning, isTrue);
      expect(words(tester, 'region-in-use'), 'The radio decides. It had se when Stafett last asked it.');
      expect(chosenOf(tester), ['region-radio']);
      await tester.runAsync(() => rig.app.settled);
      expect(await rig.store.loadOwnerScope(), const OwnerScope.radioDecides());
      final sets = rig.count(cmdSetScope);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      await hearRegion(tester, rig, 'se-xxx', repeater: 2);
      await tester.runAsync(() async => rig.timers.elapse(const Duration(minutes: 10)));
      await settle(tester);
      expect(rig.count(cmdSetScope), sets);
      expect(chosenOf(tester), ['region-radio']);
    });

    testWidgets('"Let the radio decide" on stock firmware: one sentence says it cannot, and a tap sends nothing', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(find.text('This radio\'s firmware cannot pick a region by itself.'), findsOneWidget);
      expect(find.text(Strings.regionRadioWhat), findsNothing);
      final sent = rig.sent.length;
      await tapKey(tester, 'region-radio');
      expect(rig.sent.length, sent);
      expect(rig.sent.where((f) => f[0] == cmdSetScope), isNot(contains(setScope('<auto>'))));
      expect(rig.app.scope.radioDecides, isFalse, reason: 'the row takes no tap');
      expect(rig.radio.scope, 'se');
      expect(chosenOf(tester), ['region-automatic']);
    });

    testWidgets('a saved "the radio decides" on stock firmware shows as "Decide for me"', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await tester.runAsync(() async => rig.app.scope.letRadioDecide());
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-in-use'), 'In use: se, the country\'s usual region.');
      expect(chosenOf(tester), ['region-automatic']);
      expect(rig.sent.where((f) => f[0] == cmdSetScope), [setScope('se')]);
    });

    testWidgets('after "Let the radio decide", any other choice has Stafett set the scope again', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio
        ..learns = true
        ..learning = true;
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      await tapKey(tester, 'region-radio');
      expect(rig.radio.learning, isTrue);
      await tapKey(tester, 'region-automatic');
      expect(rig.radio.learning, isFalse);
      expect(rig.radio.scope, 'se');
      expect(words(tester, 'region-in-use'), 'In use: se, the country\'s usual region.');
    });

    testWidgets('the public key, and only it, as text that can be copied', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      const hex = 'a0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebf';
      expect(words(tester, 'public-key'), 'a0a1a2a3 a4a5a6a7 a8a9aaab acadaeaf b0b1b2b3 b4b5b6b7 b8b9babb bcbdbebf');
      expect(find.byKey(const Key('key-copied')), findsNothing);
      await press(tester, 'Copy the key');
      expect(copied, hex);
      expect(words(tester, 'key-copied'), 'Copied.');
      expect(rig.count(cmdExportPrivateKey), 0);
    });

    testWidgets('the contacts on the radio, of how many, and when Stafett tidies', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio.rest.contacts = [contactFrame(seed: 1, name: hill), contactFrame(seed: 40, name: lake)];
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'contacts'), 'The radio holds 2 of 350 contacts.');
      expect(
        find.text('When the list is 80 % full, Stafett removes the oldest ones you never wrote with, repeaters first.'),
        findsOneWidget,
      );
    });
  });

  group('how "My radio" looks', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      Future<void> golden(WidgetTester tester, String name) =>
          expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/myradio_${name}_${mode.name}.png'));

      Future<Rig> heard(WidgetTester tester) async {
        final rig = await openRig(tester, kept: kept);
        rig.radio
          ..learns = true
          ..learning = true;
        rig.radio.rest.contacts = [
          for (var i = 0; i < 41; i++) contactFrame(seed: i * 5, name: 'SE-XXX-Hill-${i.toRadixString(16).padLeft(4, '0')}'),
        ];
        await openMyRadio(tester, rig, mode: mode, tall: false);
        for (final repeater in [1, 2, 3]) {
          await hearRegion(tester, rig, 'se-xxx', repeater: repeater);
        }
        return rig;
      }

      testWidgets('connected, "Advanced" closed, ${mode.name}', (tester) async {
        await heard(tester);
        await golden(tester, 'connected');
      });

      testWidgets('"Advanced" open with a learned region, ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        await tester.drag(find.byType(ListView), const Offset(0, -392));
        await tester.pump();
        await golden(tester, 'advanced_learned');
      });

      testWidgets('a region name that is not one, ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        await tester.drag(find.byType(ListView), const Offset(0, -700));
        await tester.pump();
        await tester.enterText(find.byKey(const Key('region-name')), 'Se xxx!');
        await tester.pump();
        await golden(tester, 'region_invalid');
      });

      testWidgets('the radio out of reach, ${mode.name}', (tester) async {
        final rig = await openRig(tester, kept: kept);
        rig.box.connectError = const BleFailure(BleFailureKind.timeout);
        await openMyRadio(tester, rig, mode: mode, tall: false);
        await golden(tester, 'no_radio');
      });
    }
  });
}
