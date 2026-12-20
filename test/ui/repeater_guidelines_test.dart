import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_update.dart';
import 'package:stafett/src/app/national_guidelines.dart';
import 'package:stafett/src/radio/preset.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import 'my_radio_service_test.dart' show changed, text;
import 'repeater_card_test.dart';
import 'repeater_controls_test.dart' show keepSettings, tapVisible;
import 'repeater_status_test.dart' show openOwner;
import 'support.dart';

/// The rule set as meshcoresverige.se publishes it (scripts/node-rules.mjs, format 1), cut to what
/// the app reads.
final Map<String, Object?> ruleSet = {
  'format': 1,
  'generated': '2026-12-12T09:00:00.000Z',
  'source': 'https://meshcoresverige.se/data/node-rules.json',
  'national': {
    'radio': {'preset': 'EU/UK (Narrow)', 'freq': 869.618, 'bw': 62.5, 'sf': 8, 'cr': 8},
    'path_hash_mode': 2,
    'regions': ['*', 'eu', 'europe', 'se'],
    'default_region': 'se',
    'flood_max_unscoped': 16,
  },
  'checks': {
    'radio': {'differs': 'fault'},
    'path_hash_mode': {'0': 'fault', '1': 'advice'},
    'home_region': {'missing': 'fault', 'outside': 'fault'},
    'default_region': {'differs': 'advice'},
    'flood_max_unscoped': {'differs': 'advice'},
  },
  'never_checked': ['passwords', 'key', 'position', 'wifi', 'broker'],
  'counties': {},
};

/// A web reader with one file, and a count of what was asked of it.
class FakeWeb implements UpdateWeb {
  FakeWeb(this.files);

  final Map<Uri, List<int>> files;
  final List<Uri> asked = [];

  @override
  Future<List<int>?> read(Uri uri) async {
    asked.add(uri);
    return files[uri];
  }

  @override
  Future<bool> save(Uri uri, String path) async => false;
}

/// A repeater off the guidelines: route marks of 1 byte, no default region, 64 hops with no region.
Future<CardRig> openChecked(WidgetTester tester, {bool offline = false, ThemeMode mode = ThemeMode.light}) async {
  late FakeWeb web;
  final card = await openOwner(tester, mode: mode, before: (c) {
    web = FakeWeb(offline ? {} : {nationalGuidelinesUri: utf8.encode(jsonEncode(ruleSet))});
    c.rig.app.guidelines = NationalGuidelines(web);
    keepSettings(c);
    final plain = c.far.answerLine!;
    var mode = '0';
    var fallback = '<null>';
    var hops = '64';
    c.far.answerLine = (line) {
      switch (line) {
        case 'get path.hash.mode':
          return '> $mode';
        case 'region default':
          return ' default scope is $fallback';
        case 'get flood.max.unscoped':
          return '> $hops';
        case 'reboot':
        case 'advert':
          return 'OK';
      }
      if (line.startsWith('set path.hash.mode ')) {
        mode = line.substring(19);
        return 'OK';
      }
      if (line.startsWith('region default ')) return ' default scope is now ${fallback = line.substring(15)}';
      if (line.startsWith('set flood.max.unscoped ')) {
        hops = line.substring(23);
        return 'OK';
      }
      return plain(line);
    };
  });
  for (var round = 0; round < 30 && !card.far.lines.contains('get flood.max.unscoped'); round++) {
    await changed(tester);
  }
  await changed(tester);
  expect(web.asked, [nationalGuidelinesUri]);
  return card;
}

void main() {
  setUpAll(loadFonts);

  group('the check', () {
    final rules = Guidelines.parse(utf8.encode(jsonEncode(ruleSet)))!;

    test('the rule set is read: date, radio, national values', () {
      expect(rules.generated, DateTime.utc(2026, 12, 12, 9));
      expect(rules.radio, europeNarrow);
      expect(rules.pathHashMode, 2);
      expect(rules.defaultRegion, 'se');
      expect(rules.floodMaxUnscoped, 16);
      expect(Guidelines.parse(utf8.encode(jsonEncode({...ruleSet, 'format': 2}))), isNull, reason: 'a later format is not read as this one');
      expect(Guidelines.parse(utf8.encode('not json')), isNull);
    });

    test('weights come from the checks: mode 0 a fault, mode 1 advice, mode 2 follows', () {
      Weight? weight(int mode) => check(rules, RepeaterSettings(pathHashMode: mode)).single.weight;
      expect(weight(0), Weight.fault);
      expect(weight(1), Weight.advice);
      expect(weight(2), isNull);
    });

    test('fixes: the exact lines, restart for the route mark size only, none for the radio', () {
      final found = check(
        rules,
        const RepeaterSettings(
          pathHashMode: 0,
          hasDefaultRegion: true,
          floodMaxUnscoped: 64,
          radio: RadioParameters(frequencyKhz: 869525, bandwidthHz: 250000, spreadingFactor: 11, codingRate: 5),
        ),
      );
      expect(found.map((f) => f.setting), ['path_hash_mode', 'default_region', 'flood_max_unscoped', 'radio']);
      expect(found.map((f) => f.weight), [Weight.fault, Weight.advice, Weight.advice, Weight.fault]);
      expect(found[0].fix, ['set path.hash.mode 2']);
      expect(found[0].restart, isTrue);
      expect(found[1].fix, ['region default se', 'region save']);
      expect(found[2].fix, ['set flood.max.unscoped 16']);
      expect(found[3].fix, isEmpty);
      expect(found.where((f) => f.restart).length, 1);
    });

    test('fetched once a run, and again only after a miss', () async {
      final web = FakeWeb({});
      final guidelines = NationalGuidelines(web);
      expect(await guidelines.get(), isNull);
      web.files[nationalGuidelinesUri] = utf8.encode(jsonEncode(ruleSet));
      expect(await guidelines.get(), isNotNull);
      expect(await guidelines.get(), isNotNull);
      expect(web.asked.length, 2);
      expect(await NationalGuidelines(null).get(), isNull);
    });
  });

  testWidgets('the card counts faults and advice and marks each setting', (tester) async {
    await openChecked(tester);
    expect(text(tester, 'gl-count'), '1 fault, 2 advice');
    expect(text(tester, 'gl-path_hash_mode-mark'), 'Fault. National: 3 bytes');
    expect(text(tester, 'gl-default_region-mark'), 'Advice. National: se');
    expect(text(tester, 'gl-flood_max_unscoped-mark'), 'Advice. National: 16 hops');
    expect(text(tester, 'gl-radio-mark'), 'Follows the national guidelines');
    expect(find.text('Checked against the national guidelines from 12 Dec 2026 (meshcoresverige.se)'), findsOneWidget);
  });

  testWidgets('without the guidelines there is no check, and nothing more is asked', (tester) async {
    final card = await openChecked(tester, offline: true);
    expect(find.byKey(const Key('guidelines')), findsNothing);
    expect(card.far.lines, isNot(contains('get path.hash.mode')));
  });

  testWidgets('Fix shows the lines first; Cancel sends nothing, Send it sends them', (tester) async {
    final card = await openChecked(tester);
    final sent = card.far.lines.length;
    await tapVisible(tester, find.byKey(const Key('gl-default_region-fix')));
    expect(find.byKey(const Key('gl-fix-preview')), findsOneWidget);
    expect(find.text('region default se'), findsOneWidget);
    expect(find.text('region save'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await changed(tester);
    expect(card.far.lines.length, sent);
    await tapVisible(tester, find.byKey(const Key('gl-default_region-fix')));
    await tester.tap(find.byKey(const Key('gl-send-it')));
    for (var round = 0; round < 10 && !card.far.lines.contains('region save'); round++) {
      await changed(tester);
    }
    await changed(tester);
    expect(card.far.lines.sublist(sent), ['region default se', 'region save']);
    expect(text(tester, 'gl-default_region-mark'), 'Changed at 12:00. Follows the national guidelines');
    expect(find.byKey(const Key('gl-restart-bar')), findsNothing, reason: 'the default region needs no restart');
  });

  testWidgets('a fix that needs a restart: the bar, Restart, then one advert only when asked', (tester) async {
    final card = await openChecked(tester);
    await tapVisible(tester, find.byKey(const Key('gl-path_hash_mode-fix')));
    expect(find.text('set path.hash.mode 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gl-send-it')));
    await changed(tester);
    expect(card.far.lines.last, 'set path.hash.mode 2');
    expect(text(tester, 'gl-path_hash_mode-mark'), 'Changed at 12:00. Works after a restart');
    expect(find.byKey(const Key('gl-restart-bar')), findsOneWidget);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_guidelines_restart_light.png'));
    await tapVisible(tester, find.byKey(const Key('gl-restart')));
    expect(card.far.lines.last, 'reboot');
    expect(find.byKey(const Key('gl-advert-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('gl-not-now')));
    await changed(tester);
    expect(card.far.lines.last, 'reboot', reason: 'Not now sends nothing');
    expect(find.byKey(const Key('gl-restart-bar')), findsNothing);
    expect(text(tester, 'gl-path_hash_mode-mark'), 'Changed at 12:00. Follows the national guidelines');
  });

  testWidgets('after the restart the advert goes out only on Send one advert', (tester) async {
    final card = await openChecked(tester);
    await tapVisible(tester, find.byKey(const Key('gl-path_hash_mode-fix')));
    await tester.tap(find.byKey(const Key('gl-send-it')));
    await changed(tester);
    await tapVisible(tester, find.byKey(const Key('gl-restart')));
    expect(find.text('Restarted. Tell the whole mesh now?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gl-advert')));
    await changed(tester);
    expect(card.far.lines.last, 'advert');
    expect(card.far.lines.where((l) => l == 'advert').length, 1);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how the check looks, ${mode.name}', (tester) async {
      await openChecked(tester, mode: mode);
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('guidelines'))), alignment: 0.02);
      await changed(tester);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_guidelines_${mode.name}.png'));
    });
  }
}
