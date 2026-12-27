import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../app/app_state.dart';
import '../../app/repeater_control.dart';
import '../../app/national_guidelines.dart';
import '../../radio/contact.dart';
import '../../radio/preset.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import 'repeater_advanced.dart' show radioIn;
import 'repeater_controls.dart' show getValue, regionIn, regionLines;
import 'repeater_lou.dart' show ownerKeyIn;
import '../widgets/label_row.dart';

/// The loop detection mode in a `get loop.detect` answer ("> moderate"); null for anything else, such
/// as an older firmware's "??: loop.detect".
String? loopModeIn(String reply) {
  final v = getValue(reply);
  return reply.startsWith('>') && const ['off', 'minimal', 'moderate', 'strict'].contains(v) ? v : null;
}

/// The receive gain in a `get radio.rxgain` answer ("> on", "> off"). Null for anything else: before
/// 1.14.1, and up to 1.16 on a radio without boosted gain, the command answers as `get radio` does.
String? rxGainIn(String reply) {
  final v = getValue(reply);
  return reply.startsWith('>') && (v == 'on' || v == 'off') ? v : null;
}

/// The owner's contact text in a `get owner.info` answer ("> text", each new line as `|`; "> " when
/// empty), "" when empty. Null for anything else, such as an older firmware's "??: owner.info".
String? ownerInfoIn(String reply) => reply.startsWith('>') ? reply.substring(1).trim() : null;

/// The owner's card held against the national guidelines (mockups 16-19): a line that counts the
/// faults and the advice, the date of the rule set, then per setting its value and a mark, with a
/// Fix that first shows the exact lines it will send. Shown only when the guidelines could be fetched.
class GuidelineCheck extends StatefulWidget {
  const GuidelineCheck({super.key, required this.app, required this.contact, required this.now, this.version});

  final AppState app;
  final Contact contact;
  final DateTime Function() now;

  /// The repeater's answer to `ver`: the MQTT slots are read, and a map code
  /// that is not set is judged, only on a build it calls an Observer.
  final Future<String?>? version;

  @override
  State<GuidelineCheck> createState() => _GuidelineCheckState();
}

class _GuidelineCheckState extends State<GuidelineCheck> {
  Guidelines? _rules;
  RepeaterSettings? _settings;

  /// When each setting was fixed, by its guidelines name.
  final Map<String, DateTime> _changed = {};

  final Set<String> _busy = {};

  /// Fixed settings whose read-back still fails the rule.
  final Set<String> _notFixed = {};
  String? _problem;

  @override
  void initState() {
    super.initState();
    _start();
  }

  /// The latest answer's stamp against the phone's clock, in seconds; null before the first answer.
  int? _clockOff;

  /// [by]: through that radio, also when another has taken over: it is the one that knows why no answer came.
  Future<String?> _ask(String line, [RepeaterControl? by]) async {
    final remote = by ?? widget.app.remote;
    final answer = await remote.command(widget.contact, line);
    if (remote.clock case final clock? when answer != null && mounted) _clockOff = clock.difference(widget.now()).inSeconds;
    return answer;
  }

  /// The line that sets the clock, with the time it is made.
  String _timeLine() => 'time ${widget.now().millisecondsSinceEpoch ~/ 1000}';

  /// [check], and for a clock that is behind the line that sets it.
  List<Finding> _check(RepeaterSettings settings) => [
    for (final f in check(_rules!, settings))
      f.setting == 'clock' && f.weight != null && settings.clockOff! < 0
          ? Finding(f.setting, weight: f.weight, fix: [_timeLine()], expected: f.expected)
          : f,
  ];

  Future<void> _start() async {
    final rules = await widget.app.guidelines.get();
    if (!mounted || rules == null) return;
    _rules = rules;
    Future<String?> read(String line) async {
      final answer = await _ask(line);
      return mounted ? answer : null;
    }

    final radio = await read('get radio');
    final mode = await read('get path.hash.mode');
    final fallback = await read('region default');
    final hops = await read('get flood.max.unscoped');
    // What needs the county: read only when the rule set has counties.
    final county = rules.counties.isNotEmpty;
    final home = county ? await read('region home') : null;
    final regions = county ? await read('region') : null;
    final allowed = regions == null ? const <String>[] : [for (final line in regionLines(regions)) if (line.flood) line.name];
    final name = county ? await read('get name') : null;
    final iata = county ? await read('get mqtt.iata') : null;
    // CFG-1: each read only when the rule set checks it. The board only matters for an amplifier.
    final tx = rules.txPowerMax != null && rules.checks.containsKey('tx_power') ? await read('get tx') : null;
    final advert = rules.floodAdvertInterval != null && rules.checks.containsKey('flood_advert_interval')
        ? await read('get flood.advert.interval')
        : null;
    final localAdvert = rules.advertInterval != null && rules.checks.containsKey('advert_interval') ? await read('get advert.interval') : null;
    // F20: loop detection and receive gain on every repeater the rule set checks them on; the board
    // also when the receive gain depends on it.
    final loop = rules.loopDetect != null && rules.checks.containsKey('loop_detect') ? await read('get loop.detect') : null;
    final rxGain = rules.rxGain != null && rules.checks.containsKey('rx_gain') ? await read('get radio.rxgain') : null;
    final board = (tx != null && rules.amplifiedBoards.isNotEmpty) || (rxGain != null && rules.rxGainOffBoards.isNotEmpty)
        ? await read('board')
        : null;
    final cmd = rules.checks.containsKey('remote_control') ? await read('get cmd') : null;
    final cmdOn = cmd != null && cmd.startsWith('> ') ? getValue(cmd).startsWith('on') : null;
    final key = cmdOn == true ? await read('get cmd.pubkey') : null;
    final owner = rules.checks.containsKey('owner_info') ? await read('get owner.info') : null;
    final observer = _observer(await widget.version);
    // The six MQTT slots, preset names only, on an Observer build and when the rule set judges them.
    final readSlots = observer && rules.observerPresets.isNotEmpty && (rules.checks['mqtt_slots']?.containsKey('outside') ?? false);
    final slots = <String?>[
      for (var n = 1; readSlots && n <= 6; n++) _preset(await read('get mqtt$n.preset')),
    ];
    // A `get` that answers "> " and nothing more has no value.
    String? value(String? reply) => reply != null && reply.startsWith('> ') && getValue(reply).isNotEmpty ? getValue(reply) : null;
    // `board` answers the bare name; an older firmware's refusal is no board.
    final boardName = board?.trim() ?? '';
    final knownBoard = boardName.isEmpty || _refused(boardName) ? null : boardName;
    if (!mounted) return;
    setState(() {
      _settings = RepeaterSettings(
        hasHomeRegion: home != null && home.contains(' home is '),
        homeRegion: home == null ? null : regionIn(home),
        allowedRegions: allowed.isEmpty ? null : allowed,
        name: value(name),
        observerIata: _mapCode(iata, observer: observer),
        radio: radio == null ? null : radioIn(radio),
        pathHashMode: mode != null && mode.startsWith('> ') ? int.tryParse(getValue(mode)) : null,
        hasDefaultRegion: fallback != null && fallback.contains(' scope is '),
        defaultRegion: fallback == null ? null : regionIn(fallback),
        floodMaxUnscoped: hops != null && hops.startsWith('> ') ? int.tryParse(getValue(hops)) : null,
        txPower: tx != null && tx.startsWith('> ') ? int.tryParse(getValue(tx)) : null,
        board: knownBoard,
        floodAdvertInterval: advert != null && advert.startsWith('> ') ? int.tryParse(getValue(advert)) : null,
        advertInterval: localAdvert == null ? null : _number(localAdvert),
        loopDetect: loop == null ? null : loopModeIn(loop),
        rxGain: rxGain == null ? null : rxGainIn(rxGain),
        mqttSlots: slots.any((p) => p != null) ? slots : null,
        ownerInfo: owner == null ? null : ownerInfoIn(owner),
        clockOff: _clockOff,
        // Off needs no key; on, the key counts only when it was read.
        remoteControl: switch (cmdOn) {
          false => (on: false, key: false),
          true when key != null && key.startsWith('> ') => (on: true, key: ownerKeyIn(key) != null),
          _ => null,
        },
      );
    });
  }

  // An Observer build: agessaman's says observer, the GDPR Observer's lou images say -gdpr- (L24-69).
  static bool _observer(String? ver) => ver != null && RegExp(r'observer|-gdpr-').hasMatch(ver.toLowerCase());

  /// The map code in a `get mqtt.iata` answer. "> " is a code that is not set: "" on an Observer
  /// build, where it is a fault (nothing is reported without one), null on any other.
  static String? _mapCode(String? reply, {required bool observer}) {
    if (reply == null || !reply.startsWith('>')) return null;
    final code = reply.substring(1).trim().toUpperCase();
    return code.isNotEmpty || observer ? code : null;
  }

  static String? _preset(String? reply) {
    final v = reply == null ? '' : getValue(reply);
    return reply != null && reply.startsWith('>') && RegExp(r'^[\w.-]+$').hasMatch(v) ? v : null;
  }

  String _label(String setting) => switch (setting) {
    'home_region' => strings.ctlHome,
    'regions' => strings.ctlAllowed,
    'name' => strings.ctlName,
    'observer_iata' => strings.glMapCode,
    'path_hash_mode' => strings.advPathHash,
    'default_region' => strings.glDefaultRegion,
    'flood_max_unscoped' => strings.advFloodMaxUnscoped,
    'tx_power' => strings.advTx,
    'flood_advert_interval' => strings.ctlAdvert,
    'advert_interval' => strings.advLocalAdvert,
    'loop_detect' => strings.glLoopDetect,
    'rx_gain' => strings.glRxGain,
    'mqtt_slots' => strings.glMqttSlots,
    'remote_control' => strings.louRemote,
    'owner_info' => strings.glOwnerInfo,
    'clock' => strings.glClock,
    _ => strings.advPreset,
  };

  String _key(String setting) => switch (setting) {
    'home_region' => 'region home',
    'regions' => 'region',
    'name' => 'name',
    'observer_iata' => 'mqtt.iata',
    'path_hash_mode' => 'path.hash.mode',
    'default_region' => 'region default',
    'flood_max_unscoped' => 'flood.max.unscoped',
    'tx_power' => 'tx',
    'flood_advert_interval' => 'flood.advert.interval',
    'advert_interval' => 'advert.interval',
    'loop_detect' => 'loop.detect',
    'rx_gain' => 'radio.rxgain',
    'mqtt_slots' => 'mqtt1-6.preset',
    'remote_control' => 'cmd',
    'owner_info' => 'owner.info',
    'clock' => 'clock',
    _ => 'radio',
  };

  String _hours(int hours) => hours == 0 ? strings.ctlAdvertOff : strings.ctlAdvertEvery(hours);

  String _minutes(int minutes) => minutes == 0 ? strings.ctlAdvertOff : strings.glEveryMinutes(minutes);

  String _radioWords(RadioParameters radio) => radio == europeNarrow ? strings.advPresetEuNarrow : '$radio';

  String _value(String setting, RepeaterSettings s) => switch (setting) {
    'home_region' => wholeRegions(s.homeRegion ?? strings.glNone),
    'regions' => wholeRegions(s.allowedRegions!.join(' ')),
    'name' => s.name!,
    'observer_iata' => s.observerIata!.isEmpty ? strings.glNotSet : s.observerIata!,
    'path_hash_mode' => strings.glPathHashBytes(s.pathHashMode! + 1),
    'default_region' => wholeRegions(s.defaultRegion ?? strings.glNone),
    'flood_max_unscoped' => '${s.floodMaxUnscoped}',
    'tx_power' => strings.advTxValue(s.txPower!),
    'flood_advert_interval' => _hours(s.floodAdvertInterval!),
    'advert_interval' => _minutes(s.advertInterval!),
    'loop_detect' => s.loopDetect!,
    'rx_gain' => s.rxGain!,
    'mqtt_slots' => _slots(s.mqttSlots!),
    'remote_control' => strings.glRemoteValue(!s.remoteControl!.on ? 'off' : (s.remoteControl!.key ? 'key' : 'nokey')),
    'owner_info' => s.ownerInfo!.trim().isEmpty ? strings.glNone : s.ownerInfo!,
    'clock' => _clockWords(s.clockOff!),
    _ => _radioWords(s.radio!),
  };

  /// "28 h ahead", in the largest unit that gives at least 2; "right" under a minute. The site's words.
  static String _clockWords(int off) {
    final minutes = (off.abs() / 60).round();
    if (minutes < 1) return strings.glClockRight;
    final time = minutes < 120
        ? strings.glClockMinutes(minutes)
        : minutes < 2880
        ? strings.glClockHours((minutes / 60).round())
        : strings.glClockDays((minutes / 1440).round());
    return off > 0 ? strings.glClockAhead(time) : strings.glClockBehind(time);
  }

  /// The slots that hold a preset other than none: "1 meshat.se, 3 mccontrol"; none when all are none.
  static String _slots(List<String?> slots) {
    final used = [
      for (final (i, preset) in slots.indexed)
        if (preset != null && preset.toLowerCase() != 'none') '${i + 1} $preset',
    ];
    return used.isEmpty ? strings.glNone : used.join(', ');
  }

  String _national(Finding finding, Guidelines rules) => switch (finding.setting) {
    'home_region' when finding.expected.isEmpty => strings.glCountyRegion,
    'home_region' || 'regions' => wholeRegions(finding.expected),
    'name' || 'observer_iata' => finding.expected,
    'path_hash_mode' => strings.glPathHashBytes(rules.pathHashMode + 1),
    'default_region' => wholeRegions(rules.defaultRegion),
    'flood_max_unscoped' => strings.glHops(rules.floodMaxUnscoped),
    'tx_power' => strings.advTxValue(int.parse(finding.expected)),
    'flood_advert_interval' => _hours(int.parse(finding.expected)),
    'advert_interval' => _minutes(int.parse(finding.expected)),
    'loop_detect' || 'rx_gain' => finding.expected,
    'mqtt_slots' => strings.glMqttNational(rules.observerPresets.join(', ')),
    'remote_control' => strings.glRemoteKey,
    'owner_info' => strings.glOwnerNational,
    'clock' => strings.glClockNational(int.parse(finding.expected)),
    _ => rules.radioName.isNotEmpty ? rules.radioName : '${rules.radio}',
  };

  /// The settings as they are after [finding]'s fix was taken.
  RepeaterSettings _fixed(RepeaterSettings s, Guidelines rules, Finding finding) => switch (finding.setting) {
    'path_hash_mode' => s.copyWith(pathHashMode: rules.pathHashMode),
    'default_region' => s.copyWith(defaultRegion: rules.defaultRegion),
    'flood_max_unscoped' => s.copyWith(floodMaxUnscoped: rules.floodMaxUnscoped),
    'regions' => s.copyWith(allowedRegions: [...?s.allowedRegions, ...finding.expected.split(' ').where((r) => !s.allowedRegions!.contains(r))]),
    'name' => s.copyWith(name: finding.fix.single.substring('set name '.length)),
    'tx_power' => s.copyWith(txPower: int.parse(finding.expected)),
    'flood_advert_interval' => s.copyWith(floodAdvertInterval: int.parse(finding.expected)),
    'advert_interval' => s.copyWith(advertInterval: int.parse(finding.expected)),
    'loop_detect' => s.copyWith(loopDetect: finding.expected),
    'rx_gain' => s.copyWith(rxGain: finding.expected),
    _ => s,
  };

  /// The request the card read each fixable setting with, asked again to read a fix back.
  static const Map<String, String> _readLine = {
    'path_hash_mode': 'get path.hash.mode',
    'default_region': 'region default',
    'flood_max_unscoped': 'get flood.max.unscoped',
    'regions': 'region',
    'name': 'get name',
    'tx_power': 'get tx',
    'flood_advert_interval': 'get flood.advert.interval',
    'advert_interval': 'get advert.interval',
    'loop_detect': 'get loop.detect',
    'rx_gain': 'get radio.rxgain',
  };

  static int? _number(String reply) => reply.startsWith('> ') ? int.tryParse(getValue(reply)) : null;

  /// [s] with [setting] as the repeater answered [_readLine]; null when the answer holds no value.
  static RepeaterSettings? _readInto(RepeaterSettings s, String setting, String reply) {
    final number = _number(reply);
    switch (setting) {
      case 'default_region' when reply.contains(' scope is '):
        return s.copyWith(defaultRegion: regionIn(reply));
      case 'regions':
        final allowed = [for (final line in regionLines(reply)) if (line.flood) line.name];
        return allowed.isEmpty ? null : s.copyWith(allowedRegions: allowed);
      case 'name' when reply.startsWith('> ') && getValue(reply).isNotEmpty:
        return s.copyWith(name: getValue(reply));
      case 'path_hash_mode' when number != null:
        return s.copyWith(pathHashMode: number);
      case 'flood_max_unscoped' when number != null:
        return s.copyWith(floodMaxUnscoped: number);
      case 'tx_power' when number != null:
        return s.copyWith(txPower: number);
      case 'flood_advert_interval' when number != null:
        return s.copyWith(floodAdvertInterval: number);
      case 'advert_interval' when number != null:
        return s.copyWith(advertInterval: number);
      case 'loop_detect' when loopModeIn(reply) != null:
        return s.copyWith(loopDetect: loopModeIn(reply));
      case 'rx_gain' when rxGainIn(reply) != null:
        return s.copyWith(rxGain: rxGainIn(reply));
    }
    return null;
  }

  static bool _gainOff(Finding finding) => finding.fix.contains('set radio.rxgain off');

  /// Shows every line [findings] will send, grouped per setting; true when the owner says send.
  Future<bool> _confirm(List<Finding> findings) async {
    final one = findings.length == 1;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) {
        final colors = StafettColors.of(context);
        return AlertDialog(
          key: Key(one ? 'gl-fix-preview' : 'gl-fix-all-preview'),
          title: Text(one ? strings.glFixTitle(_label(findings.single.setting).toLowerCase()) : strings.glFixAllTitle(findings.length)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(strings.glFixSends(widget.contact.name)),
                for (final finding in findings) ...[
                  const SizedBox(height: Space.s),
                  if (!one) Text(_label(finding.setting), style: StafettType.bodyBold.copyWith(color: colors.ink)),
                  for (final line in finding.fix)
                    Text(line, style: StafettType.body.copyWith(color: colors.ink, fontFamily: StafettType.mono)),
                ],
                if (findings.any(_gainOff)) ...[
                  const SizedBox(height: Space.s),
                  Text(strings.glFixGainOff, key: const Key('gl-gain-off'), style: StafettType.bodyBold.copyWith(color: colors.warning)),
                ],
                if (!one) ...[const SizedBox(height: Space.s), Text(strings.glFixAllAdvice)],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(strings.cancel)),
            FilledButton(key: const Key('gl-send-it'), onPressed: () => Navigator.of(context).pop(true), child: Text(strings.glSendIt)),
          ],
        );
      },
    );
    return sure == true && mounted;
  }

  Future<void> _fix(Finding finding) async {
    if (await _confirm([finding])) await _send([finding]);
  }

  /// Every fault with a fix, in one confirmation. Advice stays the owner's, one Fix at a time.
  /// The TX power goes last, as on the site: it can cost the contact with the repeater. So can receive
  /// gain off, which [check] already lists after every other fix.
  Future<void> _fixAll(List<Finding> found) async {
    bool power(Finding f) => f.setting == 'tx_power';
    final faults = [...found.where((f) => !power(f)), ...found.where(power)];
    if (await _confirm(faults)) await _send(faults);
  }

  /// Sends [findings]' lines in order and stops at the first refusal or silence. Then reads back
  /// only the settings whose lines were all taken, each with the one request the card first read it
  /// with, and shows a setting that still fails the rule as not fixed.
  ///
  /// Airtime: over the mesh every line is a transmission, so N fixed settings cost N sets (the
  /// default region and the regions send a few lines each, the rest one) + N gets, never a re-read
  /// of the whole card.
  Future<void> _send(List<Finding> findings) async {
    setState(() {
      _busy.addAll(findings.map((f) => f.setting));
      _problem = null;
    });
    final remote = widget.app.remote;
    final taken = <Finding>[];
    String? reply;
    Finding? stopped;
    int? clockOff; // as the answer to the line that set it was stamped: nothing more to ask
    for (final finding in findings) {
      // The clock's line is made again here: the question may have stood on the screen for a while.
      for (final line in finding.setting == 'clock' ? [_timeLine()] : finding.fix) {
        reply = await _ask(line, remote);
        if (reply == null || _refused(reply)) break;
      }
      if (!mounted) return;
      if (reply == null || _refused(reply)) {
        stopped = finding;
        break;
      }
      taken.add(finding);
      if (finding.setting == 'clock') clockOff = _clockOff;
    }
    final back = <String, String?>{};
    for (final finding in taken) {
      if (finding.setting == 'clock') continue;
      back[finding.setting] = await _ask(_readLine[finding.setting]!, remote);
      if (!mounted) return;
    }
    setState(() {
      _busy.removeAll(findings.map((f) => f.setting));
      for (final finding in taken) {
        final answer = back[finding.setting];
        // No readable answer to the read-back: the lines were taken, so the card shows what they set.
        final now = finding.setting == 'clock'
            ? _settings!.copyWith(clockOff: clockOff)
            : (answer == null ? null : _readInto(_settings!, finding.setting, answer)) ?? _fixed(_settings!, _rules!, finding);
        _settings = now;
        final after = _check(now).where((f) => f.setting == finding.setting).firstOrNull;
        if (after != null && after.weight != null && after.fix.isNotEmpty) {
          _notFixed.add(finding.setting);
          _changed.remove(finding.setting);
        } else {
          _notFixed.remove(finding.setting);
          _changed[finding.setting] = widget.now();
        }
      }
      if (stopped != null) {
        final why = reply == null ? (remote.outOfReach ? strings.remoteOutOfReach : strings.ctlNoAnswer) : strings.ctlRefused(reply.trim());
        _problem = findings.length == 1 ? why : strings.glFixAllStopped(_label(stopped.setting).toLowerCase(), why);
      }
    });
  }

  static bool _refused(String reply) {
    final r = reply.trim().toLowerCase();
    return r.startsWith('err') || r.startsWith('(err') || r.startsWith('error') || r.startsWith('unknown');
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rules;
    final settings = _settings;
    if (rules == null || settings == null) return const SizedBox.shrink();
    final colors = StafettColors.of(context);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final findings = _check(settings);
    final faults = findings.where((f) => f.weight == Weight.fault).length;
    final advice = findings.where((f) => f.weight == Weight.advice).length;
    final fixable = [for (final f in findings) if (f.weight == Weight.fault && f.fix.isNotEmpty) f];
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    return Column(
      key: const Key('guidelines'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: Space.l),
          child: Semantics(header: true, child: Text(strings.glTitle, style: StafettType.title.copyWith(color: colors.ink))),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                faults + advice == 0 ? strings.glAllFollow : strings.glCount(faults > 0 && advice > 0 ? 'yes' : 'no', faults, advice),
                key: const Key('gl-count'),
                style: StafettType.bodyBold.copyWith(color: faults > 0 ? colors.warning : colors.ink),
              ),
            ),
            if (fixable.length >= 2)
              TextButton(
                key: const Key('gl-fix-all'),
                onPressed: fixable.any((f) => _busy.contains(f.setting)) ? null : () => _fixAll(fixable),
                child: Text(strings.glFixAll),
              ),
          ],
        ),
        Text(strings.glFrom(DateFormat('d MMM y', 'en').format(rules.generated.toLocal())), style: muted),
        for (final finding in findings) _row(finding, settings, rules, use24),
        if (_problem != null) Text(_problem!, key: const Key('gl-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
      ],
    );
  }

  Widget _row(Finding finding, RepeaterSettings settings, Guidelines rules, bool use24) {
    final colors = StafettColors.of(context);
    final weight = finding.weight;
    final changed = _changed[finding.setting];
    final mark = weight == null
        ? [
            if (changed != null) strings.glChangedAt(strings.clock(changed, use24Hour: use24)),
            strings.glFollows,
          ].join(' ')
        : (weight == Weight.fault ? strings.glFault : strings.glAdvice)(_national(finding, rules));
    final markColour = switch (weight) {
      Weight.fault => colors.warning,
      Weight.advice => colors.ink,
      null => colors.inkMuted,
    };
    return Padding(
      key: Key('gl-${finding.setting}'),
      padding: const EdgeInsets.only(top: Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LabelRow(
            label: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_label(finding.setting), style: StafettType.body.copyWith(color: colors.ink)),
                Text(_key(finding.setting), style: StafettType.meta.copyWith(color: colors.inkMuted, fontFamily: StafettType.mono)),
              ],
            ),
            value: Text(
              _value(finding.setting, settings),
              textAlign: labelsStacked(context) ? TextAlign.start : TextAlign.end,
              style: StafettType.body.copyWith(color: colors.ink),
            ),
            beside: (label, value) => Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: Space.m),
                // An owner text or a list of regions can be long: it wraps, and the label keeps its place.
                ConstrainedBox(constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.55), child: value),
              ],
            ),
          ),
          const SizedBox(height: Space.xs),
          Container(
            padding: weight == null ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xs),
            decoration: weight == null
                ? null
                : BoxDecoration(
                    color: weight == Weight.fault ? colors.warning.withValues(alpha: 0.1) : colors.accent.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(Shape.bubble),
                  ),
            child: Row(
              children: [
                if (weight != null) ...[
                  Icon(Icons.error, size: 18, color: weight == Weight.fault ? colors.warning : colors.ink),
                  const SizedBox(width: Space.xs),
                ],
                Expanded(
                  child: Text(
                    mark,
                    key: Key('gl-${finding.setting}-mark'),
                    style: (weight == null ? StafettType.meta : StafettType.metaBold).copyWith(color: markColour),
                  ),
                ),
                if (weight != null && finding.fix.isNotEmpty)
                  OutlinedButton(
                    key: Key('gl-${finding.setting}-fix'),
                    onPressed: _busy.contains(finding.setting) ? null : () => _fix(finding),
                    child: Text(strings.glFix),
                  ),
              ],
            ),
          ),
          if (weight != null && _notFixed.contains(finding.setting))
            Text(
              strings.glNotFixed(_value(finding.setting, settings)),
              key: Key('gl-${finding.setting}-notfixed'),
              style: StafettType.metaBold.copyWith(color: colors.warning),
            ),
          if (weight != null && finding.fix.isEmpty)
            Text(
              switch (finding.setting) {
                'home_region' => strings.glHomeByHand,
                'regions' => strings.glRegionsExtra(wholeRegions(finding.extra.join(' '))),
                'observer_iata' => strings.glMapCodeByHand,
                'remote_control' => strings.glRemoteNoKey,
                'mqtt_slots' => strings.glMqttOutside(finding.extra.join(', ')),
                'owner_info' => strings.glOwnerByHand,
                'clock' => strings.glClockAheadByHand,
                _ => strings.glRadioUsb,
              },
              key: Key('gl-${finding.setting}-note'),
              style: StafettType.meta.copyWith(color: colors.inkMuted),
            ),
        ],
      ),
    );
  }
}
