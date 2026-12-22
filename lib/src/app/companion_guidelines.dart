import 'dart:convert';

import 'package:flutter/services.dart';

import '../../connector/meshcore_protocol.dart';
import '../firstrun/country_map.dart';
import '../radio/preset.dart';
import '../radio/radio_exception.dart';
import '../radio/radio_session.dart';
import 'national_guidelines.dart';

/// The connected radio held against its county's recommended settings (NEWCOMER-APP-58): the
/// radio settings, the transmit power, the name and the region, the four rows the website's
/// companion check judges (meshcore-regional-template assets/js/configcheck/companion/judge.js,
/// CFG-29d). No rules of its own: the readings become the settings [check] takes for a repeater,
/// so the same `checks` of node-rules.json give the same weights. The region is the radio's
/// default scope, judged as a repeater's home region; the county for the name is the region's,
/// else the one [pickCounty] found.

/// The four rows, in the screen's order.
enum CompanionRow { radio, tx, name, scope }

/// A row's verdict: a rule's [ok], [fault] or [advice]; [info] for a row shown and not judged (a
/// rule set without the rule, a region still being learned); [county] for the name while the
/// county is not known; [absent] for a region the firmware does not say, [unreadable] for one it
/// did not answer.
enum Verdict { ok, fault, advice, info, county, absent, unreadable }

/// What [readCompanionScope] found of the radio's default scope.
enum ScopeReading { ok, absent, unreadable }

/// The word a learning radio holds while it has learned nothing yet.
const String stillLearning = '<auto>';

/// What the check reads of the radio: app start's answer, the board, and the default scope.
class CompanionReadings {
  const CompanionReadings({
    required this.radio,
    required this.txPower,
    required this.name,
    this.board,
    this.scope = ScopeReading.unreadable,
    this.region,
  });

  final RadioParameters radio;
  final int txPower;
  final String name;

  /// The board's name, from device info; null when not known.
  final String? board;
  final ScopeReading scope;

  /// The default scope when [scope] is [ScopeReading.ok]: null for none, [stillLearning] for a
  /// radio still learning one.
  final String? region;
}

/// One row's verdict, what the rule expects (the power, the name's start, the county's region),
/// and for a fault or advice why: `above` or `amplified` for the power, `missing` or `outside` for
/// the region.
class CompanionVerdict {
  const CompanionVerdict(this.verdict, {this.expected = '', this.reason = ''});

  final Verdict verdict;
  final String expected;
  final String reason;
}

Verdict _of(Finding? finding) => switch (finding) {
  null => Verdict.info,
  Finding(weight: Weight.fault) => Verdict.fault,
  Finding(weight: Weight.advice) => Verdict.advice,
  _ => Verdict.ok,
};

/// [readings] against [rules], the county being the region's or else [picked].
Map<CompanionRow, CompanionVerdict> judgeCompanion(Guidelines rules, CompanionReadings readings, {County? picked}) {
  final scoped = readings.scope == ScopeReading.ok;
  RepeaterSettings settings(String? home) => RepeaterSettings(
    radio: readings.radio,
    txPower: readings.txPower,
    name: readings.name,
    board: readings.board,
    hasHomeRegion: scoped,
    homeRegion: home,
  );
  final real = check(rules, settings(scoped ? readings.region : null));
  final own = scoped ? rules.countyFor(readings.region) : null;
  final county = own ?? picked;
  final asIf = county != null && own == null ? check(rules, settings(county.scope)) : real;
  Finding? find(List<Finding> findings, String setting) => findings.where((f) => f.setting == setting).firstOrNull;
  final tx = find(asIf, 'tx_power');
  final name = find(asIf, 'name');
  final home = find(real, 'home_region');
  return {
    CompanionRow.radio: CompanionVerdict(_of(find(asIf, 'radio'))),
    CompanionRow.tx: CompanionVerdict(
      _of(tx),
      expected: tx?.expected ?? '',
      reason: readings.txPower > (rules.txPowerMax ?? readings.txPower) ? 'above' : 'amplified',
    ),
    CompanionRow.name: county == null
        ? const CompanionVerdict(Verdict.county)
        : CompanionVerdict(_of(name), expected: name?.expected ?? ''),
    CompanionRow.scope: switch (readings.scope) {
      ScopeReading.absent => const CompanionVerdict(Verdict.absent),
      ScopeReading.unreadable => const CompanionVerdict(Verdict.unreadable),
      _ when readings.region == stillLearning => CompanionVerdict(Verdict.info, expected: county?.scope ?? ''),
      _ => CompanionVerdict(_of(home), expected: county?.scope ?? '', reason: readings.region == null ? 'missing' : 'outside'),
    },
  };
}

/// Reads [session]'s radio for the check: app start again (so a Fix is read back from the radio,
/// not from what the app sent), the board from the start's device info, and the default scope
/// (command 64; a firmware before version code 11 has none, and one that refuses it is taken for
/// the same). Questions over Bluetooth or USB only: nothing goes on the air. Throws
/// [RadioException] when the radio does not answer app start.
Future<CompanionReadings> readCompanion(RadioSession session) async {
  final self = await session.reread();
  final device = session.deviceInfo;
  var scope = ScopeReading.absent;
  String? region;
  if (device == null || device.firmwareVersionCode >= 11) {
    try {
      final answer = await session.request(buildGetDefaultFloodScopeFrame(), expect: const {respCodeDefaultFloodScope});
      region = parseDefaultFloodScopeFrame(answer)?.name;
      scope = ScopeReading.ok;
    } on RadioRefused {
      scope = ScopeReading.absent;
    } on RadioException {
      scope = ScopeReading.unreadable;
    }
  }
  final board = device?.model.trim() ?? '';
  return CompanionReadings(
    radio: RadioParameters.of(self),
    txPower: self.txPower,
    name: self.name,
    board: board.isEmpty ? null : board,
    scope: scope,
    region: region,
  );
}

/// The value a Fix of [row] writes, or null when there is none: only for a fault, and only a value
/// the county rule allows ([allowed]). The website's Mend (companion/mend.js) offers the same.
Object? fixFor(Guidelines rules, CompanionReadings readings, CompanionRow row, {County? picked}) {
  final judged = judgeCompanion(rules, readings, picked: picked)[row]!;
  if (judged.verdict != Verdict.fault) return null;
  final county = _county(rules, readings, picked);
  final Object? value = switch (row) {
    CompanionRow.radio => rules.radio,
    CompanionRow.tx => int.tryParse(judged.expected),
    CompanionRow.name => county?.suggestedName(readings.name),
    CompanionRow.scope => judged.expected.isEmpty ? null : judged.expected,
  };
  return value != null && allowed(rules, readings, row, value, picked: picked) ? value : null;
}

County? _county(Guidelines rules, CompanionReadings readings, County? picked) =>
    (readings.scope == ScopeReading.ok ? rules.countyFor(readings.region) : null) ?? picked;

/// The guard, checked again before every write: is [value] one the county rule allows for [row]?
bool allowed(Guidelines rules, CompanionReadings readings, CompanionRow row, Object value, {County? picked}) {
  final county = _county(rules, readings, picked);
  switch (row) {
    case CompanionRow.radio:
      return value == rules.radio;
    case CompanionRow.tx:
      final limits = [?rules.txPowerMax, ?rules.boardLimit(readings.board)];
      return value is int && limits.isNotEmpty && value >= 1 && limits.every((top) => value <= top);
    case CompanionRow.name:
      return value is String &&
          county != null &&
          county.nameFollows(value) &&
          value == value.trim() &&
          utf8.encode(value).length <= 31 &&
          !value.codeUnits.any((c) => c < 0x20);
    case CompanionRow.scope:
      return county != null && value == county.scope && utf8.encode(value as String).length <= 30;
  }
}

/// Where the county the check uses came from.
enum CountySource { region, picked, radio, phone, none }

/// The county by its SCB code: the radio's region's when it lies in one, else the owner's pick,
/// else the radio's own position, else the phone's last position, each looked up in [map]. Null
/// with [CountySource.none] when none of them gives one. A position never leaves the phone.
({String? code, CountySource source}) pickCounty(
  Guidelines rules, {
  String? region,
  String? picked,
  (double, double)? radioAt,
  (double, double)? phoneAt,
  CountryMap? map,
}) {
  final own = rules.countyFor(region);
  if (own != null) {
    for (final MapEntry(:key, :value) in rules.counties.entries) {
      if (identical(value, own)) return (code: key, source: CountySource.region);
    }
  }
  if (picked != null && rules.counties.containsKey(picked)) return (code: picked, source: CountySource.picked);
  for (final (at, source) in [(radioAt, CountySource.radio), (phoneAt, CountySource.phone)]) {
    // A radio with no position says 0, 0: in no county.
    if (at == null || map == null) continue;
    final code = map.countryAt(at.$1, at.$2, near: countyNear);
    if (code != null && rules.counties.containsKey(code)) return (code: code, source: source);
  }
  return (code: null, source: CountySource.none);
}

/// A point in no county takes the nearest within 15 km, in degrees of latitude: the shapes are
/// coarse at the coast. The website's distance (configcheck/position.js COAST_KM).
const double countyNear = 15 / 111.2;

CountryMap? _counties;

/// The county shapes built into the app (assets/counties.json, scripts/make-county-map.py).
Future<CountryMap> countyMap() async => _counties ??= CountryMap.parse(await rootBundle.loadString('assets/counties.json'));
