import 'dart:convert';

import '../radio/preset.dart';
import '../store/chat_store.dart';
import 'app_update.dart' show UpdateWeb;

/// Where the national guidelines for repeaters are published (meshcoresverige.se,
/// scripts/node-rules.mjs, `format: 1`).
final Uri nationalGuidelinesUri = Uri.parse('https://meshcoresverige.se/data/node-rules.json');

/// A finding's weight, as the guidelines' `checks` give it: a fault is red and offered a Fix, as is
/// advice, in yellow.
enum Weight { fault, advice }

/// One county of the guidelines (`counties`, by SCB code): what a repeater there is expected to be
/// set to.
class County {
  const County({
    required this.scope,
    required this.iata,
    required this.homeRegions,
    required this.municipalityPrefix,
    required this.namePrefixes,
    this.name = '',
  });

  /// "Jönköpings län", for the owner to pick the county by.
  final String name;

  /// The county's region, which is also the home region the guidelines expect: "se-jkp".
  final String scope;

  /// The Observer's map code: "JKG".
  final String iata;

  /// The county's region and its local regions: a home region outside them, and outside the
  /// municipality regions, is not in this county.
  final List<String> homeRegions;

  /// "se" and the SCB code: a municipality region such as se0680 is inside the county.
  final String municipalityPrefix;

  /// The starts a name may have: "SE-JKP" and "SE06" give `SE-JKP-<place>` and `SE06-<place>`.
  final List<String> namePrefixes;

  /// Whether [region] is this county's region, one of its local regions, or one of its municipalities.
  bool holds(String region) =>
      scope == region ||
      homeRegions.contains(region) ||
      (municipalityPrefix.isNotEmpty && region.startsWith(municipalityPrefix) && region.length > municipalityPrefix.length);

  /// Whether [name] starts with one of [namePrefixes], a dash, and something after it.
  bool nameFollows(String name) {
    final upper = name.trim().toUpperCase();
    return namePrefixes.any((prefix) => upper.startsWith('$prefix-') && upper.length > prefix.length + 1);
  }

  /// A name on the pattern for [name]: the first prefix in front of its place part, at most the
  /// firmware's 31 characters. The same rule as mccontrol's Verify settings (jobs/verify.js).
  String suggestedName(String name) {
    final trimmed = name.trim();
    final place = trimmed.replaceFirst(RegExp(r'^SE[^-]*-(?:[A-ZÅÄÖ0-9]{2,4}-)?', caseSensitive: false), '');
    final suggestion = '${namePrefixes.first}-${place.isEmpty ? trimmed : place}';
    return suggestion.length > 31 ? suggestion.substring(0, 31) : suggestion;
  }

  /// Null for an entry without a region of the `se…` form.
  static County? parse(Object? json) {
    if (json is! Map) return null;
    final scope = '${json['scope'] ?? ''}'.trim().toLowerCase();
    if (!RegExp(r'^se[0-9a-z-]*$').hasMatch(scope)) return null;
    List<String> strings(Object? list) => list is List ? [for (final item in list) '$item'] : const [];
    final prefixes = strings(json['name_prefixes']).map((p) => p.toUpperCase()).toList();
    return County(
      scope: scope,
      iata: '${json['iata'] ?? ''}'.toUpperCase(),
      homeRegions: strings(json['home_regions']).map((r) => r.toLowerCase()).toList(),
      municipalityPrefix: '${json['municipality_prefix'] ?? ''}'.toLowerCase(),
      namePrefixes: prefixes.isEmpty ? [scope.toUpperCase()] : prefixes,
      name: '${json['name'] ?? ''}',
    );
  }
}

/// The national part of the guidelines, the counties, and which difference is a fault and which
/// advice.
class Guidelines {
  const Guidelines({
    required this.generated,
    required this.radio,
    required this.radioName,
    required this.pathHashMode,
    required this.defaultRegion,
    required this.floodMaxUnscoped,
    required this.checks,
    this.regions = const [],
    this.counties = const {},
    this.txPowerMax,
    this.amplifiedBoards = const {},
    this.floodAdvertInterval,
    this.floodAdvertRange,
    this.advertInterval,
    this.loopDetect,
    this.rxGain,
    this.rxGainOffBoards = const [],
    this.observerPresets = const [],
    this.clockSlackMinutes,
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

  /// The regions every repeater allows besides its county's: "*" (no region), "eu", "europe", "se".
  final List<String> regions;

  /// By SCB code. Empty when the rule set has none: then nothing that needs the county is checked.
  final Map<String, County> counties;

  /// The highest TX power in dBm (`tx_power_max`); null in a rule set without it, and then TX
  /// power is not checked.
  final int? txPowerMax;

  /// Boards with an amplifier, by the name `board` answers, and the TX power that keeps them inside
  /// the limit (`amplified_boards`: {"Heltec V4": 16}).
  final Map<String, int> amplifiedBoards;

  /// The hours between adverts to the whole mesh (`flood_advert_interval`), and the range outside
  /// which it is a fault (`flood_advert_interval_range`). Null: not checked.
  final int? floodAdvertInterval;
  final (int, int)? floodAdvertRange;

  /// The minutes between adverts to the radios near it (`advert_interval`: 0, off). Null: not checked.
  final int? advertInterval;

  /// The loop detection mode (`loop_detect`: "moderate"); null: not checked.
  final String? loopDetect;

  /// The receive gain (`rx_gain`: "on"), and the boards whose maker wants it off
  /// (`rx_gain_off_boards`: ["Station G2", "Station G3"]). Null: not checked.
  final String? rxGain;
  final List<String> rxGainOffBoards;

  /// The site's own MQTT presets, lower case (`observer_presets`: ["meshat.se", "mccontrol"]). Empty:
  /// an Observer's MQTT slots are not checked.
  final List<String> observerPresets;

  /// How many minutes wrong a repeater's clock may be; null when the rule set does not say.
  final int? clockSlackMinutes;

  /// The TX power that stays inside the limit on [board], when its amplifier is in the rule set: the
  /// board's name is the rule's, or starts with it and goes on after a space or a dot ("Heltec V4.3
  /// TFT" is a Heltec V4, "Heltec V40" is not). The same rule as the site's (boardLimit in judge.js).
  int? boardLimit(String? board) {
    for (final MapEntry(:key, :value) in amplifiedBoards.entries) {
      if (_boardIs(key, board)) return value;
    }
    return null;
  }

  /// The receive gain [board] should have: off on a board in [rxGainOffBoards] (the same board-name
  /// match as [boardLimit]), else [rxGain].
  String? rxGainFor(String? board) => rxGainOffBoards.any((name) => _boardIs(name, board)) ? 'off' : rxGain;

  static bool _boardIs(String name, String? board) {
    final b = board?.trim().toLowerCase() ?? '';
    final n = name.toLowerCase();
    return b.isNotEmpty && (b == n || (b.startsWith(n) && b.length > n.length && (b[n.length] == ' ' || b[n.length] == '.')));
  }

  /// The county whose region, local regions or municipalities hold [homeRegion]; null for none.
  /// The same rule as mccontrol's Verify settings (countyFor in jobs/verify.js).
  County? countyFor(String? homeRegion) {
    final region = homeRegion?.trim().toLowerCase() ?? '';
    if (region.isEmpty) return null;
    for (final county in counties.values) {
      if (county.scope == region || county.homeRegions.contains(region)) return county;
    }
    for (final county in counties.values) {
      if (county.holds(region)) return county;
    }
    return null;
  }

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
        regions: [for (final region in (national['regions'] as List?) ?? const []) '$region'.toLowerCase()],
        counties: {
          if (json['counties'] case final Map all)
            for (final MapEntry(:key, :value) in all.entries) '$key': ?County.parse(value),
        },
        txPowerMax: switch (national['tx_power_max']) {
          final num n => n.toInt(),
          _ => null,
        },
        amplifiedBoards: {
          if (national['amplified_boards'] case final Map boards)
            for (final MapEntry(:key, :value) in boards.entries)
              if (value is num) '$key': value.toInt(),
        },
        floodAdvertInterval: switch (national['flood_advert_interval']) {
          final num n => n.toInt(),
          _ => null,
        },
        floodAdvertRange: switch (national['flood_advert_interval_range']) {
          [final num lo, final num hi] => (lo.toInt(), hi.toInt()),
          _ => null,
        },
        advertInterval: switch (national['advert_interval']) {
          final num n => n.toInt(),
          _ => null,
        },
        loopDetect: switch (national['loop_detect']) {
          final String mode => mode,
          _ => null,
        },
        rxGain: switch (national['rx_gain']) {
          final String gain => gain,
          _ => null,
        },
        rxGainOffBoards: [for (final board in (national['rx_gain_off_boards'] as List?) ?? const []) '$board'],
        clockSlackMinutes: (national['clock_slack_minutes'] as num?)?.toInt(),
        observerPresets: [for (final preset in (national['observer_presets'] as List?) ?? const []) '$preset'.toLowerCase()],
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
  const RepeaterSettings({
    this.radio,
    this.pathHashMode,
    this.defaultRegion,
    this.hasDefaultRegion = false,
    this.floodMaxUnscoped,
    this.homeRegion,
    this.hasHomeRegion = false,
    this.allowedRegions,
    this.name,
    this.observerIata,
    this.txPower,
    this.board,
    this.floodAdvertInterval,
    this.advertInterval,
    this.loopDetect,
    this.rxGain,
    this.mqttSlots,
    this.remoteControl,
    this.ownerInfo,
    this.clockOff,
  });

  final RadioParameters? radio;
  final int? pathHashMode;

  /// The default region; null with [hasDefaultRegion] is "none".
  final String? defaultRegion;
  final bool hasDefaultRegion;
  final int? floodMaxUnscoped;

  /// The home region; null with [hasHomeRegion] is "none" (`region home` answered `*`).
  final String? homeRegion;
  final bool hasHomeRegion;

  /// The regions whose floods the repeater lets through, `*` for messages with no region.
  final List<String>? allowedRegions;
  final String? name;

  /// The Observer's map code (`get mqtt.iata`), "" when not set; null on a repeater that is no
  /// Observer.
  final String? observerIata;

  /// The TX power in dBm (`get tx`).
  final int? txPower;

  /// The board's name as `board` answers it ("Heltec V4.3 TFT"); null when not read.
  final String? board;

  /// Hours between adverts to the whole mesh (`get flood.advert.interval`), 0 for off.
  final int? floodAdvertInterval;

  /// Minutes between adverts to the radios near it (`get advert.interval`), 0 for off.
  final int? advertInterval;

  /// The loop detection mode (`get loop.detect`): off, minimal, moderate or strict.
  final String? loopDetect;

  /// The receive gain (`get radio.rxgain`): on or off.
  final String? rxGain;

  /// An Observer's six MQTT slots, the preset of each (`get mqtt1.preset` … `get mqtt6.preset`),
  /// null for a slot not read; null on a repeater that is no Observer.
  final List<String?>? mqttSlots;

  /// The owner's contact text (`get owner.info`), "" when empty; null when not read.
  final String? ownerInfo;

  /// How many seconds the repeater's clock is ahead of the right time, negative when behind; null
  /// when not known.
  final int? clockOff;

  /// Whether remote control is on (`get cmd`) and whether it has an owner key (`get cmd.pubkey`).
  /// The key itself is never kept.
  final ({bool on, bool key})? remoteControl;

  /// These settings with some of them replaced: what a fix leaves.
  RepeaterSettings copyWith({
    int? pathHashMode,
    String? defaultRegion,
    int? floodMaxUnscoped,
    List<String>? allowedRegions,
    String? name,
    int? txPower,
    int? floodAdvertInterval,
    int? advertInterval,
    String? loopDetect,
    String? rxGain,
    int? clockOff,
  }) =>
      RepeaterSettings(
        radio: radio,
        pathHashMode: pathHashMode ?? this.pathHashMode,
        defaultRegion: defaultRegion ?? this.defaultRegion,
        hasDefaultRegion: hasDefaultRegion,
        floodMaxUnscoped: floodMaxUnscoped ?? this.floodMaxUnscoped,
        homeRegion: homeRegion,
        hasHomeRegion: hasHomeRegion,
        allowedRegions: allowedRegions ?? this.allowedRegions,
        name: name ?? this.name,
        observerIata: observerIata,
        txPower: txPower ?? this.txPower,
        board: board,
        floodAdvertInterval: floodAdvertInterval ?? this.floodAdvertInterval,
        advertInterval: advertInterval ?? this.advertInterval,
        loopDetect: loopDetect ?? this.loopDetect,
        rxGain: rxGain ?? this.rxGain,
        mqttSlots: mqttSlots,
        remoteControl: remoteControl,
        ownerInfo: ownerInfo,
        clockOff: clockOff ?? this.clockOff,
      );
}

/// One setting held against the guidelines.
class Finding {
  const Finding(this.setting, {this.weight, this.fix = const [], this.restart = false, this.expected = '', this.extra = const []});

  /// `home_region`, `regions`, `path_hash_mode`, `default_region`, `flood_max_unscoped`, `name`,
  /// `observer_iata`, `radio`, `tx_power`, `flood_advert_interval`, `advert_interval`,
  /// `loop_detect`, `rx_gain`, `mqtt_slots`, `remote_control`, `owner_info` or `clock`: the guidelines' names.
  final String setting;

  /// What the guidelines expect, for the settings that need the county: the county's region, the
  /// regions, the name's start, the map code; and the TX power and advert interval the fix sets.
  /// Empty for the others, and for a home region in no county.
  final String expected;

  /// Allowed regions the guidelines do not name (advice, with no fix: the owner may have a reason).
  final List<String> extra;

  /// Null when it follows the guidelines.
  final Weight? weight;

  /// The lines that mend it, empty when the app offers none (the radio: a repeater the phone
  /// reaches is on the phone's radio, so its radio is the owner's to change by hand).
  final List<String> fix;

  /// The fix works only after a restart.
  final bool restart;
}

/// [settings] against [rules]: one finding per setting the repeater gave, in the screen's order.
///
/// The county is the one the home region lies in. The settings that need it (the allowed regions,
/// the name, the Observer's map code) are checked only when it is known, and each only when the
/// rule set's `checks` names it; none of them when the rule set has no counties. The rules are
/// mccontrol's Verify settings' (jobs/verify.js):
/// - home region: none is `missing`, one in no county `outside`. No fix: the county is not known;
/// - allowed regions: the national ones and the county's, each missing one put in the guides' tree
///   (`region put <name> <parent>`, `region allowf *`) and saved; regions outside the county are
///   `extra`, advice with no fix;
/// - name: `SE-<county>-<place>` or `SE<SCB>-<place>`; the fix is a suggested name;
/// - map code: the county's, one not set being a fault too; never mended from afar (operator 2026-11-30). Not checked in a county
///   with no code.
///
/// Then the CFG-1 checks, each only when the rule set has its national value and its `checks`:
/// - TX power: above `tx_power_max` is `above`; on a board in `amplified_boards`, above its value is
///   `amplified`. The fix sets the board's value, else the maximum;
/// - advert interval: outside `flood_advert_interval_range` is `outside`, inside but not
///   `flood_advert_interval` is `differs`;
/// - advert to the radios near it: any other interval than `advert_interval` is `differs`;
/// - loop detection: any other mode than `loop_detect` is `differs`;
/// - receive gain: `rx_gain`, off on a board in `rx_gain_off_boards`; the other value is `differs`;
/// - MQTT slots: a preset that is not none, not custom and not in `observer_presets` is `outside`,
///   advice with no fix, each such slot named in `extra` ("mqtt2 analyzer-eu");
/// - remote control: on with no owner key is `no_key`. No fix: the key is the owner's to give;
/// - owner contact: empty (or only spaces) is `empty`. No fix: only the owner knows what to write;
/// - clock: more than `clock_slack_minutes` off is `ahead` or `behind`. No fix line here: the line that
///   sets it holds the time it is sent, and the firmware refuses to set a clock back.
///
/// The site's judge (meshcore-regional-template assets/js/configcheck/judge.js) mirrors this, and
/// the shared vectors (test/data/node-rules-vectors.json) pin both.
List<Finding> check(Guidelines rules, RepeaterSettings settings) {
  final county = rules.countyFor(settings.homeRegion);
  return [
    if (rules.counties.isNotEmpty && settings.hasHomeRegion && rules.checks.containsKey('home_region'))
      Finding(
        'home_region',
        weight: county != null ? null : rules._weight('home_region', settings.homeRegion == null ? 'missing' : 'outside'),
        expected: county?.scope ?? '',
      ),
    if (settings.allowedRegions case final have? when county != null && rules.checks.containsKey('regions'))
      _regions(rules, county, have),
    ..._national(rules, settings),
    if (settings.name case final name? when county != null && rules.checks.containsKey('name'))
      Finding(
        'name',
        weight: county.nameFollows(name) ? null : rules._weight('name', 'pattern'),
        fix: ['set name ${county.suggestedName(name)}'],
        expected: '${county.namePrefixes.first}-<place>',
      ),
    if (settings.observerIata case final iata? when county != null && county.iata.isNotEmpty && rules.checks.containsKey('observer_iata'))
      Finding('observer_iata', weight: iata == county.iata ? null : rules._weight('observer_iata', 'differs'), expected: county.iata),
    if (settings.radio case final radio?)
      Finding('radio', weight: radio == rules.radio ? null : rules._weight('radio', 'differs')),
    ..._cfg1(rules, settings),
    if (settings.ownerInfo case final text? when rules.checks.containsKey('owner_info'))
      Finding('owner_info', weight: text.trim().isNotEmpty ? null : rules._weight('owner_info', 'empty')),
    if ((settings.clockOff, rules.clockSlackMinutes) case (final off?, final minutes?) when rules.checks.containsKey('clock'))
      Finding(
        'clock',
        weight: off > minutes * 60
            ? rules._weight('clock', 'ahead')
            : off < -minutes * 60
            ? rules._weight('clock', 'behind')
            : null,
        expected: '$minutes',
      ),
  ];
}

/// TX power, the advert intervals, loop detection, receive gain, the MQTT slots and remote control
/// (CFG-1, F20).
List<Finding> _cfg1(Guidelines rules, RepeaterSettings settings) {
  final limit = rules.boardLimit(settings.board);
  return [
    if ((settings.txPower, rules.txPowerMax) case (final tx?, final max?) when rules.checks.containsKey('tx_power'))
      Finding(
        'tx_power',
        weight: tx > max ? rules._weight('tx_power', 'above') : (limit != null && tx > limit ? rules._weight('tx_power', 'amplified') : null),
        fix: ['set tx ${limit ?? max}'],
        expected: '${limit ?? max}',
      ),
    if ((settings.floodAdvertInterval, rules.floodAdvertInterval) case (final hours?, final want?)
        when rules.checks.containsKey('flood_advert_interval'))
      Finding(
        'flood_advert_interval',
        weight: switch (rules.floodAdvertRange ?? (hours, hours)) {
          (final lo, final hi) when hours < lo || hours > hi => rules._weight('flood_advert_interval', 'outside'),
          _ => hours != want ? rules._weight('flood_advert_interval', 'differs') : null,
        },
        fix: ['set flood.advert.interval $want'],
        expected: '$want',
      ),
    if ((settings.advertInterval, rules.advertInterval) case (final minutes?, final want?) when rules.checks.containsKey('advert_interval'))
      Finding(
        'advert_interval',
        weight: minutes == want ? null : rules._weight('advert_interval', 'differs'),
        fix: ['set advert.interval $want'],
        expected: '$want',
      ),
    if ((settings.loopDetect, rules.loopDetect) case (final mode?, final want?) when rules.checks.containsKey('loop_detect'))
      Finding(
        'loop_detect',
        weight: mode == want ? null : rules._weight('loop_detect', 'differs'),
        fix: ['set loop.detect $want'],
        expected: want,
      ),
    if ((settings.rxGain, rules.rxGainFor(settings.board)) case (final gain?, final want?) when rules.checks.containsKey('rx_gain'))
      Finding(
        'rx_gain',
        weight: gain == want ? null : rules._weight('rx_gain', 'differs'),
        fix: ['set radio.rxgain $want'],
        expected: want,
      ),
    if (settings.mqttSlots case final slots? when rules.observerPresets.isNotEmpty && rules.checks.containsKey('mqtt_slots'))
      _mqttSlots(rules, slots),
    if (settings.remoteControl case final rc? when rules.checks.containsKey('remote_control'))
      Finding('remote_control', weight: rc.on && !rc.key ? rules._weight('remote_control', 'no_key') : null),
  ];
}

/// The slots whose preset reports to an outside service: not none, not custom (a server the owner
/// typed in), not one of the site's own.
Finding _mqttSlots(Guidelines rules, List<String?> slots) {
  final outside = [
    for (final (i, preset) in slots.indexed)
      if ((preset ?? '').toLowerCase() case final name when name.isNotEmpty && name != 'none' && name != 'custom' && !rules.observerPresets.contains(name))
        'mqtt${i + 1} $name',
  ];
  return Finding('mqtt_slots', weight: outside.isEmpty ? null : rules._weight('mqtt_slots', 'outside'), extra: outside);
}

/// The parents the guides build the regions with (`region def eu|* europe|eu se <county>`).
String _parent(String region) => switch (region) {
  'eu' => '',
  'europe' || 'se' => 'eu',
  _ => 'se',
};

String _put(String region) => region == '*' ? 'region allowf *' : 'region put $region ${_parent(region)}'.trim();

Finding _regions(Guidelines rules, County county, List<String> have) {
  final want = [...rules.regions, county.scope];
  final missing = [for (final region in want) if (!have.contains(region)) region];
  final here = {...want, ...county.homeRegions};
  final extra = [for (final region in have) if (!here.contains(region) && !county.holds(region)) region];
  return Finding(
    'regions',
    weight: missing.isNotEmpty ? rules._weight('regions', 'missing') : (extra.isNotEmpty ? rules._weight('regions', 'extra') : null),
    fix: missing.isEmpty ? const [] : [...missing.map(_put), 'region save'],
    expected: want.join(' '),
    extra: extra,
  );
}

/// The settings every repeater shares, county or not.
List<Finding> _national(Guidelines rules, RepeaterSettings settings) => [
  if (settings.pathHashMode case final mode?)
    Finding(
      'path_hash_mode',
      weight: mode == rules.pathHashMode ? null : (rules._weight('path_hash_mode', '$mode') ?? rules._weight('path_hash_mode', 'differs')),
      fix: ['set path.hash.mode ${rules.pathHashMode}'],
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
];

/// The guidelines, fetched once a run through the app's one anonymous web reader ([UpdateWeb],
/// the update check's): a GET with no account and nothing of the phone's in it. Without a reader
/// (and in tests that give none) there are none, and the card shows no check.
///
/// With a [store] (NEWCOMER-APP-58) the last rule set the app could read is kept there with its
/// ETag: the GET sends the ETag, a 304 or no answer gives the kept copy, so the check works
/// offline once it has worked online. A rule set this app cannot read (another format) is not
/// kept, and the kept one stays in use.
class NationalGuidelines {
  NationalGuidelines(this._web, {ChatStore? store}) : _store = store;

  final UpdateWeb? _web;
  final ChatStore? _store;
  Future<Guidelines?>? _fetch;

  /// The kept rule set's text and its ETag.
  static const String bodyKey = 'guidelines.body';
  static const String etagKey = 'guidelines.etag';

  Future<Guidelines?> get() {
    final web = _web;
    if (web == null) return Future.value();
    final store = _store;
    if (store != null) return _fetch ??= _kept(web, store);
    return _fetch ??= web.read(nationalGuidelinesUri).then((bytes) {
      final rules = bytes == null ? null : Guidelines.parse(bytes);
      if (rules == null) _fetch = null; // offline now is not offline for the whole run
      return rules;
    });
  }

  Future<Guidelines?> _kept(UpdateWeb web, ChatStore store) async {
    final text = await store.setting(bodyKey);
    final kept = text == null ? null : Guidelines.parse(utf8.encode(text));
    final answer = await web.ask(nationalGuidelinesUri, etag: kept == null ? null : await store.setting(etagKey));
    if (answer.status == 200 && answer.body != null) {
      final fresh = Guidelines.parse(answer.body!);
      if (fresh != null) {
        await store.putSetting(bodyKey, utf8.decode(answer.body!));
        await store.putSetting(etagKey, answer.etag ?? '');
        return fresh;
      }
    }
    // Asked again at the next check unless the server said the kept copy is the latest.
    if (answer.status != 304) _fetch = null;
    return kept;
  }
}
