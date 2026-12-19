import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/preset.dart';
import 'package:stafett/src/radio/preset_table.dart';

const narrow = {'id': 'eu-narrow', 'label': 'EU/UK Narrow', 'freq_khz': 869618, 'bw_hz': 62500, 'sf': 8, 'cr': 8};
const twoSources = ['https://a.example/x', 'https://b.example/y'];

Map<String, Object?> record({List<Object?> presets = const [narrow], Object? sources = twoSources, Object? checked = '2026-12-19', Object? scope, List<Object?>? subAreas, List<Object?>? channels}) => {
  'presets': presets,
  'sources': sources,
  'checked': ?checked,
  'scope': ?scope,
  'sub_areas': ?subAreas,
  'channels': ?channels,
};

String file(Map<String, Object?> countries) => jsonEncode({'schema': 1, 'countries': countries});

Map<String, Object?> preset(Map<String, Object?> changes) => {...narrow, ...changes};

void main() {
  group('the parser', () {
    test('reads a good record whole', () {
      final table = PresetTable.parse(file({
        'SE': record(scope: 'se', channels: [{'name': '#test-se', 'scope': 'se'}], subAreas: [
          {'name': 'Gotland', 'areas': ['SE-I'], 'presets': [], 'note': 'n'},
        ]),
      }));
      final se = table['se']!;
      expect(se.national, europeNarrow);
      expect(se.presets.single.label, 'EU/UK Narrow');
      expect(se.scope, 'se');
      expect(se.channels.single.name, '#test-se');
      expect(se.channels.single.scope, 'se');
      expect(se.subAreas.single.areas, ['SE-I']);
      expect(se.sources, twoSources);
      expect(se.checked, '2026-12-19');
    });

    test('a bad record is left out, and the good ones stay', () {
      final table = PresetTable.parse(file({'SE': record(), 'FI': record(sources: ['https://a.example/x'])}));
      expect(table.countries.keys, ['SE']);
    });

    test('a bad preset leaves out the whole record, never only the preset', () {
      final table = PresetTable.parse(file({'PT': record(presets: [narrow, preset({'sf': 13})])}));
      expect(table['PT'], isNull);
    });

    test('not JSON, another schema or no countries: the empty table', () {
      for (final text in ['', '{', '[]', jsonEncode({'schema': 2, 'countries': {'SE': record()}}), jsonEncode({'schema': 1})]) {
        expect(PresetTable.parse(text).countries, isEmpty, reason: text);
      }
    });

    test('a country with no preset needs no sources for one, but still a source and a date', () {
      expect(recordProblems('NO', record(presets: [], sources: ['https://a.example/x'], scope: 'no')), isEmpty);
      expect(recordProblems('NO', record(presets: [], sources: [])), isNotEmpty);
    });
  });

  group('the rules', () {
    List<String> problems(Map<String, Object?> r, [String code = 'SE']) => recordProblems(code, r);

    test('a code is two capital letters', () {
      expect(problems(record(), 'se'), isNotEmpty);
      expect(problems(record(), 'SWE'), isNotEmpty);
      expect(problems(record(), 'SE'), isEmpty);
    });

    test('a preset needs two different https sources', () {
      expect(problems(record(sources: ['https://a.example/x'])), isNotEmpty);
      expect(problems(record(sources: ['https://a.example/x', 'https://a.example/x'])), isNotEmpty);
      expect(problems(record(sources: ['https://a.example/x', 'http://b.example/y'])), isNotEmpty);
      expect(problems(record(sources: 'https://a.example/x')), isNotEmpty);
    });

    test('a sub-area preset needs two sources of its own', () {
      final one = {'name': 'A', 'areas': ['SE-I'], 'presets': [narrow], 'sources': ['https://a.example/x']};
      final two = {...one, 'sources': twoSources};
      expect(problems(record(subAreas: [one])), isNotEmpty);
      expect(problems(record(subAreas: [two])), isEmpty);
    });

    test('values in the firmware ranges: 150-2500 MHz, 7-500 kHz, SF 5-12, CR 5-8', () {
      final edges = {
        'freq_khz': (150000, 2500000),
        'bw_hz': (7000, 500000),
        'sf': (5, 12),
        'cr': (5, 8),
      };
      edges.forEach((field, range) {
        final (low, high) = range;
        expect(problems(record(presets: [preset({field: low})])), isEmpty, reason: '$field $low');
        expect(problems(record(presets: [preset({field: high})])), isEmpty, reason: '$field $high');
        expect(problems(record(presets: [preset({field: low - 1})])), isNotEmpty, reason: '$field ${low - 1}');
        expect(problems(record(presets: [preset({field: high + 1})])), isNotEmpty, reason: '$field ${high + 1}');
        expect(problems(record(presets: [preset({field: '$low'})])), isNotEmpty, reason: '$field as text');
      });
    });

    test('a checked date is present and real', () {
      expect(problems(record(checked: null)), isNotEmpty);
      expect(problems(record(checked: '2026-02-30')), isNotEmpty);
      expect(problems(record(checked: '19 Dec 2026')), isNotEmpty);
    });

    test('a scope is a region name and never a parent', () {
      expect(problems(record(scope: 'eu')), isNotEmpty);
      expect(problems(record(scope: 'europe')), isNotEmpty);
      expect(problems(record(scope: 'SE')), isNotEmpty);
      expect(problems(record(scope: 'ioi')), isEmpty);
    });

    test('channels are hashtag names; sub-area codes belong to the country', () {
      expect(problems(record(channels: [{'name': 'norge'}])), isNotEmpty);
      expect(problems(record(subAreas: [{'name': 'A', 'areas': ['NO-03'], 'presets': []}])), isNotEmpty);
    });

    test('a record checked more than six months ago is listed for re-checking', () {
      final countries = {'SE': record(checked: '2026-06-18'), 'FI': record(checked: '2026-06-20')};
      expect(staleRecords(countries, DateTime(2026, 12, 19)), ['SE']);
    });
  });

  group('the shipped file', () {
    final text = File('assets/presets.json').readAsStringSync();

    test('passes the check (tool/check_presets.dart)', () {
      expect(fileProblems(text), isEmpty);
      expect(fileProblems('{"schema": 1, "countries": {"SE": {"presets": []}}}'), isNotEmpty);
    });

    test('every record reaches the app', () {
      expect(PresetTable.parse(text).countries.length, (jsonDecode(text)['countries'] as Map).length);
    });

    test('the 23 countries with two sources have a preset, and no other does', () {
      final table = PresetTable.parse(text);
      const confirmed = ['SE', 'FI', 'DK', 'CH', 'DE', 'AT', 'NL', 'BE', 'LU', 'FR', 'PL', 'CZ', 'SK', 'SI', 'BG', 'LV', 'IE', 'GB', 'PT', 'US', 'CA', 'BR', 'CR'];
      expect(table.countries.keys.where((c) => table[c]!.presets.isNotEmpty), unorderedEquals(confirmed));
    });

    test('scopes only where the community documents a default', () {
      final table = PresetTable.parse(text);
      final scopes = {for (final MapEntry(:key, :value) in table.countries.entries) if (value.scope != null) key: value.scope};
      expect(scopes, {'SE': 'se', 'NO': 'no', 'FI': 'fi', 'DK': 'dk', 'CH': 'ch', 'NL': 'nl', 'BE': 'be', 'CZ': 'cz', 'SK': 'sk', 'SI': 'si', 'BG': 'bg', 'IE': 'ioi'});
    });
  });
}
