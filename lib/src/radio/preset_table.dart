import 'dart:convert';

import 'preset.dart';

/// One set of radio settings a community publishes, with the short name it goes by.
class NamedPreset {
  const NamedPreset({required this.id, required this.label, required this.parameters});

  final String id;
  final String label;
  final RadioParameters parameters;
}

/// A part of a country whose radios are set otherwise than the rest (Hamburg, British Columbia, an
/// Australian state). [presets] is empty where the values are not on record from two sources.
class SubArea {
  const SubArea({required this.name, required this.areas, required this.presets});

  final String name;

  /// ISO 3166-2 codes. Empty where the part has none (Southern California).
  final List<String> areas;
  final List<NamedPreset> presets;
}

/// A channel the country's own community names. A suggestion: the app never joins it by itself.
class SuggestedChannel {
  const SuggestedChannel({required this.name, this.scope});

  final String name;
  final String? scope;
}

/// What is known about one country (assets/presets.json).
class CountryRecord {
  const CountryRecord({
    required this.presets,
    this.subAreas = const [],
    this.scope,
    this.channels = const [],
    required this.sources,
    required this.checked,
  });

  final List<NamedPreset> presets;
  final List<SubArea> subAreas;

  /// The default scope the country's own community documents. Never a parent such as `eu`.
  final String? scope;
  final List<SuggestedChannel> channels;
  final List<String> sources;

  /// YYYY-MM-DD.
  final String checked;

  /// The one preset of the whole country, or null when it has none or several (Portugal, Australia).
  RadioParameters? get national => presets.length == 1 ? presets.single.parameters : null;

  /// Every preset in the record, the country's own first.
  List<NamedPreset> get allPresets => [...presets, for (final area in subAreas) ...area.presets];
}

/// The country records by ISO 3166-1 alpha-2 code.
class PresetTable {
  const PresetTable(this.countries);

  static const PresetTable empty = PresetTable({});

  final Map<String, CountryRecord> countries;

  /// The record for [countryCode], in any case and with spaces around; null when there is none.
  CountryRecord? operator [](String? countryCode) => countries[countryCode?.trim().toUpperCase()];

  /// Reads the file. A record that breaks any rule of [recordProblems] is left out whole, so that a
  /// bad preset can never leave another looking like the only one. A file that is not a schema 1
  /// object gives the empty table: the app then says nothing about radio settings.
  static PresetTable parse(String text) {
    final Object? root;
    try {
      root = jsonDecode(text);
    } on FormatException {
      return empty;
    }
    if (root is! Map || root['schema'] != 1 || root['countries'] is! Map) return empty;
    final countries = <String, CountryRecord>{};
    (root['countries'] as Map).forEach((code, record) {
      if (code is String && recordProblems(code, record).isEmpty) countries[code] = _record(record as Map);
    });
    return PresetTable(countries);
  }
}

/// The table the app uses, read from assets/presets.json at start. Empty until then.
PresetTable presetTable = PresetTable.empty;

/// What is wrong with one record of the file; empty when nothing is. The app leaves out a record with
/// problems, and tool/check_presets.dart prints them.
List<String> recordProblems(String code, Object? record) {
  if (!RegExp(r'^[A-Z]{2}$').hasMatch(code)) return ['$code: not an ISO 3166-1 alpha-2 code'];
  if (record is! Map) return ['$code: not an object'];
  final problems = <String>[];
  final presets = record['presets'];
  if (presets is! List) {
    problems.add('$code: presets is not a list');
  } else {
    problems.addAll(_presetsProblems(code, presets, record['sources']));
  }
  final subAreas = record['sub_areas'] ?? const [];
  if (subAreas is! List) {
    problems.add('$code: sub_areas is not a list');
  } else {
    for (final area in subAreas) {
      final name = area is Map ? area['name'] : null;
      if (name is! String || name.isEmpty) {
        problems.add('$code: a sub-area has no name');
        continue;
      }
      final areas = area['areas'] ?? const [];
      if (areas is! List || areas.any((a) => a is! String || !RegExp('^$code-[A-Z0-9]{1,3}\$').hasMatch(a))) {
        problems.add('$code/$name: areas are not ISO 3166-2 codes of $code');
      }
      final areaPresets = area['presets'] ?? const [];
      if (areaPresets is! List) {
        problems.add('$code/$name: presets is not a list');
      } else {
        problems.addAll(_presetsProblems('$code/$name', areaPresets, area['sources']));
      }
    }
  }
  final sources = record['sources'];
  if (sources is! List || sources.isEmpty || sources.any((s) => !_isUrl(s))) {
    problems.add('$code: sources must be a list of https URLs');
  }
  final checked = record['checked'];
  if (checked is! String || !_isDate(checked)) problems.add('$code: checked is not a YYYY-MM-DD date');
  final scope = record['scope'];
  if (scope != null && !_isCountryScope(scope)) problems.add('$code: scope $scope is not a country scope');
  final channels = record['channels'] ?? const [];
  if (channels is! List) {
    problems.add('$code: channels is not a list');
  } else {
    for (final channel in channels) {
      final name = channel is Map ? channel['name'] : null;
      final channelScope = channel is Map ? channel['scope'] : null;
      if (name is! String || !RegExp(r'^#[a-z0-9-]+$').hasMatch(name)) problems.add('$code: channel $name is not a hashtag name');
      if (channelScope != null && !_isScopeName(channelScope)) problems.add('$code: channel $name has scope $channelScope');
    }
  }
  return problems;
}

/// What is wrong with the whole file; empty when nothing is. Used by tool/check_presets.dart and its test.
List<String> fileProblems(String text) {
  final Object? root;
  try {
    root = jsonDecode(text);
  } on FormatException catch (e) {
    return ['not JSON: ${e.message}'];
  }
  if (root is! Map) return ['not an object'];
  if (root['schema'] != 1) return ['schema is not 1'];
  final countries = root['countries'];
  if (countries is! Map || countries.isEmpty) return ['no countries'];
  return [for (final MapEntry(:key, :value) in countries.entries) ...recordProblems('$key', value)];
}

/// Records older than [months] months on [today], for re-checking. They stay in the file.
List<String> staleRecords(Map<String, Object?> countries, DateTime today, {int months = 6}) {
  final limit = DateTime(today.year, today.month - months, today.day);
  return [
    for (final MapEntry(:key, :value) in countries.entries)
      if (value is Map && value['checked'] is String && _isDate(value['checked'] as String) && DateTime.parse(value['checked'] as String).isBefore(limit))
        key,
  ];
}

/// Two independent sources agreeing on all four values, or no preset at all (operator 2026-12-03).
List<String> _presetsProblems(String where, List presets, Object? sources) {
  if (presets.isEmpty) return const [];
  final problems = <String>[];
  if (sources is! List || sources.where(_isUrl).toSet().length < 2) problems.add('$where: presets need two sources');
  for (final preset in presets) {
    if (preset is! Map || preset['id'] is! String || preset['label'] is! String) {
      problems.add('$where: a preset has no id or label');
      continue;
    }
    final id = preset['id'];
    for (final (field, low, high) in [
      ('freq_khz', 150000, 2500000),
      ('bw_hz', 7000, 500000),
      ('sf', 5, 12),
      ('cr', 5, 8),
    ]) {
      final value = preset[field];
      if (value is! int || value < low || value > high) problems.add('$where/$id: $field $value is outside $low..$high');
    }
  }
  return problems;
}

CountryRecord _record(Map record) => CountryRecord(
  presets: _presets(record['presets'] as List),
  subAreas: [
    for (final area in (record['sub_areas'] ?? const []) as List)
      SubArea(
        name: area['name'] as String,
        areas: [...((area['areas'] ?? const []) as List).cast<String>()],
        presets: _presets((area['presets'] ?? const []) as List),
      ),
  ],
  scope: record['scope'] as String?,
  channels: [
    for (final channel in (record['channels'] ?? const []) as List)
      SuggestedChannel(name: channel['name'] as String, scope: channel['scope'] as String?),
  ],
  sources: [...(record['sources'] as List).cast<String>()],
  checked: record['checked'] as String,
);

List<NamedPreset> _presets(List presets) => [
  for (final preset in presets)
    NamedPreset(
      id: preset['id'] as String,
      label: preset['label'] as String,
      parameters: RadioParameters(
        frequencyKhz: preset['freq_khz'] as int,
        bandwidthHz: preset['bw_hz'] as int,
        spreadingFactor: preset['sf'] as int,
        codingRate: preset['cr'] as int,
      ),
    ),
];

bool _isUrl(Object? value) => value is String && RegExp(r'^https://[^\s/]+\.[^\s]+$').hasMatch(value);

bool _isDate(String value) =>
    RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) && DateTime.tryParse(value)?.toIso8601String().startsWith(value) == true;

/// A region name as the firmware takes it: lower case, digits and `-`, at most 29 bytes.
bool _isScopeName(Object? value) => value is String && RegExp(r'^[a-z0-9-]{1,29}$').hasMatch(value);

/// Parents that span countries. A country default is never one of them
/// (planning/newcomer-app/presets-by-location-20261219.md, gap 4).
const _parentScopes = {'eu', 'europe', 'bx', 'dach', 'na', 'saarlorlux', 'onqc'};

bool _isCountryScope(Object? value) => _isScopeName(value) && !_parentScopes.contains(value);
