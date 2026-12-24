import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_update.dart';
import 'package:stafett/src/app/national_guidelines.dart';
import 'package:stafett/src/radio/preset.dart';
import 'package:stafett/src/ui/l10n/app_localizations.dart';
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

/// The same with the checks that need the county, and two counties as node-rules.mjs writes them.
final Map<String, Object?> countyRuleSet = {
  ...ruleSet,
  'checks': {
    ...(ruleSet['checks']! as Map),
    'observer_iata': {'differs': 'fault'},
    'regions': {'missing': 'advice', 'extra': 'advice'},
    'name': {'pattern': 'advice'},
  },
  'counties': {
    '01': {
      'name': 'Stockholms län', 'short': 'Stockholm', 'scope': 'se-sth', 'scope_status': 'lokalt', 'iata': 'ARN',
      'home_regions': ['se-sth'], 'municipality_prefix': 'se01', 'regions_extra': [], 'name_prefixes': ['SE-STH', 'SE01'], 'naming': null,
    },
    '06': {
      'name': 'Jönköpings län', 'short': 'Jönköping', 'scope': 'se-jkp', 'scope_status': 'lokalt', 'iata': 'JKG',
      'home_regions': ['se-jkp'], 'municipality_prefix': 'se06', 'regions_extra': [], 'name_prefixes': ['SE-JKP', 'SE06'], 'naming': null,
    },
  },
};

/// The guidelines with the four settings mended over the mesh since F22 T-24, the TX power beside them.
final Map<String, Object?> fourRules = {
  ...ruleSet,
  'national': {
    ...(ruleSet['national']! as Map),
    'advert_interval': 0,
    'loop_detect': 'moderate',
    'rx_gain': 'on',
    'rx_gain_off_boards': ['Station G2'],
    'tx_power_max': 22,
  },
  'checks': {
    ...(ruleSet['checks']! as Map),
    'advert_interval': {'differs': 'fault'},
    'loop_detect': {'differs': 'fault'},
    'rx_gain': {'differs': 'fault'},
    'tx_power': {'above': 'fault'},
  },
};

/// The guidelines with the clock (NEWCOMER-APP-63).
final Map<String, Object?> clockRules = {
  ...ruleSet,
  'national': {...(ruleSet['national']! as Map), 'clock_slack_minutes': 10},
  'checks': {
    ...(ruleSet['checks']! as Map),
    'clock': {'behind': 'fault', 'ahead': 'fault'},
  },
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
  Future<bool> save(Uri uri, String path, {UpdateProgress? progress}) async => false;

  @override
  Future<WebAnswer> ask(Uri uri, {String? etag}) async => const WebAnswer.none();
}

/// A repeater off the guidelines: route marks of 1 byte, no default region, 64 hops with no region.
Future<CardRig> openChecked(
  WidgetTester tester, {
  bool offline = false,
  ThemeMode mode = ThemeMode.light,
  Map<String, Object?>? rules,
  String until = 'get flood.max.unscoped',
  String iata = '',
  Map<String, String> answers = const {},
  String? ver,
  int clockOff = 0,
}) async {
  late FakeWeb web;
  final card = await openOwner(tester, mode: mode, before: (c) {
    if (ver != null) c.far.console['ver'] = ver;
    c.far.stamp = noon.millisecondsSinceEpoch ~/ 1000 + clockOff;
    web = FakeWeb(offline ? {} : {nationalGuidelinesUri: utf8.encode(jsonEncode(rules ?? ruleSet))});
    c.rig.app.guidelines = NationalGuidelines(web);
    keepSettings(c);
    final plain = c.far.answerLine!;
    var mode = '0';
    var fallback = '<null>';
    var hops = '64';
    c.far.answerLine = (line) {
      if (answers[line] case final answer?) return answer;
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
        case 'get mqtt.iata':
          return '> $iata';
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
  for (var round = 0; round < 40 && !card.far.lines.contains(until); round++) {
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

    test('fixes: the exact lines, none for the radio, and none needs a restart', () {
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
      expect(found[1].fix, ['region default se', 'region save']);
      expect(found[2].fix, ['set flood.max.unscoped 16']);
      expect(found[3].fix, isEmpty);
      expect(found.where((f) => f.restart), isEmpty, reason: 'the firmware reads the route mark size at every send');
    });

    group('what needs the county', () {
      final rules = Guidelines.parse(utf8.encode(jsonEncode(countyRuleSet)))!;
      final jkp = rules.counties['06']!;
      const good = ['*', 'eu', 'europe', 'se', 'se-jkp'];
      RepeaterSettings settings({String? home = 'se-jkp', List<String>? regions = good, String? name = 'SE-JKP-Hästskon', String? iata = 'JKG'}) =>
          RepeaterSettings(hasHomeRegion: true, homeRegion: home, allowedRegions: regions, name: name, observerIata: iata);
      Finding? find(List<Finding> all, String setting) => all.where((f) => f.setting == setting).firstOrNull;

      test('the county from the home region: its region, its local regions, its municipalities', () {
        expect(rules.counties.keys, ['01', '06']);
        expect(rules.regions, ['*', 'eu', 'europe', 'se']);
        expect(rules.countyFor('se-jkp'), same(jkp));
        expect(rules.countyFor('SE-JKP'), same(jkp));
        expect(rules.countyFor('se0680'), same(jkp));
        expect(rules.countyFor('se06'), isNull, reason: 'the prefix alone is no municipality');
        expect(rules.countyFor('se'), isNull);
        expect(rules.countyFor(null), isNull);
      });

      test('a repeater that follows them: every county finding follows, in the screen\'s order', () {
        final all = check(rules, settings());
        expect(all.map((f) => f.setting), ['home_region', 'regions', 'name', 'observer_iata']);
        expect(all.map((f) => f.weight), everyElement(isNull));
        expect(find(all, 'home_region')!.expected, 'se-jkp');
        expect(find(all, 'regions')!.expected, '* eu europe se se-jkp');
        expect(find(all, 'name')!.expected, 'SE-JKP-<place>');
        expect(check(rules, settings(name: 'SE06-Torpa', home: 'se0680')).map((f) => f.weight), everyElement(isNull));
      });

      test('no home region is a fault, one in no county too; neither has a fix, and nothing else needing the county is checked', () {
        for (final home in [null, 'se']) {
          final all = check(rules, settings(home: home));
          expect(all.map((f) => f.setting), ['home_region'], reason: '$home');
          expect(all.single.weight, Weight.fault);
          expect(all.single.fix, isEmpty);
          expect(all.single.expected, isEmpty);
        }
      });

      test('missing regions: advice, each put in the guides\' tree and saved; extra ones: advice, no fix', () {
        final missing = find(check(rules, settings(regions: ['se', 'se-jkp'])), 'regions')!;
        expect(missing.weight, Weight.advice);
        expect(missing.fix, ['region allowf *', 'region put eu', 'region put europe eu', 'region save']);
        expect(find(check(rules, settings(regions: ['*', 'eu', 'europe', 'se'])), 'regions')!.fix, ['region put se-jkp se', 'region save']);
        final extra = find(check(rules, settings(regions: [...good, 'se-sth', 'se0680'])), 'regions')!;
        expect(extra.weight, Weight.advice);
        expect(extra.fix, isEmpty);
        expect(extra.extra, ['se-sth'], reason: 'a municipality of the county is no extra');
      });

      test('a name off the county\'s pattern: advice, and the fix is a suggested name', () {
        final name = find(check(rules, settings(name: 'SE-JKG-Hästskon')), 'name')!;
        expect(name.weight, Weight.advice);
        expect(name.fix, ['set name SE-JKP-Hästskon']);
        expect(find(check(rules, settings(name: 'Hästskon rep')), 'name')!.fix, ['set name SE-JKP-Hästskon rep']);
      });

      test('another map code is a fault, never fixed from afar', () {
        final iata = find(check(rules, settings(iata: 'ARN')), 'observer_iata')!;
        expect(iata.weight, Weight.fault);
        expect(iata.fix, isEmpty);
        expect(iata.expected, 'JKG');
      });

      test('only what the rule set defines: no counties, or a check not named, is not checked', () {
        final national = Guidelines.parse(utf8.encode(jsonEncode(ruleSet)))!;
        expect(check(national, settings(home: null, name: 'x', iata: 'ARN')), isEmpty);
        final fewer = Guidelines.parse(utf8.encode(jsonEncode({...countyRuleSet, 'checks': ruleSet['checks']})))!;
        expect(check(fewer, settings(name: 'x', iata: 'ARN')).map((f) => f.setting), ['home_region']);
      });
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

  test('the count reads as a sentence, whatever there is to say', () {
    final strings = lookupAppLocalizations(const Locale('en'));
    expect(strings.glCount('no', 1, 0), '1 fault');
    expect(strings.glCount('no', 0, 1), 'Advice on 1 setting');
    expect(strings.glCount('yes', 2, 3), '2 faults, advice on 3 settings');
  });

  testWidgets('the card counts faults and advice and marks each setting', (tester) async {
    await openChecked(tester);
    expect(text(tester, 'gl-count'), '1 fault, advice on 2 settings');
    expect(text(tester, 'gl-path_hash_mode-mark'), 'Fault. National: 3 bytes');
    expect(text(tester, 'gl-default_region-mark'), 'Advice. National: se');
    expect(text(tester, 'gl-flood_max_unscoped-mark'), 'Advice. National: 16 hops');
    expect(text(tester, 'gl-radio-mark'), 'Follows the national guidelines');
    expect(find.text('Checked against the national guidelines from 12 Dec 2026 (meshcoresverige.se)'), findsOneWidget);
    expect(find.byKey(const Key('gl-fix-all')), findsNothing, reason: 'one fault with a fix is fixed on its row');
  });

  testWidgets('without the guidelines there is no check, and nothing more is asked', (tester) async {
    final card = await openChecked(tester, offline: true);
    expect(find.byKey(const Key('guidelines')), findsNothing);
    expect(card.far.lines, isNot(contains('get path.hash.mode')));
  });

  testWidgets('Fix shows the lines first; Cancel sends nothing, Send it sends them', (tester) async {
    final card = await openChecked(tester);
    final sent = card.far.lines.length;
    expect(tester.widget(find.byKey(const Key('gl-default_region-fix'))), isA<OutlinedButton>(), reason: 'the same button as in the radio check');
    await tapVisible(tester, find.byKey(const Key('gl-default_region-fix')));
    expect(find.byKey(const Key('gl-fix-preview')), findsOneWidget);
    expect(find.text('region default se'), findsOneWidget);
    expect(find.text('region save'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await changed(tester);
    expect(card.far.lines.length, sent);
    await tapVisible(tester, find.byKey(const Key('gl-default_region-fix')));
    await tester.tap(find.byKey(const Key('gl-send-it')));
    for (var round = 0; round < 10 && card.far.lines.length < sent + 3; round++) {
      await changed(tester);
    }
    await changed(tester);
    // The fix, then one read-back of the setting it changed, with the request that first read it.
    expect(card.far.lines.sublist(sent), ['region default se', 'region save', 'region default']);
    expect(text(tester, 'gl-default_region-mark'), 'Changed at 12:00. Follows the national guidelines');
  });

  for (final (what, ver) in [
    ('an Observer (-observer-)', 'v1.19.0-lou-23-arrc-observer-915d25df (Build: 20 Dec 2026)'),
    ('a gdpr Observer (-gdpr-)', 'v1.19.0-lou-24-asarrc-gdpr-a1127eb7 (Build: 23 Dec 2026)'),
  ]) {
    testWidgets('$what with an empty map code: not set, a fault', (tester) async {
      await openChecked(tester, rules: countyRuleSet, until: 'get mqtt.iata', ver: ver);
      expect(find.descendant(of: find.byKey(const Key('gl-observer_iata')), matching: find.text('not set')), findsOneWidget);
      expect(text(tester, 'gl-observer_iata-mark'), 'Fault. National: JKG');
      expect(find.byKey(const Key('gl-observer_iata-fix')), findsNothing);
    });
  }

  for (final (what, answer) in [('an empty answer', '> '), ('a refusal', '??: mqtt.iata')]) {
    testWidgets('a core build is not judged on the map code: $what', (tester) async {
      await openChecked(tester, rules: countyRuleSet, until: 'get mqtt.iata', ver: 'v1.19.0-lou-24-asarrc-a1127eb7 (Build: 23 Dec 2026)',
          answers: {'get mqtt.iata': answer});
      expect(find.byKey(const Key('gl-name')), findsOneWidget);
      expect(find.byKey(const Key('gl-observer_iata')), findsNothing);
    });
  }

  testWidgets('with the counties: home region, allowed regions, name and map code are checked for se-jkp', (tester) async {
    final card = await openChecked(tester, rules: countyRuleSet, until: 'get mqtt.iata', iata: 'JKG');
    expect(card.far.lines, containsAll(['region home', 'region', 'get name', 'get mqtt.iata']));
    expect(text(tester, 'gl-home_region-mark'), 'Follows the national guidelines');
    expect(text(tester, 'gl-regions-mark'), 'Advice. National: * eu europe se se\u2011jkp');
    expect(text(tester, 'gl-name-mark'), 'Advice. National: SE-JKP-<place>');
    expect(text(tester, 'gl-observer_iata-mark'), 'Follows the national guidelines');
    expect(text(tester, 'gl-count'), '1 fault, advice on 4 settings');

    final sent = card.far.lines.length;
    await tapVisible(tester, find.byKey(const Key('gl-regions-fix')));
    expect(find.text('region put eu'), findsOneWidget);
    expect(find.text('region put europe eu'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gl-send-it')));
    for (var round = 0; round < 10 && card.far.lines.length < sent + 4; round++) {
      await changed(tester);
    }
    await changed(tester);
    expect(card.far.lines.sublist(sent), ['region put eu', 'region put europe eu', 'region save', 'region']);
    // Nothing is missing now; se-jkp-jkp is no region of the guidelines, which stays advice with no fix.
    expect(text(tester, 'gl-regions-mark'), 'Advice. National: * eu europe se se\u2011jkp');
    expect(find.byKey(const Key('gl-regions-fix')), findsNothing);
    expect(text(tester, 'gl-regions-note'), startsWith('Not in the guidelines: se\u2011jkp\u2011jkp.'));

    await tapVisible(tester, find.byKey(const Key('gl-name-fix')));
    expect(find.text('set name SE-JKP-Hästskon'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gl-send-it')));
    await changed(tester);
    await changed(tester); // the read-back
    expect(card.far.lines.reversed.take(2), ['get name', 'set name SE-JKP-Hästskon']);
    expect(text(tester, 'gl-name-mark'), 'Changed at 12:00. Follows the national guidelines');
  });

  testWidgets('another county\'s map code: a fault, no Fix, and why', (tester) async {
    await openChecked(tester, rules: countyRuleSet, until: 'get mqtt.iata', iata: 'ARN');
    expect(text(tester, 'gl-observer_iata-mark'), 'Fault. National: JKG');
    expect(find.byKey(const Key('gl-observer_iata-fix')), findsNothing);
    expect(text(tester, 'gl-observer_iata-note'), startsWith('Change it on the repeater itself'));
  });

  testWidgets('TX power, advert interval and remote control (CFG-1): advice, Fix shows the line first', (tester) async {
    final cfg1 = {
      ...ruleSet,
      'national': {
        ...(ruleSet['national']! as Map),
        'tx_power_max': 22,
        'amplified_boards': {'Heltec V4': 16},
        'flood_advert_interval': 47,
        'flood_advert_interval_range': [3, 168],
      },
      'checks': {
        ...(ruleSet['checks']! as Map),
        'tx_power': {'above': 'fault', 'amplified': 'advice'},
        'flood_advert_interval': {'differs': 'advice', 'outside': 'fault'},
        'remote_control': {'no_key': 'advice'},
      },
    };
    final card = await openChecked(tester, rules: cfg1, until: 'get cmd.pubkey', answers: {
      'board': 'Heltec V4.3 TFT',
      'get flood.advert.interval': '> 12',
      'get cmd': '> on',
      'get cmd.pubkey': '> (not set)',
    });
    expect(card.far.lines, containsAllInOrder(['get tx', 'board']));
    expect(text(tester, 'gl-tx_power-mark'), 'Advice. National: 16 dBm');
    expect(text(tester, 'gl-flood_advert_interval-mark'), 'Advice. National: Every 47 h');
    expect(text(tester, 'gl-remote_control-mark'), 'Advice. National: an owner key when it is on');
    expect(find.byKey(const Key('gl-remote_control-fix')), findsNothing, reason: 'the owner key is never sent from the app');
    expect(text(tester, 'gl-remote_control-note'), startsWith('Give it an owner key over USB'));
    expect(find.text('On, no owner key'), findsOneWidget);
    expect(text(tester, 'gl-count'), '1 fault, advice on 5 settings');

    final sent = card.far.lines.length;
    await tapVisible(tester, find.byKey(const Key('gl-tx_power-fix')));
    expect(find.byKey(const Key('gl-fix-preview')), findsOneWidget);
    expect(find.text('set tx 16'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gl-send-it')));
    await changed(tester);
    await changed(tester); // the read-back
    expect(card.far.lines.sublist(sent), ['set tx 16', 'get tx']);
    expect(text(tester, 'gl-tx_power-mark'), 'Changed at 12:00. Follows the national guidelines');
  });

  testWidgets('remote control off follows; a rule set without TX power or advert values checks neither', (tester) async {
    final card = await openChecked(tester, rules: {
      ...ruleSet,
      'checks': {...(ruleSet['checks']! as Map), 'remote_control': {'no_key': 'advice'}},
    }, until: 'get cmd', answers: {'get cmd': '> off'});
    expect(text(tester, 'gl-remote_control-mark'), 'Follows the national guidelines');
    // The owner page's other cards read the advert interval and remote control too; TX power only this.
    expect(card.far.lines, isNot(contains('get tx')));
    expect(find.byKey(const Key('gl-tx_power')), findsNothing);
    expect(find.byKey(const Key('gl-flood_advert_interval')), findsNothing);
  });

  group('the advert to the radios near it (NEWCOMER-APP-57)', () {
    final rules = {
      ...ruleSet,
      'national': {...(ruleSet['national']! as Map), 'advert_interval': 0},
      'checks': {...(ruleSet['checks']! as Map), 'advert_interval': {'differs': 'advice'}},
    };

    testWidgets('every 2 minutes: advice, with a Fix', (tester) async {
      await openChecked(tester, rules: rules, until: 'get advert.interval', answers: {'get advert.interval': '> 2'});
      expect(text(tester, 'gl-advert_interval-mark'), 'Advice. National: Off');
      expect(find.text('Every 2 min'), findsOneWidget);
      expect(find.byKey(const Key('gl-advert_interval-fix')), findsOneWidget);
      expect(find.byKey(const Key('gl-advert_interval-note')), findsNothing);
    });

    testWidgets('off follows', (tester) async {
      await openChecked(tester, rules: rules, until: 'get advert.interval', answers: {'get advert.interval': '> 0'});
      expect(text(tester, 'gl-advert_interval-mark'), 'Follows the national guidelines');
      expect(find.byKey(const Key('gl-advert_interval-note')), findsNothing);
    });

    for (final answer in ['> ', '??: advert.interval']) {
      testWidgets('"$answer" is no finding', (tester) async {
        await openChecked(tester, rules: rules, until: 'get advert.interval', answers: {'get advert.interval': answer});
        expect(find.byKey(const Key('gl-path_hash_mode')), findsOneWidget);
        expect(find.byKey(const Key('gl-advert_interval')), findsNothing);
      });
    }

    testWidgets('a rule set without it does not ask', (tester) async {
      final card = await openChecked(tester);
      expect(card.far.lines, isNot(contains('get advert.interval')));
    });
  });

  group('loop detection, receive gain, MQTT slots and owner contact (NEWCOMER-APP-61)', () {
    final f20 = {
      ...ruleSet,
      'national': {
        ...(ruleSet['national']! as Map),
        'loop_detect': 'moderate',
        'rx_gain': 'on',
        'rx_gain_off_boards': ['Station G2', 'Station G3'],
        'observer_presets': ['meshat.se', 'mccontrol'],
      },
      'checks': {
        ...(ruleSet['checks']! as Map),
        'loop_detect': {'differs': 'advice'},
        'rx_gain': {'differs': 'advice'},
        'mqtt_slots': {'outside': 'advice'},
        'owner_info': {'empty': 'advice'},
      },
    };
    const observer = 'v1.19.0-lou-23-arrc-observer-915d25df (Build: 20 Dec 2026)';

    testWidgets('a long value wraps on the right, and the label keeps its place', (tester) async {
      const owner = 'Ida Lund, ida@example.org, 070-000 00 00, the red house by the old water tower';
      await openChecked(tester, rules: f20, until: 'get owner.info', answers: {'get owner.info': '> $owner'});
      await changed(tester);
      final screen = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      await tester.ensureVisible(find.byKey(const Key('gl-owner_info')));
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.text(owner)).right, lessThanOrEqualTo(screen - 16));
      expect(tester.getSize(find.text(owner)).width, lessThan(screen * 0.6));
    });

    testWidgets('on an Observer: all four read, advice; loop and gain have a Fix, slots and owner a note', (tester) async {
      final card = await openChecked(tester, rules: f20, ver: observer, until: 'get mqtt6.preset', answers: {
        'get loop.detect': '> minimal',
        'get radio.rxgain': '> on',
        'board': 'Station G2',
        'get owner.info': '> ',
        'get mqtt1.preset': '> meshat.se',
        'get mqtt2.preset': '> analyzer-eu',
        'get mqtt3.preset': '> none',
        'get mqtt4.preset': '> none',
        'get mqtt5.preset': '> none',
        'get mqtt6.preset': '> none',
      });
      expect(card.far.lines, containsAllInOrder(['get loop.detect', 'get radio.rxgain', 'board', 'get owner.info', 'get mqtt1.preset', 'get mqtt6.preset']));
      expect(text(tester, 'gl-loop_detect-mark'), 'Advice. National: moderate');
      expect(text(tester, 'gl-rx_gain-mark'), 'Advice. National: off', reason: 'a Station G2 wants receive gain off');
      expect(text(tester, 'gl-mqtt_slots-mark'), 'Advice. National: none, custom, meshat.se, mccontrol');
      expect(text(tester, 'gl-mqtt_slots-note'), startsWith('Sends what it hears to another service: mqtt2 analyzer-eu.'));
      expect(find.byKey(const Key('gl-mqtt_slots-fix')), findsNothing);
      expect(text(tester, 'gl-owner_info-mark'), 'Advice. National: a way to reach the owner');
      expect(find.byKey(const Key('gl-owner_info-fix')), findsNothing, reason: 'the owner text is never sent');
      expect(text(tester, 'gl-owner_info-note'), startsWith('Write how others can reach you'));
      expect(card.far.lines.where((l) => l.startsWith('set owner.info') || l.startsWith('set mqtt')), isEmpty);

      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-loop_detect-fix')));
      expect(find.text('set loop.detect moderate'), findsOneWidget);
      await tester.tap(find.byKey(const Key('gl-send-it')));
      await changed(tester);
      await changed(tester); // the read-back
      expect(card.far.lines.sublist(sent), ['set loop.detect moderate', 'get loop.detect']);
    });

    testWidgets('on a gdpr Observer (-gdpr- in ver): the six MQTT slots are read', (tester) async {
      final card = await openChecked(tester, rules: f20, ver: 'v1.19.0-lou-24-asarrc-gdpr-a1127eb7 (Build: 23 Dec 2026)',
          until: 'get mqtt6.preset', answers: {
        for (var n = 1; n <= 6; n++) 'get mqtt$n.preset': n == 1 ? '> meshat.se' : '> none',
      });
      expect(card.far.lines, containsAllInOrder(['get mqtt1.preset', 'get mqtt6.preset']));
      expect(text(tester, 'gl-mqtt_slots-mark'), 'Follows the national guidelines');
    });

    testWidgets('not an Observer: no MQTT slot is read; an old firmware\'s ?? is no finding', (tester) async {
      final card = await openChecked(tester, rules: f20, until: 'get owner.info', answers: {
        'get loop.detect': '??: loop.detect',
        'get radio.rxgain': '> 869.618,62.5,8,8',
        'get owner.info': '??: owner.info',
      });
      expect(card.far.lines.where((l) => l.startsWith('get mqtt') && l.endsWith('.preset')), isEmpty);
      for (final setting in ['loop_detect', 'rx_gain', 'mqtt_slots', 'owner_info']) {
        expect(find.byKey(Key('gl-$setting')), findsNothing, reason: setting);
      }
    });
  });

  group('Fix all faults and the read-back (NEWCOMER-APP-36)', () {
    // Route marks of 1 byte and 64 hops with no region are faults here; no default region stays advice.
    final twoFaults = {
      ...ruleSet,
      'checks': {...(ruleSet['checks']! as Map), 'flood_max_unscoped': {'differs': 'fault'}},
    };

    Future<void> settle(WidgetTester tester, CardRig card, int lines) async {
      for (var round = 0; round < 20 && card.far.lines.length < lines; round++) {
        await changed(tester);
      }
      await changed(tester);
    }

    testWidgets('one dialog lists every fault\'s lines and no advice; sent in order, then one get per setting', (tester) async {
      final card = await openChecked(tester, rules: twoFaults);
      expect(text(tester, 'gl-count'), '2 faults, advice on 1 setting');
      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-fix-all')));
      expect(find.byKey(const Key('gl-fix-all-preview')), findsOneWidget);
      expect(find.text('Fix 2 faults?'), findsOneWidget);
      expect(find.text('set path.hash.mode 2'), findsOneWidget);
      expect(find.text('set flood.max.unscoped 16'), findsOneWidget);
      expect(find.text('region default se'), findsNothing, reason: 'advice is fixed one at a time');
      await tester.tap(find.text('Cancel'));
      await changed(tester);
      expect(card.far.lines.length, sent, reason: 'Cancel sends nothing');

      await tapVisible(tester, find.byKey(const Key('gl-fix-all')));
      await tester.tap(find.byKey(const Key('gl-send-it')));
      await settle(tester, card, sent + 4);
      expect(card.far.lines.sublist(sent), ['set path.hash.mode 2', 'set flood.max.unscoped 16', 'get path.hash.mode', 'get flood.max.unscoped']);
      expect(text(tester, 'gl-path_hash_mode-mark'), 'Changed at 12:00. Follows the national guidelines');
      expect(text(tester, 'gl-flood_max_unscoped-mark'), 'Changed at 12:00. Follows the national guidelines');
      expect(text(tester, 'gl-default_region-mark'), 'Advice. National: se');
      expect(find.byKey(const Key('gl-fix-all')), findsNothing);
    });

    testWidgets('stops at the first refusal, says which setting, and reads back only what was taken', (tester) async {
      final card = await openChecked(tester, rules: twoFaults, answers: {'set flood.max.unscoped 16': 'Error: not now'});
      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-fix-all')));
      await tester.tap(find.byKey(const Key('gl-send-it')));
      await settle(tester, card, sent + 3);
      expect(card.far.lines.sublist(sent), ['set path.hash.mode 2', 'set flood.max.unscoped 16', 'get path.hash.mode']);
      expect(text(tester, 'gl-problem'), 'Stopped at a message with no region. The repeater said: Error: not now');
      expect(text(tester, 'gl-path_hash_mode-mark'), 'Changed at 12:00. Follows the national guidelines');
      expect(text(tester, 'gl-flood_max_unscoped-mark'), 'Fault. National: 16 hops');
    });

    testWidgets('a set the repeater took but the read-back still fails: shown as not fixed, Fix stays', (tester) async {
      final card = await openChecked(tester, answers: {'set flood.max.unscoped 16': 'OK'});
      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-flood_max_unscoped-fix')));
      await tester.tap(find.byKey(const Key('gl-send-it')));
      await settle(tester, card, sent + 2);
      expect(card.far.lines.sublist(sent), ['set flood.max.unscoped 16', 'get flood.max.unscoped']);
      expect(text(tester, 'gl-flood_max_unscoped-mark'), 'Advice. National: 16 hops');
      expect(text(tester, 'gl-flood_max_unscoped-notfixed'), startsWith('Not fixed: the repeater still reports 64.'));
      expect(find.byKey(const Key('gl-flood_max_unscoped-fix')), findsOneWidget);
    });
  });

  group('the four settings mended over the mesh (F22 T-24)', () {
    // Setting, its request, the value off the guidelines, the line that mends it, the value after, how the old one reads.
    const four = [
      ('path_hash_mode', 'get path.hash.mode', '0', 'set path.hash.mode 2', '2', '1 byte'),
      ('loop_detect', 'get loop.detect', 'off', 'set loop.detect moderate', 'moderate', 'off'),
      ('rx_gain', 'get radio.rxgain', 'off', 'set radio.rxgain on', 'on', 'off'),
      ('advert_interval', 'get advert.interval', '120', 'set advert.interval 0', '0', 'Every 120 min'),
    ];

    Future<void> send(WidgetTester tester, CardRig card, int lines) async {
      await tester.tap(find.byKey(const Key('gl-send-it')));
      for (var round = 0; round < 40 && card.far.lines.length < lines; round++) {
        await changed(tester);
      }
      await changed(tester);
    }

    for (final (setting, get, off, set, good, shown) in four) {
      testWidgets('$setting: sent, read back, follows, with nothing about a restart', (tester) async {
        final answers = {get: '> $off', set: 'OK'};
        final card = await openChecked(tester, rules: fourRules, until: 'get radio.rxgain', answers: answers);
        final sent = card.far.lines.length;
        await tapVisible(tester, find.byKey(Key('gl-$setting-fix')));
        expect(find.text(set), findsOneWidget);
        expect(find.textContaining('restart'), findsNothing);
        expect(find.byKey(const Key('gl-gain-off')), findsNothing, reason: 'only receive gain off has the warning');
        answers[get] = '> $good';
        await send(tester, card, sent + 2);
        expect(card.far.lines.sublist(sent), [set, get]);
        expect(text(tester, 'gl-$setting-mark'), 'Changed at 12:00. Follows the national guidelines');
        expect(find.byKey(Key('gl-$setting-notfixed')), findsNothing);
      });

      testWidgets('$setting: taken but read back as before is not fixed, Fix stays', (tester) async {
        final card = await openChecked(tester, rules: fourRules, until: 'get radio.rxgain', answers: {get: '> $off', set: 'OK'});
        final sent = card.far.lines.length;
        await tapVisible(tester, find.byKey(Key('gl-$setting-fix')));
        await send(tester, card, sent + 2);
        expect(card.far.lines.sublist(sent), [set, get]);
        expect(text(tester, 'gl-$setting-mark'), startsWith('Fault.'));
        expect(text(tester, 'gl-$setting-notfixed'), startsWith('Not fixed: the repeater still reports $shown.'));
        expect(find.byKey(Key('gl-$setting-fix')), findsOneWidget);
      });
    }

    testWidgets('an advert interval taken, with no value in the read-back, shows what was set', (tester) async {
      final answers = {'get advert.interval': '> 120', 'set advert.interval 0': 'OK'};
      final card = await openChecked(tester, rules: fourRules, until: 'get radio.rxgain', answers: answers);
      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-advert_interval-fix')));
      answers['get advert.interval'] = '> ';
      await send(tester, card, sent + 2);
      expect(text(tester, 'gl-advert_interval-mark'), 'Changed at 12:00. Follows the national guidelines');
    });

    testWidgets('receive gain off: the question warns, Cancel sends nothing, Send it sends it', (tester) async {
      final answers = {'get radio.rxgain': '> on', 'board': 'Station G2', 'set radio.rxgain off': 'OK'};
      final card = await openChecked(tester, rules: fourRules, until: 'board', answers: answers);
      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-rx_gain-fix')));
      expect(text(tester, 'gl-gain-off'), 'With receive gain off the repeater may hear less, and you may lose contact with it over the mesh.');
      await tester.tap(find.text('Cancel'));
      await changed(tester);
      expect(card.far.lines.length, sent);
      await tapVisible(tester, find.byKey(const Key('gl-rx_gain-fix')));
      answers['get radio.rxgain'] = '> off';
      await send(tester, card, sent + 2);
      expect(card.far.lines.sublist(sent), ['set radio.rxgain off', 'get radio.rxgain']);
      expect(text(tester, 'gl-rx_gain-mark'), 'Changed at 12:00. Follows the national guidelines');
    });

    testWidgets('Fix all: the warning too, and receive gain off goes after the others, just before the TX power', (tester) async {
      final card = await openChecked(tester, rules: fourRules, until: 'board', answers: {
        'get radio.rxgain': '> on',
        'board': 'Station G2',
        'get tx': '> 30',
        'get loop.detect': '> off',
        'get advert.interval': '> 120',
        for (final line in ['set tx 22', 'set loop.detect moderate', 'set advert.interval 0', 'set radio.rxgain off']) line: 'OK',
      });
      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-fix-all')));
      expect(find.byKey(const Key('gl-gain-off')), findsOneWidget);
      await send(tester, card, sent + 10);
      expect(card.far.lines.sublist(sent, sent + 5), [
        'set path.hash.mode 2',
        'set advert.interval 0',
        'set loop.detect moderate',
        'set radio.rxgain off',
        'set tx 22',
      ]);
    });
  });

  group('the clock (NEWCOMER-APP-63), from the stamp on the answers', () {
    testWidgets('28 hours behind: a fault; Fix sends the time now, and the answer to it shows the new clock', (tester) async {
      final now = noon.millisecondsSinceEpoch ~/ 1000;
      final card = await openChecked(tester, rules: clockRules, clockOff: -28 * 3600, answers: {'time $now': 'OK - clock set'});
      expect(find.text('28 h behind'), findsOneWidget);
      expect(text(tester, 'gl-clock-mark'), 'Fault. National: at most 10 min wrong');
      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-clock-fix')));
      expect(find.text('time $now'), findsOneWidget);
      card.far.stamp = now;
      await tester.tap(find.byKey(const Key('gl-send-it')));
      for (var round = 0; round < 40 && card.far.lines.length == sent; round++) {
        await changed(tester);
      }
      await changed(tester);
      expect(card.far.lines.sublist(sent), ['time $now']);
      expect(text(tester, 'gl-clock-mark'), 'Changed at 12:00. Follows the national guidelines');
    });

    testWidgets('taken but stamped as before: not fixed, Fix stays', (tester) async {
      final now = noon.millisecondsSinceEpoch ~/ 1000;
      final card = await openChecked(tester, rules: clockRules, clockOff: -3 * 86400, answers: {'time $now': 'OK - clock set'});
      final sent = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('gl-clock-fix')));
      await tester.tap(find.byKey(const Key('gl-send-it')));
      for (var round = 0; round < 40 && card.far.lines.length == sent; round++) {
        await changed(tester);
      }
      await changed(tester);
      expect(text(tester, 'gl-clock-notfixed'), startsWith('Not fixed: the repeater still reports 3 days behind.'));
      expect(find.byKey(const Key('gl-clock-fix')), findsOneWidget);
    });

    testWidgets('28 hours ahead: a fault, no Fix, and how the owner sets it back', (tester) async {
      await openChecked(tester, rules: clockRules, clockOff: 28 * 3600);
      expect(find.text('28 h ahead'), findsOneWidget);
      expect(find.byKey(const Key('gl-clock-fix')), findsNothing);
      expect(text(tester, 'gl-clock-note'), contains('clkreboot'));
    });

    testWidgets('ten minutes wrong follows', (tester) async {
      await openChecked(tester, rules: clockRules, clockOff: 600);
      expect(find.text('10 min ahead'), findsOneWidget);
      expect(text(tester, 'gl-clock-mark'), 'Follows the national guidelines');
    });

    testWidgets('a rule set without the clock does not judge it', (tester) async {
      await openChecked(tester, clockOff: 28 * 3600);
      expect(find.byKey(const Key('gl-clock')), findsNothing);
    });
  });

  test('no fix ever sends a key, a password, a position, Wi-Fi, the role, the radio, remote control or erase', () {
    final all = Guidelines.parse(utf8.encode(jsonEncode({
      ...countyRuleSet,
      'national': {
        ...(ruleSet['national']! as Map),
        'tx_power_max': 22,
        'amplified_boards': {'Heltec V4': 16},
        'flood_advert_interval': 47,
        'flood_advert_interval_range': [3, 168],
      },
      'checks': {
        ...(countyRuleSet['checks']! as Map),
        'tx_power': {'above': 'fault', 'amplified': 'advice'},
        'flood_advert_interval': {'differs': 'advice', 'outside': 'fault'},
        'remote_control': {'no_key': 'advice'},
      },
    })))!;
    final lines = [
      for (final f in check(
        all,
        const RepeaterSettings(
          hasHomeRegion: true,
          homeRegion: 'se-jkp',
          allowedRegions: ['se-sth'],
          name: 'Hästskon',
          observerIata: 'ARN',
          pathHashMode: 0,
          hasDefaultRegion: true,
          floodMaxUnscoped: 64,
          radio: RadioParameters(frequencyKhz: 869525, bandwidthHz: 250000, spreadingFactor: 11, codingRate: 5),
          txPower: 30,
          floodAdvertInterval: 200,
          remoteControl: (on: true, key: false),
        ),
      ))
        ...f.fix,
    ];
    expect(lines, isNotEmpty);
    const allowed = ['set path.hash.mode ', 'region default ', 'region save', 'set flood.max.unscoped ', 'region put ', 'region allowf ', 'set name ', 'set tx ', 'set flood.advert.interval '];
    for (final line in lines) {
      expect(allowed.any(line.startsWith), isTrue, reason: line);
      expect(line, isNot(matches(RegExp(r'prv|key|password|lat|lon|wifi|role|erase|radio|freq|cmd|mqtt|reboot|advert$'))));
    }
  });

  testWidgets('how the county checks look', (tester) async {
    await openChecked(tester, rules: countyRuleSet, until: 'get mqtt.iata', iata: 'ARN');
    await Scrollable.ensureVisible(tester.element(find.byKey(const Key('gl-home_region'))), alignment: 0.02);
    await changed(tester);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_guidelines_county_light.png'));
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how the question before receive gain off looks, ${mode.name}', (tester) async {
      await openChecked(tester, mode: mode, rules: fourRules, until: 'board', answers: {'get radio.rxgain': '> on', 'board': 'Station G2'});
      await tapVisible(tester, find.byKey(const Key('gl-rx_gain-fix')));
      // The dialog's way in, to its end.
      await tester.pump(const Duration(seconds: 1));
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_gain_off_${mode.name}.png'));
    });
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how the check looks, ${mode.name}', (tester) async {
      await openChecked(tester, mode: mode);
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('guidelines'))), alignment: 0.02);
      await changed(tester);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_guidelines_${mode.name}.png'));
    });
  }
}
