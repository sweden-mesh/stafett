import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/companion_guidelines.dart';
import 'package:stafett/src/app/national_guidelines.dart';
import 'package:stafett/src/firstrun/country_map.dart';
import 'package:stafett/src/radio/preset.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import 'app_update_test.dart' show FakeWeb;

/// The rule set of the shared vectors (test/data/node-rules-vectors.json), the one the website's
/// companion check is tested with (tests/configcheck-companion-judge.test.mjs).
final Map<String, Object?> vectorRules =
    (jsonDecode(File('test/data/node-rules-vectors.json').readAsStringSync()) as Map)['rules'] as Map<String, Object?>;
final Guidelines rules = Guidelines.parse(utf8.encode(jsonEncode(vectorRules)))!;
final County jkp = rules.counties['06']!;

/// A companion on the guideline in Jönköping's county, changed by the arguments.
CompanionReadings companion({
  RadioParameters radio = europeNarrow,
  int tx = 22,
  String name = 'SE-JKP-Kompis',
  String? board = 'Generic ESP32',
  ScopeReading scope = ScopeReading.ok,
  String? region = 'se-jkp',
}) => CompanionReadings(radio: radio, txPower: tx, name: name, board: board, scope: scope, region: region);

Map<CompanionRow, Verdict> verdicts(CompanionReadings r, {County? picked}) =>
    judgeCompanion(rules, r, picked: picked).map((row, v) => MapEntry(row, v.verdict));

Verdict verdict(CompanionReadings r, CompanionRow row, {County? picked}) => judgeCompanion(rules, r, picked: picked)[row]!.verdict;

void main() {
  group('the rule set', () {
    test('format 1 is read, with the counties\' names; another format, or no JSON, is refused', () {
      expect(rules.radio, europeNarrow);
      expect(rules.txPowerMax, 22);
      expect(jkp.scope, 'se-jkp');
      expect(jkp.name, 'Jönköpings län');
      expect(Guidelines.parse(utf8.encode(jsonEncode({...vectorRules, 'format': 2}))), isNull);
      expect(Guidelines.parse(utf8.encode(jsonEncode({...vectorRules}..remove('format')))), isNull);
      expect(Guidelines.parse(utf8.encode('<html>')), isNull);
    });
  });

  group('the four rows, as the website judges a companion (CFG-29d)', () {
    test('on the guideline: all four right, the expected values from the rule set', () {
      final j = judgeCompanion(rules, companion());
      expect(j.map((row, v) => MapEntry(row, v.verdict)), {
        CompanionRow.radio: Verdict.ok,
        CompanionRow.tx: Verdict.ok,
        CompanionRow.name: Verdict.ok,
        CompanionRow.scope: Verdict.ok,
      });
      expect([j[CompanionRow.tx]!.expected, j[CompanionRow.name]!.expected, j[CompanionRow.scope]!.expected], ['22', 'SE-JKP-<place>', 'se-jkp']);
    });

    test('the radio: another preset is a fault', () {
      expect(verdict(companion(radio: const RadioParameters(frequencyKhz: 869618, bandwidthHz: 62500, spreadingFactor: 8, codingRate: 5)), CompanionRow.radio), Verdict.fault);
      expect(verdict(companion(radio: const RadioParameters(frequencyKhz: 868100, bandwidthHz: 62500, spreadingFactor: 8, codingRate: 8)), CompanionRow.radio), Verdict.fault);
    });

    test('the power: above the maximum a fault, above an amplified board\'s value advice', () {
      final above = judgeCompanion(rules, companion(tx: 23))[CompanionRow.tx]!;
      expect([above.verdict, above.reason, above.expected], [Verdict.fault, 'above', '22']);
      final amplified = judgeCompanion(rules, companion(tx: 22, board: 'Heltec V4'))[CompanionRow.tx]!;
      expect([amplified.verdict, amplified.reason, amplified.expected], [Verdict.advice, 'amplified', '16']);
      expect(verdict(companion(tx: 16, board: 'Heltec V4'), CompanionRow.tx), Verdict.ok);
      expect(verdict(companion(tx: 22, board: null), CompanionRow.tx), Verdict.ok, reason: 'no board read: only the maximum');
    });

    test('the name: off the county\'s prefix is advice; with no region the picked county decides', () {
      expect(verdict(companion(name: 'Kompis'), CompanionRow.name), Verdict.advice);
      expect(verdict(companion(name: 'SE06-Kompis'), CompanionRow.name), Verdict.ok);
      expect(verdict(companion(name: 'Kompis', scope: ScopeReading.absent), CompanionRow.name), Verdict.county);
      expect(verdict(companion(name: 'Kompis', scope: ScopeReading.absent), CompanionRow.name, picked: jkp), Verdict.advice);
      expect(verdict(companion(name: 'SE-JKP-Kompis', scope: ScopeReading.absent), CompanionRow.name, picked: jkp), Verdict.ok);
      expect(verdict(companion(name: 'Kompis', region: null), CompanionRow.name), Verdict.county, reason: 'no region and no pick');
    });

    test('the region: none or outside every county a fault, learned is judged, still learning is not', () {
      final none = judgeCompanion(rules, companion(region: null))[CompanionRow.scope]!;
      expect([none.verdict, none.reason, none.expected], [Verdict.fault, 'missing', '']);
      final se = judgeCompanion(rules, companion(region: 'se'))[CompanionRow.scope]!;
      expect([se.verdict, se.reason], [Verdict.fault, 'outside']);
      expect(verdict(companion(region: 'se-xyz'), CompanionRow.scope), Verdict.fault);
      final picked = judgeCompanion(rules, companion(region: 'se'), picked: jkp)[CompanionRow.scope]!;
      expect([picked.verdict, picked.expected], [Verdict.fault, 'se-jkp'], reason: 'the picked county does not stand in for the region');
      expect(verdict(companion(region: 'se0680'), CompanionRow.scope), Verdict.ok, reason: 'a municipality of the county');
      final learning = judgeCompanion(rules, companion(region: stillLearning), picked: jkp)[CompanionRow.scope]!;
      expect([learning.verdict, learning.expected], [Verdict.info, 'se-jkp']);
      expect(verdict(companion(scope: ScopeReading.absent), CompanionRow.scope), Verdict.absent);
      expect(verdict(companion(scope: ScopeReading.unreadable), CompanionRow.scope), Verdict.unreadable);
    });

    test('a rule set without a rule shows the row, not judged', () {
      final bare = Guidelines.parse(utf8.encode(jsonEncode({...vectorRules, 'checks': {'radio': {'differs': 'fault'}}})))!;
      final j = judgeCompanion(bare, companion(tx: 30, name: 'Kompis'));
      expect(j.map((row, v) => MapEntry(row, v.verdict)), {
        CompanionRow.radio: Verdict.ok,
        CompanionRow.tx: Verdict.info,
        CompanionRow.name: Verdict.info,
        CompanionRow.scope: Verdict.info,
      });
    });
  });

  group('Fix', () {
    test('only a fault gets one, with the value the rule wants', () {
      const off = RadioParameters(frequencyKhz: 868100, bandwidthHz: 250000, spreadingFactor: 11, codingRate: 5);
      expect(fixFor(rules, companion(radio: off), CompanionRow.radio), europeNarrow);
      expect(fixFor(rules, companion(), CompanionRow.radio), isNull);
      expect(fixFor(rules, companion(tx: 23), CompanionRow.tx), 22);
      expect(fixFor(rules, companion(tx: 30, board: 'Heltec V4'), CompanionRow.tx), 16);
      expect(fixFor(rules, companion(tx: 22, board: 'Heltec V4'), CompanionRow.tx), isNull, reason: 'advice is the owner\'s');
      expect(fixFor(rules, companion(name: 'Kompis'), CompanionRow.name), isNull, reason: 'advice');
      expect(fixFor(rules, companion(region: null), CompanionRow.scope), isNull, reason: 'no county known');
      expect(fixFor(rules, companion(region: null), CompanionRow.scope, picked: jkp), 'se-jkp');
      expect(fixFor(rules, companion(region: 'se'), CompanionRow.scope, picked: jkp), 'se-jkp');
    });

    test('the guard: a value outside the county rule is never written', () {
      final r = companion(board: 'Heltec V4', region: null);
      expect(allowed(rules, r, CompanionRow.tx, 16), isTrue);
      expect(allowed(rules, r, CompanionRow.tx, 17), isFalse);
      expect(allowed(rules, companion(), CompanionRow.tx, 22), isTrue);
      expect(allowed(rules, companion(), CompanionRow.tx, 23), isFalse);
      expect(allowed(rules, companion(), CompanionRow.tx, 0), isFalse);
      expect(allowed(rules, companion(), CompanionRow.radio, europeNarrow), isTrue);
      expect(allowed(rules, companion(), CompanionRow.radio, const RadioParameters(frequencyKhz: 869618, bandwidthHz: 62500, spreadingFactor: 8, codingRate: 5)), isFalse);
      expect(allowed(rules, r, CompanionRow.scope, 'se-jkp', picked: jkp), isTrue);
      expect(allowed(rules, r, CompanionRow.scope, 'se-jkp'), isFalse, reason: 'no county');
      expect(allowed(rules, r, CompanionRow.scope, 'se', picked: jkp), isFalse);
      expect(allowed(rules, companion(), CompanionRow.name, 'SE-JKP-Kompis'), isTrue);
      expect(allowed(rules, companion(), CompanionRow.name, 'Kompis'), isFalse);
      expect(allowed(rules, companion(), CompanionRow.name, 'SE-JKP-Kompis '), isFalse);
      expect(allowed(rules, companion(), CompanionRow.name, 'SE-JKP-${'x' * 30}'), isFalse);
      expect(allowed(rules, companion(), CompanionRow.name, 'SE-JKP-a\nb'), isFalse);
    });
  });

  group('the county', () {
    final map = CountryMap.parse(File('assets/counties.json').readAsStringSync());

    test('the radio\'s region first, then the owner\'s pick, then the radio\'s position, then the phone\'s', () {
      expect(pickCounty(rules, region: 'se-jkp', picked: '14', radioAt: (59.33, 18.07), map: map), (code: '06', source: CountySource.region));
      expect(pickCounty(rules, region: 'se', picked: '14', radioAt: (57.78, 14.16), map: map), (code: '14', source: CountySource.picked));
      expect(pickCounty(rules, radioAt: (57.78, 14.16), phoneAt: (58.0, 12.0), map: map), (code: '06', source: CountySource.radio));
      expect(pickCounty(rules, radioAt: (0, 0), phoneAt: (58.0, 12.0), map: map), (code: '14', source: CountySource.phone),
          reason: 'a radio with no position says 0, 0');
      expect(pickCounty(rules, phoneAt: (52.52, 13.40), map: map), (code: null, source: CountySource.none), reason: 'abroad');
      expect(pickCounty(rules, phoneAt: (59.33, 18.07), map: map), (code: null, source: CountySource.none), reason: 'a county the rule set lacks');
      expect(pickCounty(rules, phoneAt: (57.78, 14.16)), (code: null, source: CountySource.none), reason: 'no map');
      expect(pickCounty(rules, picked: '99'), (code: null, source: CountySource.none));
    });

    test('the built-in shapes: a town in each county is found in it, a lighthouse off the coast too', () {
      expect(map.countryAt(57.78, 14.16, near: countyNear), '06'); // Jönköping
      expect(map.countryAt(59.33, 18.07, near: countyNear), '01'); // Stockholm
      expect(map.countryAt(55.60, 13.00, near: countyNear), '12'); // Malmö
      expect(map.countryAt(65.58, 22.15, near: countyNear), '25'); // Luleå
      expect(map.countryAt(57.64, 18.30, near: countyNear), '09'); // Visby
      expect(map.countryAt(58.74, 17.87, near: countyNear), '01'); // Landsort
      expect(map.countryAt(55.68, 12.57, near: countyNear), isNull); // Copenhagen, 23 km out
    });
  });

  group('fetched and kept', () {
    final body = utf8.encode(jsonEncode(vectorRules));

    test('the first fetch keeps the rule set and its ETag; offline later, the kept copy is used', () async {
      final store = MemoryChatStore();
      final web = FakeWeb()..answers[nationalGuidelinesUri] = body;
      expect((await NationalGuidelines(web, store: store).get())?.radio, europeNarrow);
      expect(web.etags, [null]);
      expect(await store.setting(NationalGuidelines.etagKey), web.etagOf(body));
      web.answers.clear();
      final offline = NationalGuidelines(web, store: store);
      expect((await offline.get())?.radio, europeNarrow);
      expect(web.etags.last, web.etagOf(body), reason: 'asked with the ETag');
      // Offline is not offline for the whole run: the next check asks again.
      web.answers[nationalGuidelinesUri] = body;
      await offline.get();
      expect(web.etags.length, 3);
    });

    test('a 304 gives the kept copy, and is not asked again in the run', () async {
      final store = MemoryChatStore();
      final web = FakeWeb()..answers[nationalGuidelinesUri] = body;
      await NationalGuidelines(web, store: store).get();
      final again = NationalGuidelines(web, store: store);
      expect((await again.get())?.txPowerMax, 22);
      await again.get();
      expect(web.etags, [null, web.etagOf(body)]);
    });

    test('a new rule set replaces the kept one; one of another format does not', () async {
      final store = MemoryChatStore();
      final web = FakeWeb()..answers[nationalGuidelinesUri] = body;
      await NationalGuidelines(web, store: store).get();
      final newer = utf8.encode(jsonEncode({...vectorRules, 'generated': '2027-01-02T00:00:00.000Z'}));
      web.answers[nationalGuidelinesUri] = newer;
      expect((await NationalGuidelines(web, store: store).get())?.generated, DateTime.utc(2027, 1, 2));
      web.answers[nationalGuidelinesUri] = utf8.encode(jsonEncode({...vectorRules, 'format': 2}));
      expect((await NationalGuidelines(web, store: store).get())?.generated, DateTime.utc(2027, 1, 2), reason: 'the kept one stays');
      expect(await store.setting(NationalGuidelines.etagKey), web.etagOf(newer));
    });

    test('a refused fetch gives the kept copy, and the next check asks again', () async {
      final store = MemoryChatStore();
      final web = FakeWeb()..answers[nationalGuidelinesUri] = body;
      await NationalGuidelines(web, store: store).get();
      web.refuse = 503;
      final refused = NationalGuidelines(web, store: store);
      expect((await refused.get())?.radio, europeNarrow);
      await refused.get();
      expect(web.etags.length, 3);
    });

    test('never fetched and offline: no rule set', () async {
      expect(await NationalGuidelines(FakeWeb(), store: MemoryChatStore()).get(), isNull);
    });
  });
}
