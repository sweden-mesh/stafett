import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/secrets.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import '../app/fake_repeater.dart';
import '../radio/support.dart';
import 'first_run_support.dart';
import 'my_radio_service_test.dart' show changed, kept, text;
import 'repeaters_tab_test.dart' show contact;
import 'support.dart';

/// A repeater's card and its owner's login (NEWCOMER-APP-27, mockups 03-05, 20).
class CardRig {
  CardRig(this.rig, this.far);

  final Rig rig;
  final FakeRepeater far;

  MemorySecrets get secrets => rig.app.secrets as MemorySecrets;
  String get name => adminPasswordName(contact(2, 'SE-JKG-Ängsmark'));
}

Future<CardRig> openCard(WidgetTester tester, {double textScale = 1, ThemeMode mode = ThemeMode.light, String? remembered, String name = 'SE-JKG-Ängsmark'}) async {
  final rig = (await tester.runAsync(() => Rig.open(kept: kept)))!;
  final now = noon.millisecondsSinceEpoch ~/ 1000;
  rig.radio.rest.contacts = [
    contactFrame(seed: 1, name: hill, lastAdvert: now - 60, lastModified: now - 60),
    contactFrame(seed: 2, name: 'SE-JKG-Ängsmark', type: 2, pathLength: 0, lastAdvert: 1717200000, lastModified: now - 720, lat: 57763100, lon: 14190200),
    contactFrame(seed: 3, name: 'Rabbitwalker BBS', type: 3, pathLength: 2, path: [2, 5], lastAdvert: now - 7200, lastModified: now - 7200),
    contactFrame(seed: 5, name: 'SE-JKP-LOUTEST', type: 2, pathLength: 0, lastAdvert: now - 3000, lastModified: now - 3000),
  ];
  final far = FakeRepeater(contact(2, 'x').publicKey, waiting: rig.radio.rest.waiting)
    ..console['ver'] = 'lou-23-rc (Build: 18 Dec 2026)'
    ..console['neighbors'] = '05060708:120:45\ne6b1e07c:18000:-36\n03040506:1860:-11';
  rig.radio.rest.before = far.answer;
  final card = CardRig(rig, far);
  if (remembered != null) card.secrets.kept[card.name] = remembered;
  await tester.runAsync(() => rig.app.setShowsRepeaters(true));
  await showShell(tester, rig, mode: mode, textScale: textScale);
  await tester.tap(find.byKey(const Key('tab-2')));
  await changed(tester);
  await tester.tap(find.byKey(Key('repeater-$name')));
  await changed(tester);
  return card;
}

Future<void> tapLogIn(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('log-in')));
  await changed(tester);
}

void main() {
  setUpAll(loadFonts);

  testWidgets('the card for everyone: kind and last heard, where it is, the way, the address, and why only its owner', (tester) async {
    await openCard(tester);
    expect(text(tester, 'card-name'), 'SE-JKG-Ängsmark');
    expect(text(tester, 'card-kind'), 'Repeater · last heard 12 min ago');
    expect(text(tester, 'card-where'), '57.7631, 14.1902');
    expect(text(tester, 'card-way'), 'Direct: your radio hears it');
    expect(text(tester, 'card-address'), '<02030405…1e1f2021>');
    expect(find.text('Log in as owner'), findsOneWidget);
    expect(find.textContaining('Only its owner can log in'), findsOneWidget);
  });

  testWidgets('a room\'s card: its label, no position, and the way as a list of names', (tester) async {
    await openCard(tester, name: 'Rabbitwalker BBS');
    expect(find.text('room'), findsOneWidget);
    expect(text(tester, 'card-where'), 'No position shared');
    expect(text(tester, 'card-way'), 'Through 2 relays');
    expect(find.descendant(of: find.byKey(const Key('way-list')), matching: find.text('SE-JKG-Ängsmark')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('way-list')), matching: find.text('SE-JKP-LOUTEST')), findsOneWidget);
    expect(find.textContaining('A room server keeps messages'), findsOneWidget);
  });

  testWidgets('log in with the password and Remember on: owner, and the password kept in secrets only', (tester) async {
    final card = await openCard(tester);
    await tapLogIn(tester);
    expect(find.text('Log in to SE-JKG-Ängsmark'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('login-password')), 'hemligt');
    await tester.pump();
    await tester.tap(find.byKey(const Key('login-button')));
    await changed(tester);
    expect(card.far.logins, ['', 'hemligt'], reason: 'the key first, then the password');
    expect(find.byKey(const Key('owner')), findsOneWidget);
    expect(card.secrets.kept[card.name], 'hemligt');
    final stored = await tester.runAsync(() => card.rig.store.setting(card.name));
    expect(stored, isNull, reason: 'never in the database');
  });

  testWidgets('with Remember off nothing is kept, and a wrong typed password says so and keeps the sheet', (tester) async {
    final card = await openCard(tester);
    await tapLogIn(tester);
    await tester.enterText(find.byKey(const Key('login-password')), 'fel');
    await tester.pump();
    await tester.tap(find.byKey(const Key('login-button')));
    await changed(tester);
    expect(find.byKey(const Key('login-wrong')), findsOneWidget);
    expect(card.secrets.kept, isEmpty);
    await tester.tap(find.byKey(const Key('login-remember')));
    await tester.enterText(find.byKey(const Key('login-password')), 'hemligt');
    await tester.pump();
    await tester.tap(find.byKey(const Key('login-button')));
    await changed(tester);
    expect(find.byKey(const Key('owner')), findsOneWidget);
    expect(card.secrets.kept, isEmpty);
  });

  testWidgets('with no password kept, a repeater that knows the phone\'s key lets it in with no sheet (NEWCOMER-APP-39)', (tester) async {
    final card = await openCard(tester);
    card.far.knowsMe = true;
    await tapLogIn(tester);
    expect(card.far.logins, ['']);
    expect(find.byKey(const Key('owner')), findsOneWidget);
    expect(find.byKey(const Key('login-password')), findsNothing);
    expect(card.secrets.kept, isEmpty, reason: 'nothing to remember');
  });

  testWidgets('with no password kept, a refused key opens the sheet that asks for the password (NEWCOMER-APP-39)', (tester) async {
    final card = await openCard(tester);
    await tapLogIn(tester);
    expect(card.far.logins, ['']);
    expect(find.byKey(const Key('owner')), findsNothing);
    expect(find.byKey(const Key('login-password')), findsOneWidget);
    expect(find.byKey(const Key('login-wrong-kept')), findsNothing, reason: 'no remembered password was refused');
    expect(find.byKey(const Key('login-wrong')), findsNothing);
  });

  testWidgets('a remembered password logs in at a tap, with no sheet', (tester) async {
    final card = await openCard(tester, remembered: 'hemligt');
    await tapLogIn(tester);
    expect(find.byKey(const Key('owner')), findsOneWidget);
    expect(card.far.logins, ['hemligt']);
    expect(find.byKey(const Key('login-password')), findsNothing);
  });

  testWidgets('a remembered password that is refused: the offer to forget it, which touches the phone only', (tester) async {
    final card = await openCard(tester, remembered: 'gammalt');
    await tapLogIn(tester);
    expect(find.byKey(const Key('login-wrong-kept')), findsOneWidget);
    expect(find.text('Forget it and type the new one'), findsOneWidget);
    await tester.tap(find.byKey(const Key('login-forget')));
    await changed(tester);
    expect(card.secrets.kept, isEmpty);
    expect(find.byKey(const Key('login-password')), findsOneWidget);
    expect(card.far.logins, ['gammalt'], reason: 'forgetting sends nothing');
  });

  testWidgets('no answer says so on the card', (tester) async {
    final card = await openCard(tester, remembered: 'hemligt');
    card.far.silent = true;
    await tapLogIn(tester);
    card.rig.timers.elapse(const Duration(seconds: 14));
    await changed(tester);
    expect(text(tester, 'card-note'), startsWith('No answer from the repeater.'));
    expect(find.text('Log in as owner'), findsOneWidget);
  });

  testWidgets('a link gone without its event: the login says the radio is out of reach, and so does the header (NEWCOMER-APP-33)', (tester) async {
    final card = await openCard(tester, remembered: 'hemligt');
    card.rig.box.writeError = const BleFailure(BleFailureKind.link, code: 8);
    await tapLogIn(tester);
    expect(text(tester, 'card-note'), 'The radio is out of reach. Try again when it is connected.');
    expect(card.rig.link.state, LinkState.off, reason: 'what the header shows: the card has none of its own');
    expect(card.rig.link.fault, LinkFault.outOfRange);
    expect(card.far.logins, isEmpty);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how the card looks, ${mode.name}', (tester) async {
      await openCard(tester, mode: mode);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_card_${mode.name}.png'));
    });
  }

  testWidgets('how the login and the refused remembered password look', (tester) async {
    await openCard(tester);
    await tapLogIn(tester);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_login_light.png'));
  });

  testWidgets('how the refused remembered password looks', (tester) async {
    await openCard(tester, remembered: 'gammalt');
    await tapLogIn(tester);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_login_wrong_light.png'));
  });

  testWidgets('how a room\'s card looks', (tester) async {
    await openCard(tester, name: 'Rabbitwalker BBS');
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_room_light.png'));
  });
}
