import 'dart:convert';

import '../radio/preset.dart';
import 'app_update.dart' show UpdateWeb;

/// Where the national guidelines for repeaters are published (meshcoresverige.se,
/// scripts/node-rules.mjs, `format: 1`).
final Uri nationalGuidelinesUri = Uri.parse('https://meshcoresverige.se/data/node-rules.json');

/// A finding's weight, as the guidelines' `checks` give it: a fault is red and offered a Fix, as is
/// advice, in yellow.
enum Weight { fault, advice }

/// The national part of the guidelines, and which difference is a fault and which advice.
class Guidelines {
  const Guidelines({
    required this.generated,
    required this.radio,
    required this.radioName,
    required this.pathHashMode,
    required this.defaultRegion,
    required this.floodMaxUnscoped,
    required this.checks,
  });

  /// When the rule set was built, the date the screen gives.
  final DateTime generated;
  final RadioParameters radio;
  final String radioName;
  final int pathHashMode;
  final String defaultRegion;
  final int floodMaxUnscoped;

  /// `checks` as published: per setting, per finding, "fault" or "advice".
  final Map<String, Map<String, String>> checks;

  /// Null for anything but a format 1 rule set with the national values this app checks.
  static Guidelines? parse(List<int> bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map || json['format'] != 1) return null;
      final national = json['national'] as Map;
      final radio = national['radio'] as Map;
      final checks = <String, Map<String, String>>{
        for (final MapEntry(:key, :value) in (json['checks'] as Map).entries)
          if (value is Map) '$key': {for (final e in value.entries) '${e.key}': '${e.value}'},
      };
      return Guidelines(
        generated: DateTime.parse(json['generated'] as String),
        radio: RadioParameters(
          frequencyKhz: ((radio['freq'] as num) * 1000).round(),
          bandwidthHz: ((radio['bw'] as num) * 1000).round(),
          spreadingFactor: (radio['sf'] as num).toInt(),
          codingRate: (radio['cr'] as num).toInt(),
        ),
        radioName: (radio['preset'] as String?) ?? '',
        pathHashMode: (national['path_hash_mode'] as num).toInt(),
        defaultRegion: national['default_region'] as String,
        floodMaxUnscoped: (national['flood_max_unscoped'] as num).toInt(),
        checks: checks,
      );
    } on Object {
      return null;
    }
  }

  Weight? _weight(String setting, String finding) => switch (checks[setting]?[finding]) {
    'fault' => Weight.fault,
    'advice' => Weight.advice,
    _ => null,
  };
}

/// The settings a check reads from a repeater. Null is a setting the repeater did not give.
class RepeaterSettings {
  const RepeaterSettings({this.radio, this.pathHashMode, this.defaultRegion, this.hasDefaultRegion = false, this.floodMaxUnscoped});

  final RadioParameters? radio;
  final int? pathHashMode;

  /// The default region; null with [hasDefaultRegion] is "none".
  final String? defaultRegion;
  final bool hasDefaultRegion;
  final int? floodMaxUnscoped;
}

/// One setting held against the guidelines.
class Finding {
  const Finding(this.setting, {this.weight, this.fix = const [], this.restart = false});

  /// `radio`, `path_hash_mode`, `default_region` or `flood_max_unscoped`: the guidelines' names.
  final String setting;

  /// Null when it follows the guidelines.
  final Weight? weight;

  /// The lines that mend it, empty when the app offers none (the radio: a repeater the phone
  /// reaches is on the phone's radio, so its radio is the owner's to change by hand).
  final List<String> fix;

  /// The fix works only after a restart.
  final bool restart;
}

/// [settings] against [rules]: one finding per setting the repeater gave, in the screen's order.
/// Not checked here: the home region, the regions list, the Observer map code and the name, which
/// need the repeater's county.
List<Finding> check(Guidelines rules, RepeaterSettings settings) => [
  if (settings.pathHashMode case final mode?)
    Finding(
      'path_hash_mode',
      weight: mode == rules.pathHashMode ? null : (rules._weight('path_hash_mode', '$mode') ?? rules._weight('path_hash_mode', 'differs')),
      fix: ['set path.hash.mode ${rules.pathHashMode}'],
      restart: true,
    ),
  if (settings.hasDefaultRegion)
    Finding(
      'default_region',
      weight: settings.defaultRegion == rules.defaultRegion ? null : rules._weight('default_region', 'differs'),
      fix: ['region default ${rules.defaultRegion}', 'region save'],
    ),
  if (settings.floodMaxUnscoped case final hops?)
    Finding(
      'flood_max_unscoped',
      weight: hops == rules.floodMaxUnscoped ? null : rules._weight('flood_max_unscoped', 'differs'),
      fix: ['set flood.max.unscoped ${rules.floodMaxUnscoped}'],
    ),
  if (settings.radio case final radio?)
    Finding('radio', weight: radio == rules.radio ? null : rules._weight('radio', 'differs')),
];

/// The guidelines, fetched once a run through the app's one anonymous web reader ([UpdateWeb],
/// the update check's): a GET with no account and nothing of the phone's in it. Without a reader
/// (and in tests that give none) there are none, and the card shows no check.
class NationalGuidelines {
  NationalGuidelines(this._web);

  final UpdateWeb? _web;
  Future<Guidelines?>? _fetch;

  Future<Guidelines?> get() {
    final web = _web;
    if (web == null) return Future.value();
    return _fetch ??= web.read(nationalGuidelinesUri).then((bytes) {
      final rules = bytes == null ? null : Guidelines.parse(bytes);
      if (rules == null) _fetch = null; // offline now is not offline for the whole run
      return rules;
    });
  }
}
