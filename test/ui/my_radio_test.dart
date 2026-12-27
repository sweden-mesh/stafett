import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/connector/meshcore_protocol.dart' show respCodeNoMoreMessages;
import 'package:stafett/src/app/alarm_sender.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/version.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/nearby_hello.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/battery.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';
import 'package:stafett/src/ui/screens/my_radio_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/status_line.dart';
import 'package:stafett/src/ui/strings.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/sender_picture.dart';

import '../app/app_state_test.dart' as app_state;
import '../link/slow_link.dart';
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

/// An advert that ends in an error nobody foresaw, as when the phone's storage cannot be read.
class BrokenHello extends NearbyHello {
  BrokenHello() : super(enabled: true);

  @override
  Future<HelloOutcome> send(AppState app) async => throw StateError('not foreseen');

  @override
  Future<HelloOutcome> sendToAll(AppState app) async => throw StateError('not foreseen');
}

/// "Settings" alone on the screen, with calls of the test's own.
Future<void> showSettings(WidgetTester tester, Rig rig, {Future<void> Function()? onDisconnect, NearbyHello? hello, bool toAlarm = false}) async {
  await showShell(tester, rig);
  await tester.pumpWidget(
    MaterialApp(
      theme: StafettTheme.light,
      home: MyRadioScreen(
        app: rig.app,
        countryCode: 'SE',
        onSearch: () {},
        onUseAnother: (_) async {},
        onDisconnect: onDisconnect,
        onConnect: () async {},
        hello: hello,
        toAlarm: toAlarm,
      ),
    ),
  );
  await settle(tester);
}

/// Taps [target] and gives the errors that nobody caught, which the app only writes in its log.
Future<List<Object>> tapWithErrors(WidgetTester tester, Finder target) async {
  final errors = <Object>[];
  await runZonedGuarded(() => tester.tap(target), (error, _) => errors.add(error));
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
  return errors;
}

/// The app started with a remembered radio, and the status line tapped: the top page of Settings.
/// [tall] makes the screen long enough to hold all of a page, so that a test need not scroll.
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

/// One of the rows of the top page is tapped, and its page has slid in: `radio`, `app` or
/// `advanced`.
Future<void> openPage(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(Key('settings-$name')));
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
}

Future<void> openRadio(WidgetTester tester) => openPage(tester, 'radio');
Future<void> openApp(WidgetTester tester) => openPage(tester, 'app');
Future<void> openAdvanced(WidgetTester tester) => openPage(tester, 'advanced');

/// Back from a page to the top page.
Future<void> back(WidgetTester tester) async {
  await tester.pageBack();
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
}

/// The name on the Radio page is tapped: it opens for a change.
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

/// The link drops and comes back by itself; the radio that answers then has the address [key].
Future<void> comeBack(WidgetTester tester, Rig rig, List<int> key) async {
  rig.radio.key = key;
  rig.box.drop(19);
  await settle(tester);
  await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 30)));
  await settle(tester);
  expect(rig.app.status.isStarted, isTrue);
}

void main() {
  setUpAll(loadFonts);

  group('the words', () {
    test('the region in use and why, for every source', () {
      expect(strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.learned)), 'In use now: se-xxx, heard from the relays nearby.');
      expect(strings.regionInUse(const ScopeChoice('se', ScopeSource.country)), 'In use now: se, the usual one in this country.');
      expect(strings.regionInUse(const ScopeChoice(null, ScopeSource.none)), 'In use now: none. No relay nearby has said one.');
      expect(strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.chosen)), 'In use now: se-xxx, chosen by you.');
      expect(strings.regionInUse(const ScopeChoice(null, ScopeSource.chosen)), 'In use now: none, chosen by you.');
      expect(strings.regionInUse(const ScopeChoice('se-xxx', ScopeSource.radio)), 'The radio decides: se-xxx, heard from the relays nearby.');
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
      expect(strings.radiosNearby(0), 'Waiting to hear a relay.');
      expect(strings.radiosNearby(0), strings.statusConnected(0).substring('Connected. '.length), reason: 'the notification\'s words');
      expect(strings.radiosNearbyWhy(0), 'Until one is heard, your messages reach only the radios close to yours.');
      expect(strings.radiosNearbyWhy(1), 'It carries your messages further than your own radio reaches.');
      expect(strings.radiosNearbyWhy(3), 'They carry your messages further than your own radio reaches.');
      // A sentence, as the notification says it, not a label and a number.
      expect(strings.radiosNearby(1), '1 relay nearby passes messages on.');
      expect(strings.radiosNearby(12), '12 relays nearby pass messages on.');
      for (final n in [0, 1, 2, 3, 12, 40]) {
        expect(strings.radiosNearby(n), strings.statusConnected(n).substring('Connected. '.length), reason: 'the notification\'s words, $n');
      }
    });

    test('the radio\'s list, with and without a known room', () {
      expect(strings.contactsOnRadio(41, 350), 'People and relays your radio remembers: 41 of 350');
      expect(strings.contactsOnRadio(41, 0), 'People and relays your radio remembers: 41');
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

  group('the top page', () {
    testWidgets('a card at the top, then the four rows with a line each, and the version last (NEWCOMER-APP-60)', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(find.widgetWithText(AppBar, 'Settings'), findsOneWidget);
      expect(words(tester, 'radio-name'), 'Ida Lund');
      final picture = tester.widget<SenderPicture>(find.descendant(of: find.byKey(const Key('profile')), matching: find.byType(SenderPicture)));
      expect(picture.name, 'Ida Lund');
      expect(picture.channel, isFalse);
      expect(picture.size, Shape.pictureProfile);
      expect(find.descendant(of: find.byKey(const Key('profile')), matching: find.text('IL')), findsOneWidget);
      expect(words(tester, 'link'), 'Connected to Heltec V3.');
      expect(words(tester, 'radios-nearby'), 'Waiting to hear a relay.');
      expect(words(tester, 'radios-why'), 'Until one is heard, your messages reach only the radios close to yours.');
      expect(find.byKey(const Key('edit-name')), findsNothing, reason: 'the name is changed on the Radio page');
      expect(find.text('Search for radios'), findsNothing, reason: 'the radio is here');
      for (final (key, title, what) in [
        ('settings-radio', 'Radio', 'Connection, name, region, check my radio\'s settings'),
        ('settings-app', 'App', 'Groups, people, the Repeaters tab'),
        ('settings-advanced', 'Advanced', 'For the next step, when you want more control.'),
        ('about-app', 'About Stafett', 'Version, privacy, licences'),
      ]) {
        expect(find.descendant(of: find.byKey(Key(key)), matching: find.text(title)), findsOneWidget, reason: key);
        expect(find.descendant(of: find.byKey(Key(key)), matching: find.text(what)), findsOneWidget, reason: key);
        expect(find.descendant(of: find.byKey(Key(key)), matching: find.byIcon(Icons.chevron_right)), findsOneWidget, reason: 'a row that opens a page: $key');
      }
      expect(find.text('Region'), findsNothing);
      expect(find.byKey(const Key('public-key')), findsNothing);
      expect(find.text('About this radio'), findsNothing, reason: 'on the Radio page');
      for (final hidden in ['Model', 'Firmware', 'Radio settings', 'Licences', 'Use another radio', 'Disconnect']) {
        expect(find.text(hidden), findsNothing, reason: hidden);
      }
      expect(find.textContaining('MHz'), findsNothing);
      expect(find.byKey(const Key('area')), findsNothing, reason: 'a radio set as the country\'s are: nothing is said');
      expect(find.byType(FilledButton), findsNothing, reason: 'no yellow button without something to mend');
      expect(find.byType(TextButton), findsNothing, reason: 'an app, not a web page: no underlined words to tap');
      final order = [
        find.byKey(const Key('profile')),
        find.byKey(const Key('radios-nearby')),
        find.byKey(const Key('settings-radio')),
        find.byKey(const Key('settings-app')),
        find.byKey(const Key('settings-advanced')),
        find.byKey(const Key('about-app')),
        find.byKey(const Key('version')),
      ];
      for (var i = 1; i < order.length; i++) {
        expect(tester.getTopLeft(order[i]).dy, greaterThan(tester.getTopLeft(order[i - 1]).dy), reason: '$i');
      }
    });

    testWidgets('each row opens its own page, and back comes to the top page', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      for (final (name, title, inside) in [
        ('radio', 'Radio', 'Use another radio'),
        ('app', 'App', 'Show repeaters'),
        ('advanced', 'Advanced', 'Choose how the region is picked'),
      ]) {
        await openPage(tester, name);
        expect(find.byKey(Key('page-$name')), findsOneWidget, reason: name);
        expect(find.widgetWithText(AppBar, title), findsOneWidget, reason: name);
        expect(find.text(inside), findsOneWidget, reason: name);
        expect(find.byKey(const Key('version')), findsNothing, reason: 'the top page is under it: $name');
        await back(tester);
        expect(find.byKey(Key('page-$name')), findsNothing, reason: name);
        expect(find.byKey(const Key('version')), findsOneWidget, reason: name);
      }
      await tester.tap(find.byKey(const Key('about-app')));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.widgetWithText(AppBar, 'About Stafett'), findsOneWidget);
    });

    testWidgets('the version line is the last thing on the page, as in chat apps', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(words(tester, 'version'), 'Running Stafett v$stafettVersion');
      final bottomOfAll = tester
          .widgetList<Text>(find.descendant(of: find.byType(MyRadioScreen), matching: find.byType(Text)))
          .map((t) => tester.getTopLeft(find.byWidget(t)).dy)
          .reduce((a, b) => a > b ? a : b);
      expect(tester.getTopLeft(find.byKey(const Key('version'))).dy, bottomOfAll);
    });

    testWidgets('a stock radio shows nothing of what a lou radio adds', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      for (final page in ['radio', 'advanced']) {
        await openPage(tester, page);
        expect(find.byType(LouSection), findsNothing, reason: page);
        expect(find.text('Save the radio\'s battery'), findsNothing, reason: page);
        await back(tester);
      }
    });

    testWidgets('a lou radio has its battery choice on the Radio page, and the switches one by one on the Advanced page after "Region"', (tester) async {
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
      expect(find.text('Save the radio\'s battery'), findsNothing, reason: 'not on the top page');
      // The pages are longer with this radio: the screen is made tall enough to hold all of one.
      tester.view.physicalSize = const Size(390, 4200);
      await tester.pump();
      await openRadio(tester);
      expect(find.text('Save the radio\'s battery'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('battery-recommended')), matching: find.byKey(const Key('choice-dot'))), findsOneWidget);
      expect(tester.getTopLeft(find.text('Save the radio\'s battery')).dy, lessThan(tester.getTopLeft(find.text('About this radio')).dy));
      expect(find.text('Battery saving, one by one'), findsNothing, reason: 'on the Advanced page');
      await back(tester);
      await openAdvanced(tester);
      final oneByOne = tester.getTopLeft(find.text('Battery saving, one by one')).dy;
      expect(oneByOne, greaterThan(tester.getTopLeft(find.text('Region')).dy));
      expect(oneByOne, greaterThan(tester.getTopLeft(find.byKey(const Key('public-key'))).dy));
      expect(find.text('Sleep while no phone is connected'), findsOneWidget);
      expect(find.text('The radio switches itself off at 3.30 V. That keeps the battery healthy.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the radios nearby follow what the radio hears while the screen is open', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'radios-nearby'), '1 relay nearby passes messages on.');
      expect(words(tester, 'radios-why'), 'It carries your messages further than your own radio reaches.', reason: 'what the list\'s short line leaves out');
      await hearRegion(tester, rig, 'se-xxx', repeater: 2);
      expect(words(tester, 'radios-nearby'), '2 relays nearby pass messages on.');
    });

    testWidgets('no word of the top page is a radio person\'s, but for the radio\'s model and the rows\' lines of what is inside', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio
        ..frequencyKhz = 910525
        ..spreadingFactor = 7;
      await openMyRadio(tester, rig);
      // The approved mock-ups (operator 2026-12-22): the card says the model, and each row names
      // what its page holds.
      const named = ['link', 'settings-radio-what', 'settings-app-what', 'settings-advanced-what', 'about-app-what'];
      var read = 0;
      for (final element in find.descendant(of: find.byType(MyRadioScreen), matching: find.byType(Text)).evaluate()) {
        final text = element.widget as Text;
        if (named.contains((text.key as ValueKey<String>?)?.value)) continue;
        final said = (text.data ?? text.textSpan?.toPlainText() ?? '').toLowerCase();
        read++;
        for (final never in [
          'repeater', 'region', 'firmware', 'preset', 'node', 'pair', 'mesh', 'contact', 'mhz', 'khz', 'device',
          'model', 'licence', 'public key', 'address', 'heltec', 'v1.17',
        ]) {
          expect(said.contains(never), isFalse, reason: '"$never" in "$said"');
        }
      }
      expect(read, greaterThan(8), reason: 'the top page was read: the name, the area, the rows, the version');
      expect(words(tester, 'link'), 'Connected to Heltec V3.');
      expect(find.textContaining('egion'), findsOneWidget, reason: 'the Radio row\'s line only');
    });

    testWidgets('with the phone\'s text set large, every part of every page still fits the width', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio
        ..frequencyKhz = 910525
        ..spreadingFactor = 7;
      await openMyRadio(tester, rig, textScale: 1.6);
      // Long enough to hold every part at this text size: the list builds only what is in view.
      tester.view.physicalSize = const Size(390, 5000);
      await tester.pump();
      void fits(List<String> keys) {
        expect(tester.takeException(), isNull, reason: 'nothing overflows');
        for (final key in keys) {
          final box = tester.getRect(find.byKey(Key(key)));
          expect(box.left, greaterThanOrEqualTo(0), reason: key);
          expect(box.right, lessThanOrEqualTo(390), reason: key);
        }
      }

      fits(['radio-name', 'radios-nearby', 'area', 'settings-radio', 'about-app']);
      await openRadio(tester);
      await tapProfile(tester);
      fits(['radio-name', 'name', 'about-settings', 'radio-region', 'disconnect-why']);
      await back(tester);
      await openAdvanced(tester);
      await tester.enterText(find.byKey(const Key('region-name')), 'a' * 30);
      await tester.pump();
      fits(['region-in-use', 'public-key', 'region-named-pill', 'region-automatic-pill']);
      await back(tester);
      await openApp(tester);
      fits(['contacts', 'repeaters-tab-what']);
    });

    testWidgets('"Licences" is a row of "About Stafett", and is under the three dots of the chat list too', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(find.text('Licences'), findsNothing, reason: 'not on the top page');
      await tester.tap(find.byKey(const Key('about-app')));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.descendant(of: find.byKey(const Key('about-licences')), matching: find.text('Licences')), findsOneWidget);
      await back(tester);
      await back(tester);
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pump();
      expect(find.text('Licences'), findsOneWidget);
    });

    testWidgets('nothing is asked of the radio that this screen has no business with', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      for (final page in ['radio', 'app', 'advanced']) {
        await openPage(tester, page);
        expect(rig.count(cmdExportPrivateKey), 0);
        for (final never in ['Telemetry', 'Position', 'Latitude', 'Private key']) {
          expect(find.textContaining(never), findsNothing, reason: '$never on $page');
        }
        await back(tester);
      }
    });
  });

  group('the Radio page', () {
    testWidgets('the connection, the buttons as buttons, the name, the region in use, the check, and "About this radio" in that order', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
      expect(find.text('Connection'), findsNWidgets(2), reason: 'the heading, and the fact in "About this radio"');
      expect(words(tester, 'link'), 'Connected to Heltec V3.');
      for (final label in ['Disconnect', 'Use another radio', 'Check my radio']) {
        expect(find.widgetWithText(OutlinedButton, label), findsOneWidget, reason: label);
      }
      expect(words(tester, 'disconnect-why'), 'To use the radio in another app, tap Disconnect first.');
      expect(find.byType(TextButton), findsNothing, reason: 'an app, not a web page: no underlined words to tap');
      expect(find.text('Your name'), findsOneWidget);
      expect(words(tester, 'radio-name'), 'Ida Lund');
      expect(find.text('The name others see.\nTap to change it.'), findsOneWidget);
      expect(find.byKey(const Key('edit-name')), findsOneWidget, reason: 'a pencil says the row can be changed');
      expect(words(tester, 'radio-region'), 'In use now: se, the usual one in this country. Change it under Advanced.');
      expect(find.byKey(const Key('region-automatic')), findsNothing, reason: 'read only here');
      expect(find.text('Check my radio\'s settings'), findsOneWidget);
      final order = [
        find.text('Connection').first,
        find.byKey(const Key('disconnect')),
        find.byKey(const Key('disconnect-why')),
        find.byKey(const Key('use-another')),
        find.text('Your name'),
        find.byKey(const Key('radio-region')),
        find.byKey(const Key('cc-start')),
        find.text('About this radio'),
      ];
      for (var i = 1; i < order.length; i++) {
        expect(tester.getTopLeft(order[i]).dy, greaterThan(tester.getTopLeft(order[i - 1]).dy), reason: '$i');
      }
    });

    testWidgets('the region on the Radio page follows the one in use', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'radio-region'), 'In use now: se-xxx, heard from the relays nearby. Change it under Advanced.');
    });

    testWidgets('"About this radio" is the last part: the model, the firmware, how it is connected and the radio settings', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
      expect(tester.widget<Text>(find.text('About this radio')).style!.fontSize, StafettType.title.fontSize, reason: 'a part of the page, as "Region" is');
      expect(words(tester, 'about-model'), 'Heltec V3');
      expect(words(tester, 'about-firmware'), 'v1.17.1');
      expect(words(tester, 'about-link'), 'Bluetooth');
      expect(words(tester, 'about-settings'), '869.618 MHz, 62.5 kHz, SF8, CR8');
      for (final label in ['Model', 'Firmware', 'Radio settings']) {
        expect(find.text(label), findsOneWidget, reason: label);
        expect(tester.getTopLeft(find.text(label)).dy, greaterThan(tester.getTopLeft(find.text('About this radio')).dy), reason: label);
      }
    });

    testWidgets('a radio on the cable says so', (tester) async {
      final rig = await openRig(tester, kept: const KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'));
      await openMyRadio(tester, rig);
      expect(words(tester, 'link'), 'Connected to Heltec V3.');
      await openRadio(tester);
      expect(words(tester, 'about-link'), 'USB cable');
    });
  });

  group('the name', () {
    testWidgets('is changed on the radio, and the screen shows the new one', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
      expect(find.byKey(const Key('name')), findsNothing);
      await tapProfile(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('name'))).controller!.text, 'Ida Lund');
      expect(find.text('Others see this name next to your messages.'), findsOneWidget);
      expect(find.text('The name others see.\nTap to change it.'), findsNothing, reason: 'it is open');
      expect(enabled(tester, 'Save the name'), isFalse, reason: 'it is the name the radio has');
      expect(find.widgetWithText(OutlinedButton, 'Cancel'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('name')), ' Ida Cabin ');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(rig.sent.where((f) => f[0] == cmdSetName).single, [cmdSetName, ...utf8.encode('Ida Cabin')]);
      expect(words(tester, 'radio-name'), 'Ida Cabin');
      expect(find.byKey(const Key('name')), findsNothing);
      expect(find.text('The name others see.\nTap to change it.'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('profile')), matching: find.text('IC')), findsOneWidget, reason: 'the picture follows the name');
      await back(tester);
      expect(words(tester, 'radio-name'), 'Ida Cabin', reason: 'the card on the top page too');
    });

    testWidgets('31 bytes fit, 32 do not, an empty one does not, and the room is said from 8 left', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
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
      await openRadio(tester);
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
      await openRadio(tester);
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
      expect(words(tester, 'radios-nearby'), '1 relay nearby passes messages on.');
    });

    testWidgets('not the country\'s: the first run\'s words and its one button on the top page, which sets them', (tester) async {
      final rig = await otherSettings(tester);
      await openMyRadio(tester, rig);
      expect(words(tester, 'area'), 'Your radio is set for another area');
      expect(
        words(tester, 'area-why'),
        'People in Sweden will not hear you, and you will not hear them. Stafett can set the radio for Sweden now.',
      );
      expect(tester.getTopLeft(find.byKey(const Key('area'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('radios-nearby'))).dy));
      expect(find.byKey(const Key('radios-why')), findsNothing, reason: 'the part about the area says why nobody is heard');
      expect(tester.getTopLeft(find.byKey(const Key('area'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('settings-radio'))).dy));
      // What the button changes and leaves alone, right over it. Nothing promises a way back.
      expect(words(tester, 'area-safe'), 'Only how the radio listens and sends is changed. Your name and your chats stay as they are.');
      expect(tester.getTopLeft(find.byKey(const Key('area-safe'))).dy, greaterThan(tester.getBottomLeft(find.byKey(const Key('area-why'))).dy));
      expect(tester.getBottomLeft(find.byKey(const Key('area-safe'))).dy, lessThan(tester.getTopLeft(find.text('Set it for Sweden')).dy));
      expect(find.textContaining('MHz'), findsNothing, reason: 'the numbers are on the Radio page only');
      expect(find.byType(FilledButton), findsOneWidget);
      await openRadio(tester);
      expect(words(tester, 'about-settings'), '910.525 MHz, 62.5 kHz, SF7, CR5');
      await back(tester);
      await press(tester, 'Set it for Sweden');
      expect(rig.sent.where((f) => f[0] == cmdSetRadio).single, [cmdSetRadio, ...u32(869618), ...u32(62500), 8, 8]);
      expect(words(tester, 'radio-name'), 'Ida Lund', reason: 'the name stays');
      expect(find.byKey(const Key('area-safe')), findsNothing);
      expect(find.text('Set it for Sweden'), findsNothing);
      expect(find.byKey(const Key('area')), findsNothing);
      expect(find.byKey(const Key('area-why')), findsNothing);
      await openRadio(tester);
      expect(words(tester, 'about-settings'), '869.618 MHz, 62.5 kHz, SF8, CR8');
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

    testWidgets('that one radio did not take them is not said about the next', (tester) async {
      final rig = await otherSettings(tester);
      rig.radio.refuseSettings = true;
      await openMyRadio(tester, rig);
      await press(tester, 'Set it for Sweden');
      await comeBack(tester, rig, rig.radio.key);
      expect(find.byKey(const Key('settings-problem')), findsOneWidget);
      await comeBack(tester, rig, List.filled(32, 7));
      expect(find.byKey(const Key('settings-problem')), findsNothing);
      expect(enabled(tester, 'Set it for Sweden'), isTrue);
    });

    testWidgets('a country with no usual settings, or none: nothing is said, and the numbers stay in "About this radio"', (tester) async {
      for (final country in ['NO', null]) {
        final rig = await otherSettings(tester, country: country);
        await openMyRadio(tester, rig);
        expect(find.byKey(const Key('area')), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
        await openRadio(tester);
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
      await openRadio(tester);
      expect(find.byKey(const Key('forget-why')), findsNothing);
      await press(tester, 'Use another radio');
      expect(words(tester, 'forget-why'), 'Stafett then forgets this radio and looks for another. Your chats stay on the phone.');
      expect(find.byKey(const Key('use-another')), findsNothing);
      // Its own name over the sentence, under a line: the sentence is about this, not about what stands over it.
      expect(words(tester, 'forget-head'), 'Use another radio');
      expect(tester.getTopLeft(find.byKey(const Key('forget-head'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('forget-why'))).dy));
      expect(tester.getTopLeft(find.byKey(const Key('forget-head'))).dy, greaterThan(tester.getTopLeft(find.byType(Divider).first).dy));
      // Both answers are buttons; the one that cannot be taken back is in the warning colour.
      final colors = StafettColors.of(tester.element(find.byKey(const Key('forget'))));
      final forget = tester.widget<OutlinedButton>(find.descendant(of: find.byKey(const Key('forget')), matching: find.byType(OutlinedButton)));
      expect(forget.style!.foregroundColor!.resolve({}), colors.warning);
      expect(forget.style!.side!.resolve({})!.color, colors.warning);
      expect(find.widgetWithText(OutlinedButton, 'Keep this radio'), findsOneWidget);
      expect(rig.link.hasRadio, isTrue, reason: 'nothing happens before the answer');
      await press(tester, 'Keep this radio');
      expect(find.byKey(const Key('forget-why')), findsNothing);
      expect(find.text('Use another radio'), findsOneWidget);
      expect(rig.link.hasRadio, isTrue);
      expect(rig.link.state, LinkState.connected);
      expect(await rig.store.loadKeptRadio(), kept);
    });

    group('"Tell people far away I am here" on the top page', () {
      const cmdSelfAdvert = 7;
      final button = find.widgetWithText(OutlinedButton, 'Tell people far away I am here');

      testWidgets('it stands under the nearby one, says that relays pass it on, and sends nothing before a tap', (tester) async {
        final rig = await openRig(tester, kept: kept, advert: true);
        await openMyRadio(tester, rig);
        expect(tester.getTopLeft(button).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('tell-nearby-what'))).dy));
        expect(words(tester, 'tell-all-what'), contains('relays pass it on'));
        expect(words(tester, 'tell-all-what'), contains('position'), reason: 'an advert carries it when the radio shares it');
        expect(rig.count(cmdSelfAdvert), 0);
      });

      testWidgets('each tap sends one flood and says so, with no waiting time; the nearby words stay', (tester) async {
        final rig = await openRig(tester, kept: kept, advert: true);
        await openMyRadio(tester, rig);
        await tapKey(tester, 'tell-all');
        expect(words(tester, 'told-all'), 'Done. Your radio has said your name, and the relays that hear it pass it on.');
        expect(find.byKey(const Key('tell-all-what')), findsNothing, reason: 'the outcome takes its place');
        expect(find.byKey(const Key('tell-nearby-what')), findsOneWidget);
        await tapKey(tester, 'tell-all');
        expect(rig.sent.where((f) => f[0] == cmdSelfAdvert), [
          [cmdSelfAdvert, 1],
          [cmdSelfAdvert, 1],
        ]);
        expect(words(tester, 'told-all'), startsWith('Done.'));
      });

      testWidgets('a radio that refuses: the fault in the warning colour', (tester) async {
        final rig = await openRig(tester, kept: kept, advert: true, setUp: (r) => r.refuseAdvert = true);
        await openMyRadio(tester, rig);
        await tapKey(tester, 'tell-all');
        expect(words(tester, 'told-all'), 'The radio said no, so your name did not go out. If it says no every time, its software may need an update.');
        expect(tester.widget<Text>(find.descendant(of: find.byKey(const Key('told-all')), matching: find.byType(Text))).style!.color, StafettColors.light.warning);
      });

      testWidgets('what a tap gave stands under the same radio after a dropped link, and not under another one', (tester) async {
        final rig = await openRig(tester, kept: kept, advert: true);
        await openMyRadio(tester, rig);
        await tapKey(tester, 'tell-nearby');
        await tapKey(tester, 'tell-all');
        await comeBack(tester, rig, rig.radio.key);
        expect(words(tester, 'told-all'), startsWith('Done.'));
        expect(words(tester, 'told'), startsWith('Done.'));
        await comeBack(tester, rig, List.filled(32, 7));
        expect(find.byKey(const Key('told-all')), findsNothing);
        expect(find.byKey(const Key('told')), findsNothing);
        expect(find.byKey(const Key('tell-all-what')), findsOneWidget);
      });

      testWidgets('an outcome that comes when another radio has taken over is not told under that one', (tester) async {
        final rig = await openRig(tester, kept: kept, advert: true, setUp: (r) => r.advertUnanswered = true);
        await openMyRadio(tester, rig);
        await tester.tap(button);
        await tester.pump();
        await comeBack(tester, rig, List.filled(32, 7));
        expect(find.byKey(const Key('told-all')), findsNothing);
        expect(tester.widget<OutlinedButton>(button).enabled, isTrue);
      });

      testWidgets('an unforeseen error: the button works again and it does not say "Done"', (tester) async {
        final rig = await openRig(tester, kept: kept);
        await showSettings(tester, rig, hello: BrokenHello());
        expect(await tapWithErrors(tester, button), [isStateError]);
        expect(tester.widget<OutlinedButton>(button).enabled, isTrue);
        expect(words(tester, 'told-all'), startsWith('The radio did not answer.'));
      });

      testWidgets('not offered when the build does not allow it', (tester) async {
        final off = await openRig(tester, kept: kept);
        await openMyRadio(tester, off);
        expect(button, findsNothing);
      });
    });

    group('"Tell people nearby I am here" on the top page', () {
      const cmdSelfAdvert = 7;
      final button = find.widgetWithText(OutlinedButton, 'Tell people nearby I am here');

      testWidgets('it stands there with a radio connected, says what MeshCore calls it, and sends nothing before a tap', (tester) async {
        final rig = await openRig(tester, kept: kept, advert: true);
        await openMyRadio(tester, rig);
        expect(button, findsOneWidget);
        expect(words(tester, 'tell-nearby-what'), contains('MeshCore calls this an advert'));
        expect(tester.getTopLeft(button).dy, lessThan(tester.getTopLeft(find.byKey(const Key('settings-radio'))).dy));
        expect(rig.count(cmdSelfAdvert), 0);
      });

      testWidgets('each tap sends one with no hop and says so, with no waiting time', (tester) async {
        final rig = await openRig(tester, kept: kept, advert: true);
        await openMyRadio(tester, rig);
        await tapKey(tester, 'tell-nearby');
        expect(rig.sent.where((f) => f[0] == cmdSelfAdvert), [
          [cmdSelfAdvert, 0],
        ]);
        expect(words(tester, 'told'), startsWith('Done. Your radio has said your name'));
        expect(find.byKey(const Key('tell-nearby-what')), findsNothing, reason: 'the outcome takes its place');
        await tapKey(tester, 'tell-nearby');
        expect(rig.count(cmdSelfAdvert), 2);
        expect(words(tester, 'told'), startsWith('Done.'));
      });

      testWidgets('a radio that refuses: the fault in the warning colour, and the next tap may try at once', (tester) async {
        late SetupRadio radio;
        final rig = await openRig(tester, kept: kept, advert: true, setUp: (r) => radio = r..refuseAdvert = true);
        await openMyRadio(tester, rig);
        await tapKey(tester, 'tell-nearby');
        expect(words(tester, 'told'), 'The radio said no, so your name did not go out. If it says no every time, its software may need an update.');
        expect(tester.widget<Text>(find.descendant(of: find.byKey(const Key('told')), matching: find.byType(Text))).style!.color, StafettColors.light.warning);
        radio.refuseAdvert = false;
        await tapKey(tester, 'tell-nearby');
        expect(words(tester, 'told'), startsWith('Done.'));
      });

      testWidgets('an unforeseen error: the button works again and it does not say "Done"', (tester) async {
        final rig = await openRig(tester, kept: kept);
        await showSettings(tester, rig, hello: BrokenHello());
        expect(await tapWithErrors(tester, button), [isStateError]);
        expect(tester.widget<OutlinedButton>(button).enabled, isTrue);
        expect(words(tester, 'told'), startsWith('The radio did not answer.'));
      });

      testWidgets('not offered when the build does not allow it, or while the radio is disconnected', (tester) async {
        final off = await openRig(tester, kept: kept);
        await openMyRadio(tester, off);
        expect(button, findsNothing);
        await tester.pumpWidget(const SizedBox());
        final rig = await openRig(tester, kept: kept, advert: true);
        await openMyRadio(tester, rig);
        expect(button, findsOneWidget);
        await openRadio(tester);
        await tapKey(tester, 'disconnect');
        await back(tester);
        expect(button, findsNothing);
      });

      testWidgets('at the largest text it is whole and inside the screen', (tester) async {
        final rig = await openRig(tester, kept: kept, advert: true);
        await openMyRadio(tester, rig, textScale: 2);
        expect(tester.takeException(), isNull);
        final around = tester.getRect(button);
        final said = tester.getRect(find.text('Tell people nearby I am here'));
        expect(said.height, greaterThan(2 * 40), reason: 'two lines at this size');
        expect(said.top - around.top, greaterThanOrEqualTo(Space.s), reason: 'the words stay off the outline');
        expect(around.bottom - said.bottom, greaterThanOrEqualTo(Space.s));
        expect(tester.widget<Text>(find.text('Tell people nearby I am here')).textAlign, TextAlign.center);
        for (final key in ['tell-nearby', 'tell-nearby-what']) {
          final box = tester.getRect(find.byKey(Key(key)));
          expect(box.left, greaterThanOrEqualTo(0), reason: key);
          expect(box.right, lessThanOrEqualTo(390), reason: key);
        }
      });
    });

    testWidgets('"Connect" can be tapped after a "Disconnect" that the phone could not save', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await showSettings(
        tester,
        rig,
        onDisconnect: () async {
          await rig.app.disconnect();
          throw StateError('the phone is full');
        },
      );
      await openRadio(tester);
      // The start is over: the tap has a zone of its own, and what it waits for must not end in another.
      await settle(tester);
      expect(await tapWithErrors(tester, find.byKey(const Key('disconnect'))), [isStateError]);
      expect(rig.link.state, LinkState.off);
      expect(tester.widget<FilledButton>(find.byKey(const Key('connect'))).enabled, isTrue);
    });

    testWidgets('"Forget this radio" disconnects, forgets it and opens the pairing in place of Settings and its page', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await rig.store.markStepsShown();
      await openMyRadio(tester, rig);
      await openRadio(tester);
      await press(tester, 'Use another radio');
      await press(tester, 'Forget this radio');
      await tester.pump(const Duration(seconds: 1));
      expect(rig.link.hasRadio, isFalse);
      expect(rig.link.state, LinkState.off);
      expect(rig.box.calls, contains('disconnect'));
      expect(await rig.store.loadKeptRadio(), isNull);
      expect(await rig.store.loadOwnName(), isNull, reason: 'its name is forgotten with it');
      expect(find.byType(MyRadioScreen), findsNothing);
      expect(find.byKey(const Key('page-radio')), findsNothing);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(find.text('Looking for your radio'), findsOneWidget);
      // A radio is picked there, and it is the app's radio from then on.
      seeTwo(rig);
      await settle(tester);
      await press(tester, boxName);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(find.byType(MyRadioScreen), findsNothing);
      expect(find.byKey(const Key('page-radio')), findsNothing, reason: 'not left under the pairing either');
      expect(statusLine(tester), 'Connected');
      expect(await rig.store.loadKeptRadio(), kept);
    });

    testWidgets('a message the radio was just handing over is stored when it is forgotten', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio.rest.slots = {0: channelFrame(0, 'Public', secret: publicSecret)};
      await openMyRadio(tester, rig);
      await openRadio(tester);
      await press(tester, 'Use another radio');
      rig.radio.rest.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      rig.box.notify([0x83]);
      await settle(tester);
      await press(tester, 'Forget this radio');
      expect(rig.link.hasRadio, isTrue, reason: 'the answer is on its way');
      rig.box.notify(channelMessageFrame(channel: 0, text: 'Bo: sist', time: 1700000300));
      await settle(tester);
      expect(rig.link.hasRadio, isFalse);
      final chat = (await tester.runAsync(() => rig.store.conversations()))!.single;
      expect([for (final m in (await tester.runAsync(() => rig.store.messages(chat.id)))!) m.text], ['sist']);
    });

    testWidgets('Settings left while the radio is being forgotten: the list stays under the pairing', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
      await press(tester, 'Use another radio');
      rig.radio.rest.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      rig.box.notify([0x83]);
      await settle(tester);
      await press(tester, 'Forget this radio');
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.popUntil((route) => route.isFirst);
      await closed(tester);
      rig.box.notify([respCodeNoMoreMessages]);
      await settle(tester);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(navigator.canPop(), isTrue, reason: 'the list is under it');
      await tester.pageBack();
      await closed(tester);
      expect(find.text('Connect your radio'), findsOneWidget);
    });

    testWidgets('a setup begun from the list while the forgotten radio still closes is not closed', (tester) async {
      final rig = await openRig(tester, kept: kept);
      final slow = SlowToClose();
      await openMyRadio(tester, rig);
      await openRadio(tester);
      await press(tester, 'Use another radio');
      await tester.runAsync(() async {
        await rig.link.choose(slow);
        await slow.open();
      });
      await settle(tester);
      await press(tester, 'Forget this radio');
      tester.state<NavigatorState>(find.byType(Navigator).first).popUntil((route) => route.isFirst);
      await closed(tester);
      await press(tester, 'Connect your radio');
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      slow.gone.complete();
      await settle(tester);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsOneWidget);
    });

    testWidgets('the pairing left without a radio: there is none, and nothing is tried', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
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

    testWidgets('a name being written stays over a dropped link, and is not written to another radio', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
      await tapProfile(tester);
      await tester.enterText(find.byKey(const Key('name')), 'Karin');
      await comeBack(tester, rig, rig.radio.key);
      expect(tester.widget<TextField>(find.byKey(const Key('name'))).controller!.text, 'Karin');
      await comeBack(tester, rig, List.filled(32, 7));
      expect(find.byKey(const Key('name')), findsNothing);
      expect(rig.radio.name, 'Ida Lund');
    });

    testWidgets('a new name is remembered too', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openRadio(tester);
      await tapProfile(tester);
      await tester.enterText(find.byKey(const Key('name')), 'Karin');
      await tester.pump();
      await press(tester, 'Save the name');
      expect(await rig.store.loadOwnName(), 'Karin');
    });

    testWidgets('out of reach: its remembered name, the state, what to do and "Search for radios" on the top page, and no "Advanced"', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      expect(find.byType(MyRadioScreen), findsOneWidget);
      expect(words(tester, 'radio-name'), boxName);
      expect(words(tester, 'link'), 'Radio out of reach. Trying again.');
      expect(words(tester, 'link-todo'), 'Switch it on and hold it near your phone.');
      expect(find.widgetWithText(OutlinedButton, 'Search for radios'), findsOneWidget, reason: 'the way back to a radio is on the first page');
      for (final gone in ['radios-nearby', 'settings-advanced']) {
        expect(find.byKey(Key(gone)), findsNothing, reason: gone);
      }
      for (final there in ['settings-radio', 'settings-app', 'about-app']) {
        expect(find.byKey(Key(there)), findsOneWidget, reason: there);
      }
      expect(tester.getTopLeft(find.byKey(const Key('search'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('settings-radio'))).dy));
      expect(tester.getTopLeft(find.byKey(const Key('version'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('about-app'))).dy), reason: 'the version stays last');
      await openRadio(tester);
      expect(find.text('About this radio'), findsNothing, reason: 'a radio that is away has none');
      for (final gone in ['about-model', 'about-firmware', 'about-link', 'about-settings', 'edit-name', 'radio-region', 'cc-start']) {
        expect(find.byKey(Key(gone)), findsNothing, reason: gone);
      }
      expect(find.text('The name others see.\nTap to change it.'), findsNothing);
      await tapProfile(tester);
      expect(find.byKey(const Key('name')), findsNothing, reason: 'the name is the radio\'s to keep');
      expect(find.text('Use another radio'), findsOneWidget);
      expect(find.text('Search for radios'), findsOneWidget, reason: 'on the Radio page too');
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

    testWidgets('"Search for radios" on the Radio page closes the page and Settings, and opens the pairing', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      await openRadio(tester);
      await press(tester, 'Search for radios');
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(find.byType(MyRadioScreen), findsNothing);
      expect(find.byKey(const Key('page-radio')), findsNothing);
      await tester.pageBack();
      await closed(tester);
      expect(find.byKey(const Key('page-radio')), findsNothing, reason: 'not left under the pairing');
      expect(find.byType(MyRadioScreen), findsNothing, reason: 'nor Settings: back from the pairing is the chat list');
      expect(find.byKey(const Key('status-line')), findsOneWidget);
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
      await openRadio(tester);
      rig.box.connectError = null;
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 1)));
      await settle(tester);
      expect(words(tester, 'radio-name'), 'Ida Lund', reason: 'the open page fills in');
      expect(find.text('About this radio'), findsOneWidget);
      await back(tester);
      expect(words(tester, 'radio-name'), 'Ida Lund');
      expect(words(tester, 'link'), 'Connected to Heltec V3.');
      expect(find.text('Search for radios'), findsNothing);
      expect(find.byKey(const Key('settings-advanced')), findsOneWidget);
    });
  });

  group('the App page', () {
    testWidgets('the contacts on the radio, of how many, and when Stafett tidies', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio.rest.contacts = [contactFrame(seed: 1, name: hill), contactFrame(seed: 40, name: lake)];
      await openMyRadio(tester, rig);
      await openApp(tester);
      expect(words(tester, 'contacts'), 'People and relays your radio remembers: 2 of 350');
      expect(
        find.text('When the list is 80 % full, Stafett removes the oldest ones you never wrote to. Relays go first.'),
        findsOneWidget,
      );
      expect(find.textContaining('epeater'), findsNWidgets(2), reason: 'on this page only the switch for the Repeaters tab says it');
      expect(find.textContaining('ontacts'), findsNothing);
    });

    testWidgets('"Auto-add groups": on at first, a tap turns it off and keeps that, the sentence says what it means (NEWCOMER-APP-40, NEWCOMER-APP-47)', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openApp(tester);
      expect(find.text('Lists'), findsOneWidget);
      expect(find.byKey(const Key('auto-channels-on')), findsOneWidget);
      expect(words(tester, 'auto-channels-what'), 'Every group on your radio is in Groups.');
      await tapKey(tester, 'auto-channels-switch');
      expect(find.byKey(const Key('auto-channels-off')), findsOneWidget);
      expect(words(tester, 'auto-channels-what'), 'Groups lists only the groups you have opened or written in.');
      expect(rig.app.autoAddChannels, isFalse);
      expect(await tester.runAsync(() => rig.store.setting(AppState.autoChannelsKey)), 'off');
    });

    testWidgets('"Show repeaters": off at first, says where an owner checks their repeater, a tap turns it on and keeps that (NEWCOMER-APP-51, NEWCOMER-APP-59)', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openApp(tester);
      expect(find.byKey(const Key('repeaters-tab-off')), findsOneWidget);
      expect(find.text('Show repeaters'), findsOneWidget);
      expect(
        words(tester, 'repeaters-tab-what'),
        'Adds a Repeaters tab, for anyone who looks after a repeater of their own. There you log in to your repeater and check its settings.',
      );
      await tapKey(tester, 'repeaters-tab-switch');
      expect(find.byKey(const Key('repeaters-tab-on')), findsOneWidget);
      expect(rig.app.showsRepeaters, isTrue);
      expect(await tester.runAsync(() => rig.store.setting(AppState.repeatersTabKey)), 'on');
    });

    testWidgets('"Auto-add people" is gone: People lists everyone the radio knows (NEWCOMER-APP-49)', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openApp(tester);
      expect(find.byKey(const Key('auto-channels-switch')), findsOneWidget);
      expect(find.byKey(const Key('auto-contacts-switch')), findsNothing);
      expect(find.text('Auto-add people'), findsNothing);
    });

    testWidgets('a radio that is away: the lists, but no count of the radio\'s list', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      await openMyRadio(tester, rig);
      await openApp(tester);
      expect(find.byKey(const Key('repeaters-tab-switch')), findsOneWidget);
      expect(find.byKey(const Key('contacts')), findsNothing);
    });
  });

  group('the Advanced page', () {
    bool chosen(WidgetTester tester, String key) =>
        find.descendant(of: find.byKey(Key(key)), matching: find.text('Chosen')).evaluate().isNotEmpty;

    List<String> chosenOf(WidgetTester tester) => [
      for (final key in ['region-automatic', 'region-none', 'region-radio', 'region-named'])
        if (chosen(tester, key)) key,
    ];

    String? pill(WidgetTester tester, String key) {
      final found = find.byKey(Key('$key-pill'));
      return found.evaluate().isEmpty ? null : words(tester, '$key-pill');
    }

    testWidgets('the region, the public address and what the page is for; contacts and lists are on the App page', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(find.text('For the next step, when you want more control.'), findsOneWidget);
      for (final part in ['Region', 'Your radio\'s public address']) {
        expect(find.text(part), findsOneWidget);
      }
      expect(
        find.text('In one area, the relays share a name, the region. A message marked with it stays in that area.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('contacts')), findsNothing);
      expect(find.byKey(const Key('repeaters-tab-switch')), findsNothing);
      expect(find.byType(TextButton), findsNothing, reason: 'an app, not a web page: no underlined words to tap');
      expect(find.widgetWithText(OutlinedButton, 'Copy the address'), findsOneWidget);
    });

    testWidgets('each choice says in a pill what it gives now (NEWCOMER-APP-60)', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(pill(tester, 'region-automatic'), 'se', reason: 'the country\'s, with no relay heard');
      expect(pill(tester, 'region-none'), 'none');
      expect(pill(tester, 'region-radio'), isNull, reason: 'a stock radio has no region of its own');
      expect(pill(tester, 'region-named'), 'your name', reason: 'nothing typed');
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(pill(tester, 'region-automatic'), 'se-xxx');
      await tester.enterText(find.byKey(const Key('region-name')), ' #SE-Abc ');
      await tester.pump();
      expect(pill(tester, 'region-named'), 'se-abc', reason: 'in the radio\'s form');
      await tester.enterText(find.byKey(const Key('region-name')), 'Se abc!');
      await tester.pump();
      expect(pill(tester, 'region-named'), 'your name', reason: 'not a region\'s name');
      await tapKey(tester, 'region-none');
      expect(chosenOf(tester), ['region-none']);
      expect(pill(tester, 'region-automatic'), 'se-xxx', reason: 'what "Decide for me" would give, chosen or not');
      expect(pill(tester, 'region-none'), 'none');
    });

    testWidgets('on a radio that learns, "Let the radio decide" says the radio\'s own region', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio
        ..learns = true
        ..learning = true;
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      await tapKey(tester, 'region-radio');
      expect(words(tester, 'region-in-use'), 'The radio decides: se, heard from the relays nearby.');
      expect(pill(tester, 'region-radio'), 'se');
      rig.radio.scope = 'se-xxx';
      await tester.runAsync(() async => rig.timers.elapse(const Duration(minutes: 10)));
      await settle(tester);
      expect(words(tester, 'region-in-use'), 'The radio decides: se-xxx, heard from the relays nearby.');
      expect(pill(tester, 'region-radio'), 'se-xxx');
    });

    testWidgets('the region in use and why: the country\'s, then heard from the relays nearby', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-in-use'), 'In use now: se, the usual one in this country.');
      expect(chosenOf(tester), ['region-automatic']);
      await hearRegion(tester, rig, 'se-xxx', repeater: 1);
      expect(words(tester, 'region-in-use'), 'In use now: se-xxx, heard from the relays nearby.');
      expect(chosenOf(tester), ['region-automatic']);
      for (final what in [strings.regionAutomaticWhat, strings.regionNoneWhat, strings.regionRadioCannot, strings.regionNamedWhat]) {
        expect(find.text(what), findsOneWidget);
      }
    });

    testWidgets('no country and nothing heard: no region', (tester) async {
      final rig = await openRig(tester, kept: kept, country: null);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      expect(words(tester, 'region-in-use'), 'In use now: none. No relay nearby has said one.');
      expect(pill(tester, 'region-automatic'), 'none');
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
      await back(tester);
      await openRadio(tester);
      expect(words(tester, 'radio-region'), 'In use now: se-xxx, chosen by you. Change it under Advanced.');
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
      expect(pill(tester, 'region-named'), 'se-xxx');
      expect(pill(tester, 'region-automatic'), 'se', reason: 'what "Decide for me" would give, not the name chosen');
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
      expect(words(tester, 'region-in-use'), 'The radio decides: se, heard from the relays nearby.');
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
      // The commands of the start come first, else one of them is taken for the tap's.
      await settle(tester);
      final sent = rig.sent.length;
      await tapKey(tester, 'region-radio');
      expect(rig.sent.skip(sent).where((f) => f[0] != cmdNextMessage), isEmpty);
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

      testWidgets('shown only while the radio\'s own learning is in use, as a button after the choices', (tester) async {
        final rig = await learningRig(tester);
        expect(find.byKey(const Key('ask-radios')), findsOneWidget, reason: '"Decide for me" on a radio that learns');
        expect(find.widgetWithText(OutlinedButton, 'Ask the relays now'), findsOneWidget);
        expect(tester.getTopLeft(find.byKey(const Key('ask-radios'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('region-named'))).dy));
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
        expect(enabled(tester, 'Ask the relays now'), isFalse);
        // The radio hears an answer; the app asks it again 30 seconds after the tap.
        rig.radio.scope = 'se-xxx';
        await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 30)));
        await settle(tester);
        expect(words(tester, 'region-in-use'), 'The radio decides: se-xxx, heard from the relays nearby.');
        await tester.pump(const Duration(seconds: 59));
        expect(enabled(tester, 'Ask the relays now'), isFalse);
        await tester.pump(const Duration(seconds: 1));
        expect(enabled(tester, 'Ask the relays now'), isTrue);
        expect(rig.count(cmdSetScope), sets + 1, reason: 'nothing more is sent');
      });

      testWidgets('what the last tap gave is not told about another radio', (tester) async {
        final rig = await learningRig(tester);
        await tester.tap(find.byKey(const Key('ask-radios')));
        await settle(tester);
        await comeBack(tester, rig, rig.radio.key);
        expect(words(tester, 'ask-note'), startsWith('Asked.'));
        await comeBack(tester, rig, List.filled(32, 7));
        expect(find.byKey(const Key('ask-radios')), findsOneWidget);
        expect(find.byKey(const Key('ask-note')), findsNothing);
      });

      testWidgets('a radio that turns out not to learn: the button goes, and nothing untrue is said', (tester) async {
        final rig = await learningRig(tester);
        rig.radio.silentGetScope = true;
        await comeBack(tester, rig, List.filled(32, 7));
        rig.radio
          ..silentGetScope = false
          ..learns = false
          ..learning = false;
        await tester.tap(find.byKey(const Key('ask-radios')));
        await settle(tester);
        // The first question runs out, the session is quiet for a moment, and the tap's own is sent.
        for (var i = 0; i < 3; i++) {
          await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 11)));
          await settle(tester);
        }
        expect(find.byKey(const Key('ask-radios')), findsNothing);
        expect(find.textContaining('not connected'), findsNothing);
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
      await comeBack(tester, rig, List.filled(32, 7));
      expect(find.byKey(const Key('public-key')), findsOneWidget);
      expect(find.byKey(const Key('key-copied')), findsNothing, reason: 'the clipboard holds the other radio\'s');
    });

    testWidgets('the radio goes away while the page is open: the page says so, and holds nothing of the radio\'s', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openAdvanced(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      rig.box.drop(19);
      await settle(tester);
      expect(words(tester, 'link'), 'Radio out of reach. Trying again.');
      expect(find.byKey(const Key('public-key')), findsNothing);
      expect(find.byKey(const Key('region-automatic')), findsNothing);
    });
  });

  test('the model loses a last screen type, and nothing else', () {
    for (final (said, shown) in [
      ('Heltec V4 R8 OLED', 'Heltec V4 R8'),
      ('Heltec V4.3 TFT', 'Heltec V4.3'),
      ('Heltec V3', 'Heltec V3'),
      // Only as a word of its own, last, in the firmware's own capitals, and never the whole name.
      ('OLED Board 2', 'OLED Board 2'),
      ('Board OLED 2', 'Board OLED 2'),
      ('XOLED', 'XOLED'),
      ('Heltec V4 TFT OLED', 'Heltec V4 TFT'),
      ('Radio oled', 'Radio oled'),
      ('OLED', 'OLED'),
      ('', ''),
    ]) {
      expect(modelWithoutScreen(said), shown, reason: said);
    }
  });

  testWidgets('a radio that says OLED: not in "Connected to", whole under "About this radio"', (tester) async {
    final rig = await openRig(tester, kept: kept, setUp: (radio) => radio.model = 'Heltec V4 R8 OLED');
    await openMyRadio(tester, rig);
    expect(words(tester, 'link'), 'Connected to Heltec V4 R8.');
    await openRadio(tester);
    expect(words(tester, 'link'), 'Connected to Heltec V4 R8.');
    expect(words(tester, 'about-model'), 'Heltec V4 R8 OLED');
  });

  group('the radio\'s battery', () {
    testWidgets('is on the card in words, and in volts under "About this radio"', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      expect(words(tester, 'radio-battery'), 'Battery: good');
      await openRadio(tester);
      expect(words(tester, 'about-battery'), '3.92 V');
    });

    testWidgets('of the one that takes over is asked for at once, and the first one\'s is not shown meanwhile', (tester) async {
      final rig = await openRig(tester, kept: kept);
      final link = ScriptedLink(), other = app_state.Radio();
      final self = selfInfoFrame();
      self[4] = 0xB0;
      link.onSend = (f) => switch (f[0]) {
        cmdAppStart => [self],
        cmdGetBattery => const [],
        _ => other.answer(f),
      };
      await openMyRadio(tester, rig);
      expect(words(tester, 'radio-battery'), 'Battery: good');
      await rig.app.addRadio(link);
      await link.open();
      await settle(tester);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      rig.box.drop(19);
      await settle(tester);
      expect(find.byKey(const Key('radio-battery')), findsNothing, reason: 'the first radio\'s is not this one\'s');
      expect(link.sent.where((f) => f[0] == cmdGetBattery), hasLength(1));
      link.fromRadio([respBattery, 3420 & 0xff, 3420 >> 8, ...u32(120), ...u32(1400)]);
      await settle(tester);
      expect(words(tester, 'radio-battery'), 'Battery: nearly empty. Charge it soon.');
    });

    testWidgets('is asked for once a minute while the screen is open, and no more after it is closed', (tester) async {
      final rig = await openRig(tester, kept: kept);
      expect(rig.count(cmdGetBattery), 0, reason: 'nobody is looking at it');
      await openMyRadio(tester, rig);
      expect(rig.count(cmdGetBattery), 1);
      rig.radio.battery = 3420;
      await tester.pump(const Duration(minutes: 1));
      await settle(tester);
      expect(rig.count(cmdGetBattery), 2);
      expect(words(tester, 'radio-battery'), 'Battery: nearly empty. Charge it soon.');
      await tester.pageBack();
      await settle(tester);
      await tester.pump(const Duration(minutes: 3));
      expect(rig.count(cmdGetBattery), 2);
    });

    for (final (what, millivolts) in [('measures none', 0), ('refuses the question', null)]) {
      testWidgets('of a radio that $what is not mentioned', (tester) async {
        final rig = await openRig(tester, kept: kept);
        rig.radio.battery = millivolts;
        await openMyRadio(tester, rig);
        expect(find.byKey(const Key('radio-battery')), findsNothing);
        await openRadio(tester);
        expect(find.byKey(const Key('about-battery')), findsNothing);
      });
    }

    testWidgets('at a voltage no battery has gives the volts and no words', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio.battery = 5010;
      await openMyRadio(tester, rig);
      expect(find.byKey(const Key('radio-battery')), findsNothing);
      await openRadio(tester);
      expect(words(tester, 'about-battery'), '5.01 V');
    });

    // The person may leave the page between the question and the answer. The page is gone then, and
    // drawing on it would be an error, which this kind of test reports by itself.
    testWidgets('an answer that comes after the screen was closed is let go of', (tester) async {
      final rig = await openRig(tester, kept: kept);
      rig.radio.batteryWaits = true;
      await openMyRadio(tester, rig);
      expect(rig.count(cmdGetBattery), 1);
      expect(find.byKey(const Key('radio-battery')), findsNothing, reason: 'nothing is said before the answer');
      await tester.pageBack();
      await settle(tester);
      await tester.pump(const Duration(seconds: 1)); // the page slides away before it is gone
      expect(find.byKey(const Key('profile')), findsNothing, reason: 'the page is closed');
      rig.box.notify([respBattery, 0x50, 0x0F]);
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one answer that fails leaves the last one standing; a radio out of reach takes it away', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      rig.radio.battery = null;
      await tester.pump(const Duration(minutes: 1));
      await settle(tester);
      expect(words(tester, 'radio-battery'), 'Battery: good');
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      rig.box.drop(19);
      await settle(tester);
      expect(find.byKey(const Key('radio-battery')), findsNothing);
      // Back again: it is asked at once, not at the end of the old minute, and shows what it has now.
      rig.radio.battery = 3600;
      rig.box.connectError = null;
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 1)));
      await settle(tester);
      expect(words(tester, 'radio-battery'), 'Battery: low');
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

      /// To the end of the list, in jumps: a drag past the end would stretch the picture.
      Future<void> toEnd(WidgetTester tester) async {
        final position = listOf(tester);
        for (var i = 0; i < 4; i++) {
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
        }
      }

      testWidgets('the top page, connected, ${mode.name}', (tester) async {
        await heard(tester);
        await golden(tester, 'connected');
      });

      testWidgets('the Radio page, ${mode.name}', (tester) async {
        await heard(tester);
        await openRadio(tester);
        await golden(tester, 'radio');
      });

      testWidgets('the end of the Radio page: the check and "About this radio", ${mode.name}', (tester) async {
        await heard(tester);
        await openRadio(tester);
        await toEnd(tester);
        expect(find.text('About this radio'), findsOneWidget);
        await golden(tester, 'radio_about');
      });

      testWidgets('the App page, ${mode.name}', (tester) async {
        await heard(tester);
        await openApp(tester);
        await golden(tester, 'app');
      });

      testWidgets('the Advanced page with a learned region, ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        await golden(tester, 'advanced_learned');
      });

      testWidgets('the Advanced page, the radios just asked, ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        await toTop(tester, find.byKey(const Key('region-radio')));
        await tester.tap(find.byKey(const Key('ask-radios')));
        await settle(tester);
        expect(enabled(tester, 'Ask the relays now'), isFalse);
        // The button's colour turns to the resting one over a moment.
        await tester.pump(const Duration(seconds: 1));
        await golden(tester, 'advanced_asked');
      });

      testWidgets('a region name that is not one, ${mode.name}', (tester) async {
        await heard(tester);
        await openAdvanced(tester);
        // The list builds its rows as they come near: first to the part's start, then to the row.
        await toTop(tester, find.byKey(const Key('region-pick')));
        await toTop(tester, find.byKey(const Key('region-radio')));
        await tester.enterText(find.byKey(const Key('region-name')), 'Se xxx!');
        await tester.pump();
        await toTop(tester, find.byKey(const Key('region-radio')));
        await golden(tester, 'region_invalid');
      });

      testWidgets('the name open for a change, with little room left, ${mode.name}', (tester) async {
        await heard(tester);
        await openRadio(tester);
        await toTop(tester, find.text('Your name'));
        await tapProfile(tester);
        await tester.enterText(find.byKey(const Key('name')), 'Ida Lund up at the northern huts');
        await tester.pump();
        await golden(tester, 'rename');
      });

      testWidgets('a radio set for another area, ${mode.name}', (tester) async {
        final rig = await openRig(tester, kept: kept);
        rig.radio
          ..frequencyKhz = 910525
          ..spreadingFactor = 7
          ..codingRate = 5;
        await openMyRadio(tester, rig, mode: mode, tall: false);
        await golden(tester, 'other_area');
      });

      testWidgets('"Use another radio" pressed, ${mode.name}', (tester) async {
        await heard(tester);
        await openRadio(tester);
        await press(tester, 'Use another radio');
        await golden(tester, 'forget');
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

  testWidgets('an alarm that is tried is shown also when the radio that came back sends no alarms', (tester) async {
    final rig = await openRig(
      tester,
      kept: kept,
      setUp: (radio) => radio.rest
        ..version = 'v1.19.0-lou-22'
        ..console = {'lou': 'lou=1 chip=nrf52 has=power power=off held=- region=learning lowbatt=0', 'power': 'profile=off idle=0 rx=off'},
    );
    await openMyRadio(tester, rig);
    for (var i = 0; i < 5 && rig.app.louSettings == null; i++) {
      await settle(tester);
    }
    expect(rig.app.louSettings, isNotNull);
    await openRadio(tester);
    unawaited(rig.app.alarm.send());
    await settle(tester);
    expect(words(tester, 'alarm-said'), contains('Stafett tries again'));
    await tapKey(tester, 'alarm-stop');
    expect(find.byKey(const Key('alarm-said')), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  for (final toAlarm in [true, false]) {
    testWidgets('opened by the alarm\'s notification ($toAlarm), "Radio" says that it was given up, first and at the control', (tester) async {
      final rig = await openRig(
        tester,
        kept: kept,
        setUp: (radio) => radio.rest
          ..version = 'v1.19.0-lou-25'
          ..console = {
            'lou': 'lou=1 chip=nrf52 has=power,sos power=off held=- region=learning lowbatt=0',
            'power': 'profile=off idle=0 rx=off',
            'sos': 'Error, not sent',
          },
      );
      await showSettings(tester, rig, toAlarm: toAlarm);
      for (var i = 0; i < 5 && rig.app.louSettings == null; i++) {
        await settle(tester);
      }
      if (!toAlarm) await openRadio(tester);
      expect(find.byKey(const Key('page-radio')), findsOneWidget);
      final said = find.byKey(const Key('alarm-said')), name = find.text(strings.yourName);
      /// How many times the state is said over the name, and under it, where the control is.
      Future<(int, int)> places(AlarmState state) async {
        await settle(tester);
        expect(rig.app.alarm.state, state);
        final line = tester.getTopLeft(name).dy;
        final at = [for (final element in said.evaluate()) tester.getTopLeft(find.byElementPredicate((e) => e == element)).dy];
        return (at.where((y) => y < line).length, at.where((y) => y > line).length);
      }

      // The start is over: what it still waits for ends outside the test's clock.
      await settle(tester);
      unawaited(rig.app.alarm.send());
      expect(await places(AlarmState.waiting), (0, 1), reason: 'one that is tried is said where it is held');
      await tester.pump(const Duration(minutes: 11));
      expect(await places(AlarmState.gaveUp), (toAlarm ? 1 : 0, 1));
      rig.app.alarm.cancel();
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('an alarm the radio did not take is still shown, and can be stopped, when the radio is away', (tester) async {
    final rig = await openRig(tester, kept: kept);
    await openMyRadio(tester, rig);
    await openRadio(tester);
    expect(find.byKey(const Key('alarm-said')), findsNothing);
    rig.box.drop(19);
    await settle(tester);
    unawaited(rig.app.alarm.send());
    await settle(tester);
    expect(words(tester, 'alarm-said'), contains('Stafett tries again'));
    await tapKey(tester, 'alarm-stop');
    expect(find.byKey(const Key('alarm-said')), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });
}
