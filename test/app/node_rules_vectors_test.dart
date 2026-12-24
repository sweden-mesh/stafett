import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/national_guidelines.dart';
import 'package:stafett/src/radio/preset.dart';

/// The config check's shared vectors: settings in, findings out. The site's judge
/// (meshcore-regional-template assets/js/configcheck/judge.js) and check() here must agree on them.
///
/// test/data/node-rules-vectors.json is a copy of meshcoresverige's tests/data/node-rules-vectors.json
/// (CFG-2, bd12a35), the one source. When that repository sits beside this one, as in the workspace,
/// the copy must be byte for byte the same; to update, copy it over.
const copy = 'test/data/node-rules-vectors.json';
const source = '../meshcoresverige/tests/data/node-rules-vectors.json';

RepeaterSettings settingsOf(Map<String, Object?> s) => RepeaterSettings(
  radio: switch (s['radio']) {
    final Map r => RadioParameters(
      frequencyKhz: ((r['freq'] as num) * 1000).round(),
      bandwidthHz: ((r['bw'] as num) * 1000).round(),
      spreadingFactor: (r['sf'] as num).toInt(),
      codingRate: (r['cr'] as num).toInt(),
    ),
    _ => null,
  },
  pathHashMode: (s['pathHashMode'] as num?)?.toInt(),
  hasDefaultRegion: s.containsKey('defaultRegion'),
  defaultRegion: s['defaultRegion'] as String?,
  floodMaxUnscoped: (s['floodMaxUnscoped'] as num?)?.toInt(),
  hasHomeRegion: s.containsKey('homeRegion'),
  homeRegion: s['homeRegion'] as String?,
  allowedRegions: (s['allowedRegions'] as List?)?.cast<String>(),
  name: s['name'] as String?,
  observerIata: s['observerIata'] as String?,
  txPower: (s['txPower'] as num?)?.toInt(),
  board: s['board'] as String?,
  floodAdvertInterval: (s['floodAdvertInterval'] as num?)?.toInt(),
  advertInterval: (s['advertInterval'] as num?)?.toInt(),
  loopDetect: s['loopDetect'] as String?,
  rxGain: s['rxGain'] as String?,
  mqttSlots: (s['mqttSlots'] as List?)?.cast<String?>(),
  remoteControl: switch (s['remoteControl']) {
    final Map rc => (on: rc['on'] == true, key: rc['key'] == true),
    _ => null,
  },
  ownerInfo: s['ownerInfo'] as String?,
  clockOff: (s['clockOff'] as num?)?.toInt(),
);

/// A finding as the vectors write it: what is at its default left out.
Map<String, Object?> asVector(Finding f) => {
  'setting': f.setting,
  if (f.weight != null) 'weight': f.weight!.name,
  if (f.fix.isNotEmpty) 'fix': f.fix,
  if (f.restart) 'restart': true,
  if (f.expected.isNotEmpty) 'expected': f.expected,
  if (f.extra.isNotEmpty) 'extra': f.extra,
};

void main() {
  final vectors = jsonDecode(File(copy).readAsStringSync()) as Map<String, Object?>;
  final rules = Guidelines.parse(utf8.encode(jsonEncode(vectors['rules'])))!;

  test('the copy is the source\'s, when meshcoresverige sits beside this repository', () {
    expect(File(copy).readAsBytesSync(), File(source).readAsBytesSync(), reason: 'copy $source over $copy');
  }, skip: File(source).existsSync() ? false : 'no $source here');

  test('the rule set reads the CFG-1 values', () {
    expect(rules.txPowerMax, 22);
    expect(rules.amplifiedBoards, {'Heltec V4': 16});
    expect(rules.floodAdvertInterval, 47);
    expect(rules.floodAdvertRange, (3, 168));
    expect(rules.advertInterval, 0);
  });

  test('a rule set from before advert_interval still reads, and does not judge it', () {
    final old = jsonDecode(jsonEncode(vectors['rules'])) as Map<String, Object?>;
    (old['national']! as Map).remove('advert_interval');
    (old['checks']! as Map).remove('advert_interval');
    final before = Guidelines.parse(utf8.encode(jsonEncode(old)))!;
    expect(before.advertInterval, isNull);
    expect(check(before, const RepeaterSettings(advertInterval: 2, floodAdvertInterval: 47)).map((f) => f.setting), ['flood_advert_interval']);
  });

  test('the map code is not judged in a county with no code (CFG-40)', () {
    final json = jsonDecode(jsonEncode(vectors['rules'])) as Map<String, Object?>;
    for (final county in (json['counties']! as Map).values) {
      (county as Map)['iata'] = '';
    }
    final noCode = Guidelines.parse(utf8.encode(jsonEncode(json)))!;
    final home = noCode.counties.values.first.scope;
    final found = check(noCode, RepeaterSettings(hasHomeRegion: true, homeRegion: home, observerIata: 'ARN'));
    expect(found.map((f) => f.setting), ['home_region']);
  });

  test('a map code that is not set is a fault, the county\'s code expected (CFG-41); one not read is not judged', () {
    Finding? code(String? iata) => check(rules, RepeaterSettings(hasHomeRegion: true, homeRegion: 'se-jkp', observerIata: iata))
        .where((f) => f.setting == 'observer_iata')
        .firstOrNull;
    expect(asVector(code('')!), {'setting': 'observer_iata', 'weight': 'fault', 'expected': 'JKG'});
    expect(code(null), isNull);
  });

  test('the rule set reads loop detection, receive gain and the Observer presets', () {
    expect(rules.loopDetect, 'moderate');
    expect(rules.rxGain, 'on');
    expect(rules.rxGainOffBoards, ['Station G2', 'Station G3']);
    expect(rules.observerPresets, ['meshat.se', 'mccontrol']);
  });

  group('the shared vectors', () {
    for (final c in (vectors['cases']! as List).cast<Map<String, Object?>>()) {
      // The radio's fix is the site's over USB; the app reaches a repeater on its own radio and offers none.
      final usb = (c['options'] as Map?)?['radioFix'] == true;
      test(c['name']! as String, () {
        final found = check(rules, settingsOf((c['settings']! as Map).cast<String, Object?>())).map(asVector).toList();
        expect(jsonEncode(found), jsonEncode(c['findings']));
      }, skip: usb ? 'a radio fix over USB: the site only' : false);
    }
  });
}
