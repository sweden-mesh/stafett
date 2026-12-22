import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/version.dart';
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
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/sender_picture.dart';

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
Future<void> openMyRadio(WidgetTester tester, Rig rig, {ThemeMode mode = ThemeMode.light, bool tall = true, double textScale = 1}) async {
  await showShell(tester, rig, mode: mode, textScale: textScale);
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

/// The profile at the top is tapped: the name opens for a change.
Future<void> tapProfile(WidgetTester tester) => tapKey(tester, 'profile');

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
      expect(strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.learned)), 'In use now: se-xxx, heard from the radios nearby.');
      expect(strings.regionInUse(const ScopeChoice('se', ScopeSource.country)), 'In use now: se, the usual one in this country.');
      expect(strings.regionInUse(const ScopeChoice(null, ScopeSource.none)), 'In use now: none. No radio nearby has said one.');
      expect(strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.chosen)), 'In use now: se-xxx, chosen by you.');
      expect(strings.regionInUse(const ScopeChoice(null, ScopeSource.chosen)), 'In use now: none, chosen by you.');
      expect(strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.radio)), 'The radio decides: se-xxx, heard from the radios nearby.');
      expect(strings.regionInUse(const ScopeChoice(null, ScopeSource.radio)), 'The radio decides. It has not heard a region yet.');
    });

    test('a typed region is taken as the controller takes it, or not at all', () {
      expect(regionNameTyped('se-xxx'), 'se-xxx');
      expect(regionNameTyped('  #SE-Xxx '), 'se-xxx');
      expect(regionNameTyped('a' * 30), 'a' * 30);
      for (final bad in ['', '   ', '#', 'se xxx', 'se_xxx', '-se', 'se--xxx', 'sé', '<auto>', 'a' * 31, '##se']) {
        expect(regionNameTyped(bad), isNull, reason: bad);
      }
    });

    test('the radios nearby that pass messages on, in plain words', () {
      expect(strings.radiosNearby(0), 'Waiting to hear other radios.');
      expect(strings.radiosNearby(0), strings.statusConnected(0).substring('Connected. '.length), reason: 'the notification\'s words');
      expect(strings.radiosNearbyWhy(0), 'Until one is heard, your messages reach only the radios close to yours.');
      expect(strings.radiosNearbyWhy(1), 'It carries your messages further than your own radio reaches.');
      expect(strings.radiosNearbyWhy(3), 'They carry your messages further than your own radio reaches.');
      // A sentence, as the notification says it, not a label and a number.
      expect(strings.radiosNearby(1), '1 radio nearby passes messages on.');
      expect(strings.radiosNearby(12), '12 radios nearby pass messages on.');
      for (final n in [0, 1, 2, 3, 12, 40]) {
        expect(strings.radiosNearby(n), strings.statusConnected(n).substring('Connected. '.length), reason: 'the notification\'s words, $n');
      }
    });

    test('the radio\'s list, with and without a known room', () {
      expect(strings.contactsOnRadio(41, 350), 'People and radios your radio remembers: 41 of 350');
      expect(strings.contactsOnRadio(41, 0), 'People and radios your radio remembers: 41');
      expect(strings.contactsTidy(80), startsWith('When the list is 80 % full, Stafett removes'));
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
      expect(linkTodo(status(LinkState.off, fault: LinkFault.bluetoothOff)), 'Switch Bluetooth on to reach your radio.');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.staleBond)), 'Search for radios and connect it again.');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.pairingRefused)), 'Search for radios and connect it again.');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.permissionMissing)), 'Search for radios, and allow it when the phone asks.');
      for (final away in [LinkFault.outOfRange, LinkFault.radioGone, LinkFault.other]) {
        expect(linkTodo(status(LinkState.off, fault: away)), 'Switch it on and hold it near your phone.');
      }
    });
  });

  group('the plain part', () {
    testWidgets('a profile at the top, then the rows in the order of need, with "Advanced" closed', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(find.widgetWithText(AppBar, 'Settings'), findsOneWidget);
      expect(words(tester, 'radio-name'), 'Ida Lund');
      final picture = tester.widget<SenderPicture>(find.descendant(of: find.byKey(const Key('profile')), matching: find.byType(SenderPicture)));
      expect(picture.name, 'Ida Lund');
      expect(picture.channel, isFalse);
      expect(picture.size, Shape.pictureProfile);
      expect(find.descendant(of: find.byKey(const Key('profile')), matching: find.text('IL')), findsOneWidget);
      expect(find.text('The name others see.\nTap to change it.'), findsOneWidget);
      expect(words(tester, 'link'), 'Connected.');
      expect(words(tester, 'radios-nearby'), 'Waiting to hear other radios.');
      expect(words(tester, 'radios-why'), 'Until one is heard, your messages reach only the radios close to yours.');
      expect(find.byKey(const Key('edit-name')), findsOneWidget, reason: 'a pencil says the row can be changed');
      expect(find.text('Search for radios'), findsNothing, reason: 'the radio is here');
      expect(find.text('Use another radio'), findsOneWidget);
      expect(find.text('Advanced'), findsOneWidget);
      expect(find.text('Nothing here is needed to chat.'), findsOneWidget);
      expect(find.text('Region'), findsNothing);
      expect(find.byKey(const Key('public-key')), findsNothing);
      expect(find.text('About this radio'), findsNothing, reason: 'inside "Advanced", which is closed');
      for (final hidden in ['Model', 'Firmware', 'Connection', 'Radio settings', 'Licences']) {
        expect(find.text(hidden), findsNothing, reason: hidden);
      }
      expect(find.textContaining('MHz'), findsNothing);
      expect(find.byKey(const Key('area')), findsNothing, reason: 'a radio set as the country\'s are: nothing is said');
      expect(find.byType(FilledButton), findsNothing, reason: 'no yellow button without something to mend');
      // From the top down: what a person needs first stands first, and the rare things last.
      final order = [
        find.byKey(const Key('profile')),
        find.byKey(const Key('link')),
        find.byKey(const Key('radios-nearby')),
        find.text('Use another radio'),
        find.byKey(const Key('advanced')),
        find.byKey(const Key('version')),
      ];
      for (var i = 1; i < order.length; i++) {
        expect(tester.getTopLeft(order[i]).dy, greaterThan(tester.getTopLeft(order[i - 1]).dy), reason: '$i');
      }
    });

    testWidgets('the version line is the last thing on the page, under "Advanced" open or closed, as in chat apps', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(words(tester, 'version'), 'Running Stafett v$stafettVersion');
      double bottomOfAll() => tester
          .widgetList<Text>(find.descendant(of: find.byType(MyRadioScreen), matching: find.byType(Text)))
          .map((t) => tester.getTopLeft(find.byWidget(t)).dy)
          .reduce((a, b) => a > b ? a : b);
      expect(tester.getTopLeft(find.byKey(const Key('version'))).dy, bottomOfAll(), reason: 'closed');
      await openAdvanced(tester);
      expect(find.text('About this radio'), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const Key('version'))).dy, bottomOfAll(), reason: 'open');
      expect(tester.getTopLeft(find.byKey(const Key('version'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('about-firmware'))).dy));
    });

    testWidgets('a stock radio shows nothing of what a lou radio adds', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(find.byType(LouSection), findsNothing);
      expect(find.text('Save the radio\'s battery'), findsNothing);
    });

    testWidgets('a lou radio has its battery choice among the plain rows, and the switches one by one in "Advanced" before "About this radio"', (tester) async {
      final rig = await openRig(
        tester,
        kept: kept,
        setUp: (radio) => radio.rest
          ..version = 'v1.19.0-lou-22'
          ..console = {
            'lou': 'lou=1 chip=nrf52 has=power,lowbatt power=recommended held=- region=learning lowbatt=3300',
            'power': 'profile=recommended idle=0 gps=0 lna.off=0 rx=on',
            'get lowbatt': '> 3300 mV (battery 3900 mV, warn from 3500 mV)',
          },
      );
      await openMyRadio(tester, rig);
      // The radio is asked after the lists are read, one line at a time.
      for (var i = 0; i < 5 && rig.app.louSettings == null; i++) {
        await settle(tester);
      }
      expect(rig.app.louSettings, isNotNull);
      await settle(tester);
      expect(find.text('Save the radio\'s battery'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('battery-recommended')), matching: find.byKey(const Key('choice-dot'))), findsOneWidget);
      expect(tester.getTopLeft(find.text('Save the radio\'s battery')).dy, lessThan(tester.getTopLeft(find.text('Advanced')).dy));
      expect(find.text('Battery saving, one by one'), findsNothing, reason: 'inside "Advanced", which is closed');
      // "Advanced" is longer with this radio: the screen is made tall enough to hold all of it.
      tester.view.physicalSize = const Size(390, 4200);
      await tester.pump();
      await openAdvanced(tester);
      final oneByOne = tester.getTopLeft(find.text('Battery saving, one by one')).dy;
      expect(oneByOne, greaterThan(tester.getTopLeft(find.text('Region')).dy));
      expect(oneByOne, lessThan(tester.getTopLeft(find.text('About this radio')).dy));
      expect(find.text('Sleep while no phone is connected'), findsOneWidget);
      expect(find.text('The radio switches itself off at 3.30 V. That keeps the battery healthy.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('"About this radio" is the last part of "Advanced": the model, the firmware, how it is connected and the radio settings', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(
        tester.getTopLeft(find.text('About this radio')).dy,
        greaterThan(tester.getBottomLeft(find.byKey(const Key('contacts'))).dy),
        reason: 'after everything else in "Advanced"',
      );
      expect(tester.widget<Text>(find.text('About this radio')).style!.fontSize, StafettType.title.fontSize, reason: 'a part of "Advanced", as "Region" is');
      expect(words(tester, 'about-model'), 'Heltec V3');
      expect(words(tester, 'about-firmware'), 'v1.17.1');
      expect(words(tester, 'about-link'), 'Bluetooth');
      expect(words(tester, 'about-settings'), '869.618 MHz, 62.5 kHz, SF8, CR8');
      for (final label in ['Model', 'Firmware', 'Connection', 'Radio settings']) {
        expect(find.text(label), findsOneWidget, reason: label);
        expect(tester.getTopLeft(find.text(label)).dy, greaterThan(tester.getTopLeft(find.text('About this radio')).dy), reason: label);
      }
    });

    testWidgets('a radio on the cable says so', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'));
      await openMyRadio(tester, rig);
      expect(words(tester, 'link'), 'Connected.');
      await openAdvanced(tester);
      expect(words(tester, 'about-link'), 'USB cable');
    });

    testWidgets('the radios nearby follow what the radio hears while the screen is open', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'radios-nearby'), '1 radio nearby passes messages on.');
      expect(words(tester, 'radios-why'), 'It carries your messages further than your own radio reaches.', reason: 'what the list\'s short line leaves out');
      await hearRegion(tester, rig, 'se-xxx', repeater: 2);
      expect(words(tester, 'radios-nearby'), '2 radios nearby pass messages on.');
    });

    testWidgets('no word of the plain part is a radio person\'s: they are in "Advanced" only, also with it open', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio
        ..frequencyKhz = 910525
        ..spreadingFactor = 7;
      await openMyRadio(tester, rig);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      await tapProfile(tester);
      await openAdvanced(tester);
      final advanced = tester.getTopLeft(find.byKey(const Key('advanced'))).dy;
      var read = 0;
      for (final element in find.byType(Text).evaluate()) {
        final text = element.widget as Text;
        final said = (text.data ?? text.textSpan?.toPlainText() ?? '').toLowerCase();
        if (tester.getTopLeft(find.byWidget(text)).dy >= advanced) continue;
        read++;
        for (final never in [
          'repeater', 'region', 'firmware', 'preset', 'node', 'pair', 'mesh', 'contact', 'mhz', 'khz', 'device',
          'model', 'licence', 'public key', 'address', 'heltec', 'v1.17',
        ]) {
          expect(said.contains(never), isFalse, reason: '"$never" in "$said"');
        }
      }
      expect(read, greaterThan(8), reason: 'the plain part was read: the name, the state, the area, the switch');
      expect(find.textContaining('epeater'), findsNWidgets(2), reason: 'in "Advanced" only the switch for the Repeaters tab says it');
    });

    testWidgets('with the phone\'s text set large, every part still fits the width', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio
        ..frequencyKhz = 910525
        ..spreadingFactor = 7;
      await openMyRadio(tester, rig, textScale: 1.6);
      // Long enough to hold every part at this text size: the list builds only what is in view.
      tester.view.physicalSize = const Size(390, 5000);
      await tester.pump();
      await tapProfile(tester);
      await openAdvanced(tester);
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      for (final key in ['radio-name', 'radios-nearby', 'area', 'about-settings', 'region-in-use', 'public-key', 'contacts']) {
        final box = tester.getRect(find.byKey(Key(key)));
        expect(box.left, greaterThanOrEqualTo(0), reason: key);
        expect(box.right, lessThanOrEqualTo(390), reason: key);
      }
    });

    testWidgets('"Licences" is not on this screen, open or closed: it is under the three dots of the chat list', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(find.text('Licences'), findsNothing);
      await openAdvanced(tester);
      expect(find.text('Licences'), findsNothing);
      await tester.pageBack();
      await settle(tester);
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pump();
      expect(find.text('Licences'), findsOneWidget);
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
      await tapProfile(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('name'))).controller!.text, 'Ida Lund');
      expect(find.text('Others see this name next to your messages.'), findsOneWidget);
      expect(find.text('The name others see.\nTap to change it.'), findsNothing, reason: 'it is open');
      expect(enabled(tester, 'Save the name'), isFalse, reason: 'it is the name the radio has');
      await tester.enterText(find.byKey(const Key('name')), ' Ida Cabin ');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(rig.sent.where((f) => f[0] == cmdSetName).single, [cmdSetName, ...utf8.encode('Ida Cabin')]);
      expect(words(tester, 'radio-name'), 'Ida Cabin');
      expect(find.byKey(const Key('name')), findsNothing);
      expect(find.text('The name others see.\nTap to change it.'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('profile')), matching: find.text('IC')), findsOneWidget, reason: 'the picture follows the name');
    });

    testWidgets('31 bytes fit, 32 do not, an empty one does not, and the room is said from 8 left', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await tapProfile(tester);
      final field = find.byKey(const Key('name'));
      await tester.enterText(field, 'a' * 22);
      await tester.pump();
      expect(find.byKey(const Key('name-room')), findsNothing);
      expect(enabled(tester, 'Save the name'), isTrue);
      await tester.enterText(field, 'a' * 23);
      await tester.pump();
      expect(words(tester, 'name-room'), 'Room for about 8 more letters.');
      await tester.enterText(field, 'a' * 31);
      await tester.pump();
      expect(words(tester, 'name-room'), 'No room for more.');
      expect(enabled(tester, 'Save the name'), isTrue);
      await tester.enterText(field, '${'a' * 29}é ');
      await tester.pump();
      expect(enabled(tester, 'Save the name'), isTrue, reason: 'é is two bytes, the space does not count');
      await tester.enterText(field, '${'a' * 30}é');
      await tester.pump();
      expect(words(tester, 'name-room'), 'Too long by 1 letter.');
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
      await tapProfile(tester);
      await tester.enterText(find.byKey(const Key('name')), 'Ida Cabin');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(words(tester, 'name-problem'), strings.radioNoAnswer);
      expect(find.byKey(const Key('name')), findsOneWidget);
      expect(words(tester, 'radio-name'), 'Ida Lund');
      rig.radio.refuseName = false;
      await press(tester, 'Save the name');
      expect(words(tester, 'radio-name'), 'Ida Cabin');
      expect(find.byKey(const Key('name-problem')), findsNothing);
    });

    testWidgets('"Cancel" leaves the name as it is and sends nothing', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await tapProfile(tester);
      await tester.enterText(find.byKey(const Key('name')), 'Ida Cabin');
      await tester.pump();
      await press(tester, 'Cancel');
      expect(find.byKey(const Key('name')), findsNothing);
      expect(words(tester, 'radio-name'), 'Ida Lund');
      expect(rig.count(cmdSetName), 0);
      // Opened again, the field holds the radio's name, not what was typed and left.
      await tapProfile(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('name'))).controller!.text, 'Ida Lund');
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

    testWidgets('not the country\'s, but radios nearby are heard: no change is offered, it is on the mesh here', (tester) async {
      final rig = await otherSettings(tester);
      await openMyRadio(tester, rig);
      expect(find.byKey(const Key('area')), findsOneWidget);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(find.byKey(const Key('area')), findsNothing);
      expect(find.text('Set it for Sweden'), findsNothing);
      expect(words(tester, 'radios-nearby'), '1 radio nearby passes messages on.');
    });

    testWidgets('not the country\'s: the first run\'s words and its one button, which sets them', (tester) async {
      final rig = await otherSettings(tester);
      await openMyRadio(tester, rig);
      expect(words(tester, 'area'), 'Your radio is set for another area');
      expect(
        words(tester, 'area-why'),
        'People in Sweden will not hear you, and you will not hear them. Stafett can set the radio for Sweden now.',
      );
      expect(tester.getTopLeft(find.byKey(const Key('area'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('radios-nearby'))).dy));
      expect(find.byKey(const Key('radios-why')), findsNothing, reason: 'the part about the area says why nobody is heard');
      expect(tester.getTopLeft(find.byKey(const Key('area'))).dy, lessThan(tester.getTopLeft(find.text('Use another radio')).dy));
      // What the button changes and leaves alone, right over it. Nothing promises a way back.
      expect(words(tester, 'area-safe'), 'Only how the radio listens and sends is changed. Your name and your chats stay as they are.');
      expect(tester.getTopLeft(find.byKey(const Key('area-safe'))).dy, greaterThan(tester.getBottomLeft(find.byKey(const Key('area-why'))).dy));
      expect(tester.getBottomLeft(find.byKey(const Key('area-safe'))).dy, lessThan(tester.getTopLeft(find.text('Set it for Sweden')).dy));
      expect(find.textContaining('MHz'), findsNothing, reason: 'the numbers are in "Advanced" only');
      expect(find.byType(FilledButton), findsOneWidget);
      await openAdvanced(tester);
      expect(words(tester, 'about-settings'), '910.525 MHz, 62.5 kHz, SF7, CR5');
      await press(tester, 'Set it for Sweden');
      expect(rig.sent.where((f) => f[0] == cmdSetRadio).single, [cmdSetRadio, ...u32(869618), ...u32(62500), 8, 8]);
      expect(words(tester, 'about-settings'), '869.618 MHz, 62.5 kHz, SF8, CR8');
      expect(words(tester, 'radio-name'), 'Ida Lund', reason: 'the name stays');
      expect(find.byKey(const Key('area-safe')), findsNothing);
      expect(find.text('Set it for Sweden'), findsNothing);
      expect(find.byKey(const Key('area')), findsNothing);
      expect(find.byKey(const Key('area-why')), findsNothing);
    });

    testWidgets('a radio that does not take them: two sentences, and the button stays', (tester) async {
      final rig = await otherSettings(tester);
      rig.radio.refuseSettings = true;
      await openMyRadio(tester, rig);
      await press(tester, 'Set it for Sweden');
      expect(words(tester, 'settings-problem'), strings.radioNoAnswer);
      expect(enabled(tester, 'Set it for Sweden'), isTrue);
      rig.radio.refuseSettings = false;
      await press(tester, 'Set it for Sweden');
      expect(find.byKey(const Key('settings-problem')), findsNothing);
      expect(find.text('Set it for Sweden'), findsNothing);
    });

    testWidgets('a country with no usual settings, or none: nothing is said, and the numbers stay in "About"', (tester) async {
      for (final country in ['NO', null]) {
        final rig = await otherSettings(tester, country: country);
        await openMyRadio(tester, rig);
        expect(find.byKey(const Key('area')), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
        await openAdvanced(tester);
        expect(words(tester, 'about-settings'), '910.525 MHz, 62.5 kHz, SF7, CR5', reason: '$country');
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
      expect(words(tester, 'forget-why'), 'Stafett then forgets this radio and looks for another. Your chats stay on the phone.');
      expect(find.widgetWithText(TextButton, 'Use another radio'), findsNothing);
      // Its own name over the sentence, under a line: the sentence is about this, not about what stands over it.
      expect(words(tester, 'forget-head'), 'Use another radio');
      expect(tester.getTopLeft(find.byKey(const Key('forget-head'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('forget-why'))).dy));
      expect(tester.getTopLeft(find.byKey(const Key('forget-head'))).dy, greaterThan(tester.getTopLeft(find.byType(Divider).first).dy));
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
      expect(await rig.store.loadOwnName(), isNull, reason: 'its name is forgotten with it');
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
      expect(statusLine(tester), 'Connected');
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
    testWidgets('a radio that answered before and is away now keeps the person\'s name, not the radio\'s Bluetooth name', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await showShell(tester, rig);
      expect(await rig.store.loadOwnName(), 'Ida Lund', reason: 'remembered when the radio said it');
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      rig.box.drop(19);
      await settle(tester);
      await tester.tap(find.byKey(const Key('status-line')));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(words(tester, 'link'), 'Radio out of reach. Trying again.');
      expect(words(tester, 'radio-name'), 'Ida Lund');
      expect(find.text(boxName), findsNothing);
      expect(find.descendant(of: find.byKey(const Key('profile')), matching: find.text('IL')), findsOneWidget, reason: 'the same picture as when connected');
    });

    testWidgets('a new name is remembered too', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await tapProfile(tester);
      await tester.enterText(find.byKey(const Key('name')), 'Karin');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(await rig.store.loadOwnName(), 'Karin');
    });

    testWidgets('out of reach: its remembered name, the state, what to do, and no "Advanced"', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      expect(find.byType(MyRadioScreen), findsOneWidget);
      expect(words(tester, 'radio-name'), boxName);
      expect(words(tester, 'link'), 'Radio out of reach. Trying again.');
      expect(words(tester, 'link-todo'), 'Switch it on and hold it near your phone.');
      expect(find.text('About this radio'), findsNothing, reason: 'it is in "Advanced", and a radio that is away has none');
      for (final gone in ['about-model', 'about-firmware', 'about-link', 'radios-nearby', 'about-settings', 'advanced', 'edit-name']) {
        expect(find.byKey(Key(gone)), findsNothing, reason: gone);
      }
      expect(find.text('The name others see.\nTap to change it.'), findsNothing);
      await tapProfile(tester);
      expect(find.byKey(const Key('name')), findsNothing, reason: 'the name is the radio\'s to keep');
      expect(find.text('Use another radio'), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const Key('version'))).dy, greaterThan(tester.getTopLeft(find.text('Use another radio')).dy), reason: 'the version stays last');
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
      expect(words(tester, 'link-todo'), 'Switch Bluetooth on to reach your radio.');
      expect(find.textContaining('Tap to'), findsNothing);
    });

    testWidgets('a radio with no remembered name is not left without one', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.bluetooth, boxId));
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      expect(words(tester, 'radio-name'), 'Radio without a name');
      expect(find.descendant(of: find.byKey(const Key('profile')), matching: find.byIcon(Icons.person)), findsOneWidget);
    });

    testWidgets('it comes back while the screen is open, and the screen fills in', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      rig.box.connectError = null;
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 1)));
      await settle(tester);
      expect(words(tester, 'radio-name'), 'Ida Lund');
      expect(words(tester, 'link'), 'Connected.');
      expect(find.text('Search for radios'), findsNothing);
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
      for (final part in ['Region', 'Your radio\'s public address']) {
        expect(find.text(part), findsOneWidget);
      }
      expect(find.byKey(const Key('contacts')), findsOneWidget);
      expect(
        find.text('In one area, the radios that pass messages on share a name, the region. A message marked with it stays in that area.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('advanced')), findsOneWidget, reason: 'no second corner inside');
      await openAdvanced(tester);
      expect(find.text('Region'), findsNothing);
      expect(find.text('Show'), findsOneWidget);
    });

    testWidgets('the region in use and why: the country\'s, then heard from the radios nearby', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-in-use'), 'In use now: se, the usual one in this country.');
      expect(chosenOf(tester), ['region-automatic']);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'region-in-use'), 'In use now: se-xxx, heard from the radios nearby.');
      expect(chosenOf(tester), ['region-automatic']);
      for (final what in [strings.regionAutomaticWhat, strings.regionNoneWhat, strings.regionRadioCannot, strings.regionNamedWhat]) {
        expect(find.text(what), findsOneWidget);
      }
    });

    testWidgets('no country and nothing heard: no region', (tester) async {
      final rig = await openRig(tester, kept: kept, country: null);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-in-use'), 'In use now: none. No radio nearby has said one.');
    });

    testWidgets('"No region" takes the scope off the radio and is remembered', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      await tapKey(tester, 'region-none');
      expect(rig.sent.where((f) => f[0] == cmdSetScope).last, [cmdSetScope]);
      expect(rig.radio.scope, isNull);
      expect(words(tester, 'region-in-use'), 'In use now: none, chosen by you.');
      expect(chosenOf(tester), ['region-none']);
      await tester.runAsync(() => rig.app.settled);
      expect(await rig.store.loadOwnerScope(), const OwnerScope.noScope());
      // A repeater's region does not replace the owner's choice.
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'region-in-use'), 'In use now: none, chosen by you.');
      expect(rig.radio.scope, isNull);
    });

    testWidgets('"Decide for me" hands the choice back', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      await tapKey(tester, 'region-none');
      await tapKey(tester, 'region-automatic');
      expect(rig.radio.scope, 'se');
      expect(words(tester, 'region-in-use'), 'In use now: se, the usual one in this country.');
      expect(chosenOf(tester), ['region-automatic']);
      await tester.runAsync(() => rig.app.settled);
      expect(await rig.store.loadOwnerScope(), const OwnerScope.automatic());
    });

    testWidgets('a region the owner types is set on the radio, in the radio\'s form, and remembered', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-form'), strings.regionNameForm);
      expect(enabled(tester, 'Use this region'), isFalse, reason: 'nothing typed');
      await tester.enterText(find.byKey(const Key('region-name')), ' #SE-Xxx ');
      await tester.pump();
      expect(words(tester, 'region-form'), strings.regionNameForm);
      await press(tester, 'Use this region');
      expect(rig.sent.where((f) => f[0] == cmdSetScope).last, setScope('se-xxx'));
      expect(words(tester, 'region-in-use'), 'In use now: se-xxx, chosen by you.');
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
        expect(words(tester, 'region-form'), strings.regionNameBad, reason: bad);
        expect(enabled(tester, 'Use this region'), isFalse, reason: bad);
      }
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(rig.count(cmdSetScope), before);
      expect(chosenOf(tester), ['region-automatic']);
      await tester.enterText(find.byKey(const Key('region-name')), 'a' * 30);
      await tester.pump();
      expect(words(tester, 'region-form'), strings.regionNameForm);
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
      expect(find.text(strings.regionRadioWhat), findsOneWidget);
      expect(find.text(strings.regionRadioCannot), findsNothing);
      await tapKey(tester, 'region-radio');
      expect(rig.sent.where((f) => f[0] == cmdSetScope).last, setScope('<auto>'));
      expect(rig.radio.learning, isTrue);
      expect(words(tester, 'region-in-use'), 'The radio decides: se, heard from the radios nearby.');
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
      expect(find.text('This radio cannot pick a region by itself.'), findsOneWidget);
      expect(find.text(strings.regionRadioWhat), findsNothing);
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
      expect(words(tester, 'region-in-use'), 'In use now: se, the usual one in this country.');
      expect(chosenOf(tester), ['region-automatic']);
      expect(rig.sent.where((f) => f[0] == cmdSetScope), [setScope('se')]);
    });

    testWidgets('opening "Advanced" puts it at the top of the screen; closing it moves nothing', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig, tall: false);
      final list = find.byType(Scrollable).first;
      final top = tester.getTopLeft(list).dy;
      expect(tester.getTopLeft(find.byKey(const Key('advanced'))).dy, greaterThan(top + 100), reason: 'below the rest at first');
      expect(tester.getTopLeft(find.byKey(const Key('advanced'))).dy, lessThan(tester.view.physicalSize.height / tester.view.devicePixelRatio), reason: 'on the screen, to be tapped');
      await openAdvanced(tester);
      expect(tester.getTopLeft(find.byKey(const Key('advanced'))).dy, moreOrLessEquals(top, epsilon: 1));
      final at = tester.getTopLeft(find.byKey(const Key('advanced'))).dy;
      await tester.tap(find.byKey(const Key('advanced')));
      await settle(tester);
      expect(tester.getTopLeft(find.byKey(const Key('advanced'))).dy, lessThanOrEqualTo(at + 400));
    });

    testWidgets('after "Let the radio decide", "Decide for me" keeps the radio learning; "No region" stops it', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio
        ..learns = true
        ..learning = true;
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      await tapKey(tester, 'region-radio');
      expect(rig.radio.learning, isTrue);
      await tapKey(tester, 'region-automatic');
      expect(rig.radio.learning, isTrue, reason: 'the radio\'s own learning is the first source');
      expect(rig.radio.scope, 'se');
      expect(words(tester, 'region-in-use'), 'In use now: se, the usual one in this country.');
      await tapKey(tester, 'region-none');
      expect(rig.radio.learning, isFalse);
    });

    group('"Ask the radios now" (operator 2026-12-19)', () {
      Future<Rig> learningRig(WidgetTester tester) async {
        final rig = await openRig(tester, kept: kept);
        rig.radio
          ..learns = true
          ..learning = true;
        await openMyRadio(tester, rig);
        await openAdvanced(tester);
        return rig;
      }

      testWidgets('shown only while the radio\'s own learning is in use', (tester) async {
        final rig = await learningRig(tester);
        expect(find.byKey(const Key('ask-radios')), findsOneWidget, reason: '"Decide for me" on a radio that learns');
        await tapKey(tester, 'region-radio');
        expect(find.byKey(const Key('ask-radios')), findsOneWidget, reason: '"Let the radio decide"');
        await tapKey(tester, 'region-none');
        expect(find.byKey(const Key('ask-radios')), findsNothing);
        expect(rig.radio.learning, isFalse);
      });

      testWidgets('on stock firmware it is not there', (tester) async {
        final rig = await openRig(tester, kept: kept);
        await openMyRadio(tester, rig);
        await openAdvanced(tester);
        expect(find.byKey(const Key('ask-radios')), findsNothing);
      });

      testWidgets('a tap sends <auto> once, rests 60 seconds, and the region shows when the radio learns it', (tester) async {
        final rig = await learningRig(tester);
        await tapKey(tester, 'region-radio');
        final sets = rig.count(cmdSetScope);
        await tester.tap(find.byKey(const Key('ask-radios')));
        await settle(tester);
        expect(rig.count(cmdSetScope), sets + 1);
        expect(rig.sent.where((f) => f[0] == cmdSetScope).last, setScope('<auto>'));
        expect(words(tester, 'ask-note'), 'Asked. Answers come within a minute.');
        expect(enabled(tester, 'Ask the radios now'), isFalse);
        // The radio hears an answer; the app asks it again 30 seconds after the tap.
        rig.radio.scope = 'se-xxx';
        await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 30)));
        await settle(tester);
        expect(words(tester, 'region-in-use'), 'The radio decides: se-xxx, heard from the radios nearby.');
        await tester.pump(const Duration(seconds: 59));
        expect(enabled(tester, 'Ask the radios now'), isFalse);
        await tester.pump(const Duration(seconds: 1));
        expect(enabled(tester, 'Ask the radios now'), isTrue);
        expect(rig.count(cmdSetScope), sets + 1, reason: 'nothing more is sent');
      });

      testWidgets('a radio that refuses says so in one line', (tester) async {
        final rig = await learningRig(tester);
        rig.radio.refuseScope = true;
        await tester.tap(find.byKey(const Key('ask-radios')));
        await settle(tester);
        expect(words(tester, 'ask-note'), 'The radio said no. Try again in a minute.');
      });
    });

    testWidgets('the public key, and only it, as "the radio\'s public address" that can be copied', (tester) async {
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
      expect(find.textContaining('public key'), findsNothing, reason: 'it is the public address, in one name only');
      await press(tester, 'Copy the address');
      expect(copied, hex);
      expect(words(tester, 'key-copied'), 'Copied.');
      expect(rig.count(cmdExportPrivateKey), 0);
    });

    testWidgets('the contacts on the radio, of how many, and when Stafett tidies', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio.rest.contacts = [contactFrame(seed: 1, name: hill), contactFrame(seed: 40, name: lake)];
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'contacts'), 'People and radios your radio remembers: 2 of 350');
      expect(
        find.text('When the list is 80 % full, Stafett removes the oldest ones you never wrote to. Radios that pass messages on go first.'),
        findsOneWidget,
      );
      expect(find.textContaining('epeater'), findsNWidgets(2), reason: 'in "Advanced" only the switch for the Repeaters tab says it');
      expect(find.textContaining('ontacts'), findsNothing);
    });

    testWidgets('"Auto-add groups": on at first, a tap turns it off and keeps that, the sentence says what it means (NEWCOMER-APP-40, NEWCOMER-APP-47)', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(find.byKey(const Key('auto-channels-on')), findsOneWidget);
      expect(words(tester, 'auto-channels-what'), 'Every group on your radio is in Groups.');
      await tapKey(tester, 'auto-channels-switch');
      expect(find.byKey(const Key('auto-channels-off')), findsOneWidget);
      expect(words(tester, 'auto-channels-what'), 'Groups lists only the groups you have opened or written in.');
      expect(rig.app.autoAddChannels, isFalse);
      expect(await tester.runAsync(() => rig.store.setting(AppState.autoChannelsKey)), 'off');
    });

    testWidgets('"Show repeaters": off at first, a tap turns it on and keeps that (NEWCOMER-APP-51)', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(find.byKey(const Key('repeaters-tab-off')), findsOneWidget);
      expect(find.text('Show repeaters'), findsOneWidget);
      expect(find.text('Adds a Repeaters tab, for anyone who looks after a repeater of their own.'), findsOneWidget);
      await tapKey(tester, 'repeaters-tab-switch');
      expect(find.byKey(const Key('repeaters-tab-on')), findsOneWidget);
      expect(rig.app.showsRepeaters, isTrue);
      expect(await tester.runAsync(() => rig.store.setting(AppState.repeatersTabKey)), 'on');
    });

    testWidgets('"Auto-add people" is gone: People lists everyone the radio knows (NEWCOMER-APP-49)', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(find.byKey(const Key('auto-channels-switch')), findsOneWidget);
      expect(find.byKey(const Key('auto-contacts-switch')), findsNothing);
      expect(find.text('Auto-add people'), findsNothing);
    });
  });

  group('how "Settings" looks', () {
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

      ScrollPosition listOf(WidgetTester tester) =>
          tester.state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first).position;

      /// Scrolls until the top of [part] stands right under the top bar: no line is cut in half there.
      Future<void> toTop(WidgetTester tester, Finder part) async {
        final position = listOf(tester);
        for (var i = 0; i < 4; i++) {
          final offset = tester.getTopLeft(part).dy - tester.getBottomLeft(find.byType(AppBar)).dy;
          position.jumpTo((position.pixels + offset).clamp(0, position.maxScrollExtent));
          await tester.pump();
        }
      }

      testWidgets('"Advanced" open with a learned region, ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        await toTop(tester, find.byKey(const Key('advanced')));
        await golden(tester, 'advanced_learned');
      });

      testWidgets('"Advanced" open, the radios just asked, ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        await toTop(tester, find.byKey(const Key('advanced')));
        await tester.tap(find.byKey(const Key('ask-radios')));
        await settle(tester);
        expect(enabled(tester, 'Ask the radios now'), isFalse);
        // The button's colour turns to the resting one over a moment.
        await tester.pump(const Duration(seconds: 1));
        await golden(tester, 'advanced_asked');
      });

      testWidgets('a region name that is not one, ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        // The list builds its rows as they come near: first to the part's start, then to the row.
        await toTop(tester, find.byKey(const Key('advanced')));
        await toTop(tester, find.byKey(const Key('region-pick')));
        await toTop(tester, find.byKey(const Key('region-radio')));
        await tester.enterText(find.byKey(const Key('region-name')), 'Se xxx!');
        await tester.pump();
        await toTop(tester, find.byKey(const Key('region-radio')));
        await golden(tester, 'region_invalid');
      });

      testWidgets('the end of "Advanced": the public address, the radio\'s list, and "About this radio", ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        // To the end of the list, in jumps: a drag past the end would stretch the picture.
        final position = listOf(tester);
        for (var i = 0; i < 4; i++) {
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
        }
        expect(find.text('About this radio'), findsOneWidget);
        await golden(tester, 'advanced_about');
      });

      testWidgets('the name open for a change, with little room left, ${mode.name}', (tester) async {
        await heard(tester);
        await tapProfile(tester);
        await tester.enterText(find.byKey(const Key('name')), 'Ida Lund up at the northern huts');
        await tester.pump();
        await golden(tester, 'rename');
      });

      testWidgets('a radio set for another area, and "Use another radio" pressed, ${mode.name}', (tester) async {
        final rig = await openRig(tester, kept: kept);
        rig.radio
          ..frequencyKhz = 910525
          ..spreadingFactor = 7
          ..codingRate = 5;
        await openMyRadio(tester, rig, mode: mode, tall: false);
        await press(tester, 'Use another radio');
        await golden(tester, 'other_area');
      });

      testWidgets('the radio out of reach, ${mode.name}', (tester) async {
        final rig = await openRig(tester, kept: kept);
        // As after any earlier connection: the name the radio gave for itself is remembered.
        await tester.runAsync(() => rig.store.saveOwnName('Ida Lund'));
        rig.box.connectError = const BleFailure(BleFailureKind.timeout);
        await openMyRadio(tester, rig, mode: mode, tall: false);
        await golden(tester, 'no_radio');
      });
    }
  });
}
