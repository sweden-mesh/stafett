import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../app/app_state.dart';
import '../../app/national_guidelines.dart';
import '../../radio/contact.dart';
import '../../radio/preset.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import 'repeater_advanced.dart' show radioIn;
import 'repeater_controls.dart' show getValue, regionIn, regionLines;
import 'repeater_lou.dart' show ownerKeyIn;

/// The owner's card held against the national guidelines (mockups 16-19): a line that counts the
/// faults and the advice, the date of the rule set, then per setting its value and a mark, with a
/// Fix that first shows the exact lines it will send. A fix that works only after a restart shows
/// "Restart needed" with a Restart button; after the restart, one advert to the whole mesh is
/// offered, and sent only when the owner says so. Shown only when the guidelines could be fetched.
class GuidelineCheck extends StatefulWidget {
  const GuidelineCheck({super.key, required this.app, required this.contact, required this.now});

  final AppState app;
  final Contact contact;
  final DateTime Function() now;

  @override
  State<GuidelineCheck> createState() => _GuidelineCheckState();
}

class _GuidelineCheckState extends State<GuidelineCheck> {
  Guidelines? _rules;
  RepeaterSettings? _settings;

  /// When each setting was fixed, by its guidelines name.
  final Map<String, DateTime> _changed = {};

  /// Fixed settings that wait for a restart.
  final Set<String> _waiting = {};
  final Set<String> _busy = {};
  String? _problem;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<String?> _ask(String line) => widget.app.remote.command(widget.contact, line);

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
    final board = tx != null && rules.amplifiedBoards.isNotEmpty ? await read('board') : null;
    final advert = rules.floodAdvertInterval != null && rules.checks.containsKey('flood_advert_interval')
        ? await read('get flood.advert.interval')
        : null;
    final cmd = rules.checks.containsKey('remote_control') ? await read('get cmd') : null;
    final cmdOn = cmd != null && cmd.startsWith('> ') ? getValue(cmd).startsWith('on') : null;
    final key = cmdOn == true ? await read('get cmd.pubkey') : null;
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
        observerIata: value(iata)?.toUpperCase(),
        radio: radio == null ? null : radioIn(radio),
        pathHashMode: mode != null && mode.startsWith('> ') ? int.tryParse(getValue(mode)) : null,
        hasDefaultRegion: fallback != null && fallback.contains(' scope is '),
        defaultRegion: fallback == null ? null : regionIn(fallback),
        floodMaxUnscoped: hops != null && hops.startsWith('> ') ? int.tryParse(getValue(hops)) : null,
        txPower: tx != null && tx.startsWith('> ') ? int.tryParse(getValue(tx)) : null,
        board: knownBoard,
        floodAdvertInterval: advert != null && advert.startsWith('> ') ? int.tryParse(getValue(advert)) : null,
        // Off needs no key; on, the key counts only when it was read.
        remoteControl: switch (cmdOn) {
          false => (on: false, key: false),
          true when key != null && key.startsWith('> ') => (on: true, key: ownerKeyIn(key) != null),
          _ => null,
        },
      );
    });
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
    'remote_control' => strings.louRemote,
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
    'remote_control' => 'cmd',
    _ => 'radio',
  };

  String _hours(int hours) => hours == 0 ? strings.ctlAdvertOff : strings.ctlAdvertEvery(hours);

  String _radioWords(RadioParameters radio) => radio == europeNarrow ? strings.advPresetEuNarrow : '$radio';

  String _value(String setting, RepeaterSettings s) => switch (setting) {
    'home_region' => s.homeRegion ?? strings.glNone,
    'regions' => s.allowedRegions!.join(' '),
    'name' => s.name!,
    'observer_iata' => s.observerIata!,
    'path_hash_mode' => strings.glPathHashBytes(s.pathHashMode! + 1),
    'default_region' => s.defaultRegion ?? strings.glNone,
    'flood_max_unscoped' => '${s.floodMaxUnscoped}',
    'tx_power' => strings.advTxValue(s.txPower!),
    'flood_advert_interval' => _hours(s.floodAdvertInterval!),
    'remote_control' => strings.glRemoteValue(!s.remoteControl!.on ? 'off' : (s.remoteControl!.key ? 'key' : 'nokey')),
    _ => _radioWords(s.radio!),
  };

  String _national(Finding finding, Guidelines rules) => switch (finding.setting) {
    'home_region' when finding.expected.isEmpty => strings.glCountyRegion,
    'home_region' || 'regions' || 'name' || 'observer_iata' => finding.expected,
    'path_hash_mode' => strings.glPathHashBytes(rules.pathHashMode + 1),
    'default_region' => rules.defaultRegion,
    'flood_max_unscoped' => strings.glHops(rules.floodMaxUnscoped),
    'tx_power' => strings.advTxValue(int.parse(finding.expected)),
    'flood_advert_interval' => _hours(int.parse(finding.expected)),
    'remote_control' => strings.glRemoteKey,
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
    _ => s,
  };

  Future<void> _fix(Finding finding) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) {
        final colors = StafettColors.of(context);
        return AlertDialog(
          key: const Key('gl-fix-preview'),
          title: Text(strings.glFixTitle(_label(finding.setting).toLowerCase())),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(strings.glFixSends(widget.contact.name)),
              const SizedBox(height: Space.s),
              for (final line in finding.fix)
                Text(line, style: StafettType.body.copyWith(color: colors.ink, fontFamily: StafettType.mono)),
              if (finding.restart) ...[const SizedBox(height: Space.s), Text(strings.glFixRestart)],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(strings.cancel)),
            FilledButton(key: const Key('gl-send-it'), onPressed: () => Navigator.of(context).pop(true), child: Text(strings.glSendIt)),
          ],
        );
      },
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busy.add(finding.setting);
      _problem = null;
    });
    String? reply;
    for (final line in finding.fix) {
      reply = await _ask(line);
      if (reply == null || _refused(reply)) break;
    }
    if (!mounted) return;
    final ok = reply != null && !_refused(reply);
    setState(() {
      _busy.remove(finding.setting);
      if (ok) {
        _settings = _fixed(_settings!, _rules!, finding);
        _changed[finding.setting] = widget.now();
        if (finding.restart) _waiting.add(finding.setting);
      } else {
        _problem = reply == null ? (widget.app.remote.outOfReach ? strings.remoteOutOfReach : strings.ctlNoAnswer) : strings.ctlRefused(reply.trim());
      }
    });
  }

  static bool _refused(String reply) {
    final r = reply.trim().toLowerCase();
    return r.startsWith('err') || r.startsWith('(err') || r.startsWith('error') || r.startsWith('unknown');
  }

  Future<void> _restart() async {
    setState(() => _busy.add('restart'));
    final reply = await _ask('reboot');
    if (!mounted) return;
    setState(() {
      _busy.remove('restart');
      if (reply == null || _refused(reply)) {
        _problem = reply == null ? (widget.app.remote.outOfReach ? strings.remoteOutOfReach : strings.ctlNoAnswer) : strings.ctlRefused(reply.trim());
      } else {
        _waiting.clear();
      }
    });
    if (reply == null || _refused(reply)) return;
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('gl-advert-confirm'),
        title: Text(strings.glRestarted),
        content: Text(strings.glAdvertWhy),
        actions: [
          TextButton(key: const Key('gl-not-now'), onPressed: () => Navigator.of(context).pop(false), child: Text(strings.glNotNow)),
          FilledButton(key: const Key('gl-advert'), onPressed: () => Navigator.of(context).pop(true), child: Text(strings.glAdvertSend)),
        ],
      ),
    );
    // Leaving the question without an answer sends nothing.
    if (send == true && mounted) await _ask('advert');
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rules;
    final settings = _settings;
    if (rules == null || settings == null) return const SizedBox.shrink();
    final colors = StafettColors.of(context);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final findings = check(rules, settings);
    final faults = findings.where((f) => f.weight == Weight.fault).length;
    final advice = findings.where((f) => f.weight == Weight.advice).length;
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    return Column(
      key: const Key('guidelines'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: Space.l),
          child: Semantics(header: true, child: Text(strings.glTitle, style: StafettType.title.copyWith(color: colors.ink))),
        ),
        Text(
          faults + advice == 0 ? strings.glAllFollow : strings.glCount(faults > 0 && advice > 0 ? 'yes' : 'no', faults, advice),
          key: const Key('gl-count'),
          style: StafettType.bodyBold.copyWith(color: faults > 0 ? colors.warning : colors.ink),
        ),
        Text(strings.glFrom(DateFormat('d MMM y', 'en').format(rules.generated.toLocal())), style: muted),
        for (final finding in findings) _row(finding, settings, rules, use24),
        if (_problem != null) Text(_problem!, key: const Key('gl-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
        if (_waiting.isNotEmpty)
          Container(
            key: const Key('gl-restart-bar'),
            margin: const EdgeInsets.only(top: Space.m),
            padding: const EdgeInsets.all(Space.m),
            decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(Shape.bubble)),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(strings.glRestartNeeded, style: StafettType.bodyBold.copyWith(color: colors.ink)),
                      Text(strings.glRestartWhy(_waiting.length), style: muted),
                    ],
                  ),
                ),
                const SizedBox(width: Space.s),
                FilledButton(
                  key: const Key('gl-restart'),
                  onPressed: _busy.contains('restart') ? null : _restart,
                  child: Text(strings.ctlRestart),
                ),
              ],
            ),
          ),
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
            _waiting.contains(finding.setting) ? strings.glAfterRestart : strings.glFollows,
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
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_label(finding.setting), style: StafettType.body.copyWith(color: colors.ink)),
                    Text(_key(finding.setting), style: StafettType.meta.copyWith(color: colors.inkMuted, fontFamily: StafettType.mono)),
                  ],
                ),
              ),
              Text(_value(finding.setting, settings), style: StafettType.body.copyWith(color: colors.ink)),
            ],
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
                  TextButton(
                    key: Key('gl-${finding.setting}-fix'),
                    onPressed: _busy.contains(finding.setting) ? null : () => _fix(finding),
                    child: Text(strings.glFix),
                  ),
              ],
            ),
          ),
          if (weight != null && finding.fix.isEmpty)
            Text(
              switch (finding.setting) {
                'home_region' => strings.glHomeByHand,
                'regions' => strings.glRegionsExtra(finding.extra.join(' ')),
                'observer_iata' => strings.glMapCodeByHand,
                'remote_control' => strings.glRemoteNoKey,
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
