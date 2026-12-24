import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/national_guidelines.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import '../app/app_update_test.dart' show FakeWeb;
import '../app/companion_guidelines_test.dart' show vectorRules;
import 'first_run_support.dart';
import 'my_radio_test.dart' show kept, openMyRadio, openRadio, words;
import 'support.dart';

/// Settings, Advanced, with the rule set online (or not) and the radio as [setUp] leaves it. The
/// app gives a radio in Sweden the country's region, `se`, which is in no county.
Future<Rig> openCheck(
  WidgetTester tester, {
  double textScale = 1,
  String country = 'SE',
  bool online = true,
  ThemeMode mode = ThemeMode.light,
  (double, double)? phoneAt,
  bool tall = true,
  void Function(SetupRadio radio)? setUp,
}) async {
  final rig = await openRig(tester, kept: kept, country: country, setUp: setUp);
  final web = FakeWeb();
  if (online) web.answers[nationalGuidelinesUri] = utf8.encode(jsonEncode(vectorRules));
  rig.app.guidelines = NationalGuidelines(web, store: rig.store);
  rig.app.phonePosition = () async => phoneAt;
  await openMyRadio(tester, rig, mode: mode, tall: tall, textScale: textScale);
  await openRadio(tester);
  await tester.scrollUntilVisible(find.byKey(const Key('companion-check')), 300, scrollable: list);
  await tester.pump();
  return rig;
}

final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;

Future<void> tapCheck(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump();
  await tester.tap(find.byKey(Key(key)));
  await settle(tester);
  await settle(tester);
}

Future<void> pickCounty(WidgetTester tester, String name) async {
  await tapCheck(tester, 'cc-county');
  await tester.tap(find.text(name).last);
  await settle(tester);
}

void main() {
  setUpAll(loadFonts);

  testWidgets('outside Sweden: no recommended settings yet, and nothing is fetched', (tester) async {
    await openCheck(tester, country: 'NO');
    expect(words(tester, 'cc-not-sweden'), 'There are recommended settings only for Sweden so far.');
    expect(find.byKey(const Key('cc-start')), findsNothing);
  });

  testWidgets('never fetched and offline: says so, and asks again at the next tap', (tester) async {
    await openCheck(tester, online: false);
    expect(find.text("Check my radio's settings"), findsOneWidget);
    expect(find.byKey(const Key('cc-problem')), findsNothing, reason: 'nothing until asked');
    await tapCheck(tester, 'cc-start');
    expect(words(tester, 'cc-problem'), 'Could not get the recommended settings. Try again when the phone is online.');
    expect(find.byKey(const Key('cc-radio')), findsNothing);
  });

  testWidgets('the rows with no county known: the name not judged, the region a fault with no Fix', (tester) async {
    await openCheck(tester);
    await tapCheck(tester, 'cc-start');
    expect(words(tester, 'cc-radio-value'), 'EU/UK (Narrow)');
    expect(words(tester, 'cc-radio-why'), 'Follows the recommended setting.');
    expect(words(tester, 'cc-tx-value'), '-2 dBm');
    expect(words(tester, 'cc-tx-why'), 'Follows the recommended setting.');
    expect(words(tester, 'cc-name-value'), 'Ida Lund');
    expect(words(tester, 'cc-name-why'), 'Not part of the recommended settings.');
    expect(words(tester, 'cc-scope-value'), 'se');
    expect(words(tester, 'cc-scope-why'),
        "Fault: this is not a county's region. Relays here may not pass your messages on. Pick your county to see which region.");
    expect(find.byKey(const Key('cc-scope-fix')), findsNothing);
    expect(words(tester, 'cc-county-from'), 'Stafett does not know your county. Pick it to check the region.');
  });

  testWidgets('with the phone\'s text set large, "Your county" stays whole, the menu under it', (tester) async {
    await openCheck(tester, textScale: 1.5);
    await tapCheck(tester, 'cc-start');
    expect(tester.takeException(), isNull);
    final label = tester.getRect(find.text('Your county'));
    expect(label.height, lessThan(60), reason: 'on one line');
    expect(tester.getRect(find.byKey(const Key('cc-county'))).top, greaterThanOrEqualTo(label.bottom));
  });

  testWidgets('at twice the text size the value goes under its label, and the county menu fits', (tester) async {
    await openCheck(tester, textScale: 2);
    await tapCheck(tester, 'cc-start');
    expect(tester.takeException(), isNull);
    final value = tester.getRect(find.byKey(const Key('cc-radio-value')));
    expect(value.top, greaterThanOrEqualTo(tester.getRect(find.text('Radio settings')).bottom));
    expect(value.height, lessThan(80), reason: '"EU/UK (Narrow)" on one line');
  });

  testWidgets('the county from the radio\'s position, else the phone\'s; the name still not judged', (tester) async {
    await openCheck(tester, setUp: (radio) => radio
      ..latitude = 57782614
      ..longitude = 14161900);
    await tapCheck(tester, 'cc-start');
    expect(words(tester, 'cc-county-from'), "From your radio's position.");
    expect(find.text('Jönköpings län'), findsOneWidget);
    expect(words(tester, 'cc-name-why'), 'Not part of the recommended settings.');
    expect(find.byKey(const Key('cc-name-fix')), findsNothing, reason: 'the name is the owner\'s');
    expect(words(tester, 'cc-scope-why'),
        "Fault: this is not a county's region. Relays here may not pass your messages on. Recommended: se\u2011jkp.");
  });

  testWidgets('the phone\'s position when the radio has none', (tester) async {
    await openCheck(tester, phoneAt: (57.78, 14.16));
    await tapCheck(tester, 'cc-start');
    expect(words(tester, 'cc-county-from'), "From the phone's position.");
    expect(find.text('Jönköpings län'), findsOneWidget);
  });

  testWidgets('the region: the county picked, Fix makes it the chosen region and reads it back', (tester) async {
    final rig = await openCheck(tester);
    await tapCheck(tester, 'cc-start');
    await pickCounty(tester, 'Jönköpings län');
    expect(words(tester, 'cc-county-from'), 'Picked by you.');
    expect(find.text('Fix makes it your chosen region under Region above.'), findsOneWidget);
    await tapCheck(tester, 'cc-scope-fix');
    expect(rig.radio.scope, 'se-jkp');
    expect(rig.app.scope.choice, const ScopeChoice('se-jkp', ScopeSource.chosen));
    expect(words(tester, 'cc-scope-value'), 'se\u2011jkp', reason: 'a region name is not broken at its hyphen');
    expect(words(tester, 'cc-scope-why'), 'Follows the recommended setting.');
    expect(words(tester, 'cc-scope-fixed'), 'Fixed. Read back from the radio.');
    expect(words(tester, 'cc-county-from'), "From your radio's region.");
  });

  testWidgets('the power above the limit: Fix sets the maximum and reads it back', (tester) async {
    final rig = await openCheck(tester, setUp: (radio) => radio.txPower = 30);
    await tapCheck(tester, 'cc-start');
    expect(words(tester, 'cc-tx-why'), 'Fault: above the legal limit. Recommended: 22 dBm.');
    await tapCheck(tester, 'cc-tx-fix');
    expect(rig.radio.txPower, 22);
    expect(rig.count(cmdSetTxPower), 1);
    expect(words(tester, 'cc-tx-value'), '22 dBm');
    expect(words(tester, 'cc-tx-fixed'), 'Fixed. Read back from the radio.');
  });

  testWidgets('a power the radio says OK to and keeps: not fixed, as read back', (tester) async {
    await openCheck(tester, setUp: (radio) => radio
      ..txPower = 30
      ..ignoreTx = true);
    await tapCheck(tester, 'cc-start');
    await tapCheck(tester, 'cc-tx-fix');
    expect(words(tester, 'cc-tx-notfixed'), 'Not fixed: the radio still reports 30 dBm.');
    expect(find.byKey(const Key('cc-tx-fixed')), findsNothing);
  });

  testWidgets('a power the radio refuses: it says so', (tester) async {
    await openCheck(tester, setUp: (radio) => radio
      ..txPower = 30
      ..refuseTx = true);
    await tapCheck(tester, 'cc-start');
    await tapCheck(tester, 'cc-tx-fix');
    expect(words(tester, 'cc-tx-failed'), 'The radio refused the change. Try again.');
  });

  testWidgets('radio settings of another preset: a fault, and Fix sets the national ones', (tester) async {
    final rig = await openCheck(tester, setUp: (radio) => radio.codingRate = 5);
    await tapCheck(tester, 'cc-start');
    expect(words(tester, 'cc-radio-why'), 'Fault: radios here use EU/UK (Narrow). On other settings your radio cannot hear them.');
    await tapCheck(tester, 'cc-radio-fix');
    expect(rig.radio.codingRate, 8);
    expect(rig.radio.clientRepeat, isTrue, reason: 'written back as the radio had it');
    expect(rig.sent.lastWhere((f) => f[0] == cmdSetRadio).length, 12);
    expect(words(tester, 'cc-radio-value'), 'EU/UK (Narrow)');
    expect(words(tester, 'cc-radio-fixed'), 'Fixed. Read back from the radio.');
  });

  testWidgets('the radio Fix leaves client repeat off when it was off', (tester) async {
    final rig = await openCheck(tester, setUp: (radio) => radio
      ..codingRate = 5
      ..clientRepeat = false);
    await tapCheck(tester, 'cc-start');
    await tapCheck(tester, 'cc-radio-fix');
    expect(rig.sent.lastWhere((f) => f[0] == cmdSetRadio).last, 0);
    expect(rig.radio.clientRepeat, isFalse);
  });

  for (final (what, setUp) in [
    ('a firmware too old to have a region', (SetupRadio radio) => radio.versionCode = 10),
    ('a firmware that refuses the region read', (SetupRadio radio) => radio.refuseGetScope = true),
  ]) {
    testWidgets('$what: the region not checked, with its line, and no Fix', (tester) async {
      final rig = await openCheck(tester, setUp: setUp);
      final asked = rig.count(cmdGetScope);
      await tapCheck(tester, 'cc-start');
      expect(rig.count(cmdGetScope), what.contains('old') ? asked : asked + 1, reason: 'an old firmware is not asked');
      expect(words(tester, 'cc-scope-value'), '');
      expect(words(tester, 'cc-scope-why'), 'Not checked: your radio does not say its region.');
      expect(find.byKey(const Key('cc-scope-fix')), findsNothing);
    });
  }

  testWidgets('offline after one check: the kept rule set is used', (tester) async {
    final rig = await openRig(tester, kept: kept);
    final web = FakeWeb()..answers[nationalGuidelinesUri] = utf8.encode(jsonEncode(vectorRules));
    await tester.runAsync(() => NationalGuidelines(web, store: rig.store).get());
    rig.app.guidelines = NationalGuidelines(FakeWeb(), store: rig.store);
    await openMyRadio(tester, rig);
    await openRadio(tester);
    await tapCheck(tester, 'cc-start');
    expect(words(tester, 'cc-radio-why'), 'Follows the recommended setting.');
  });

  group('how it looks', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('a fault with a Fix, advice, and the county from the radio, ${mode.name}', (tester) async {
        await openCheck(tester, mode: mode, tall: false, setUp: (radio) => radio
          ..txPower = 30
          ..latitude = 57782614
          ..longitude = 14161900);
        await tapCheck(tester, 'cc-start');
        // The check's title right under the top bar.
        final position = tester.state<ScrollableState>(list).position;
        for (var i = 0; i < 3; i++) {
          final offset = tester.getTopLeft(find.byKey(const Key('companion-check'))).dy - tester.getBottomLeft(find.byType(AppBar)).dy;
          position.jumpTo((position.pixels + offset).clamp(0, position.maxScrollExtent));
          await tester.pump();
        }
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/companion_check_${mode.name}.png'));
      });
    }
  });
}
