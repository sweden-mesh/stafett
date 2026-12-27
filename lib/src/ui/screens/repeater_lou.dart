import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/repeater_control.dart';
import '../../radio/contact.dart';
import '../../radio/lou_radio.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import 'repeater_controls.dart' show getValue;

/// What a lou repeater's version says of itself: `v1.19.0-lou-23rc2` gives release `lou-23` and
/// candidate `rc2`; `v1.18.0-lou-16-arrc-observer-7f153bc` gives `lou-16` and the flavours ar and
/// rc. Null for a version without `-lou-`.
class LouFirmware {
  const LouFirmware(this.release, {this.candidate, this.flavours = const []});

  final String release;
  final String? candidate;

  /// as (auto-scope), ar (auto-reply), rc (remote control), when the version names them.
  final List<String> flavours;

  static LouFirmware? parse(String version) {
    if (!isLouVersion(version)) return null;
    final match = RegExp(r'-lou-(\d+)(rc\d*)?((?:-[a-z0-9]+)*)').firstMatch(version);
    if (match == null) return null;
    final flavours = <String>[];
    for (final part in (match.group(3) ?? '').split('-')) {
      if (part.isEmpty || part.length.isOdd || !RegExp(r'^(as|ar|rc)+$').hasMatch(part)) continue;
      for (var at = 0; at < part.length; at += 2) {
        flavours.add(part.substring(at, at + 2));
      }
      break;
    }
    return LouFirmware('lou-${match.group(1)}', candidate: match.group(2), flavours: flavours);
  }

  /// "lou-23 · rc2", "lou-16 · ar rc".
  String get words => [release, ?candidate, if (flavours.isNotEmpty) flavours.join(' ')].join(' · ');
}

/// The owner key as `get cmd.pubkey` answers it (`> <hex>, set via serial`,
/// `> <hex>..., set via mesh`, `> (not set)`): the start of the key in hex, or null when none is set.
String? ownerKeyIn(String reply) {
  if (!reply.startsWith('> ')) return null;
  final hex = RegExp(r'^[0-9a-fA-F]{8,64}').firstMatch(getValue(reply))?.group(0);
  return hex?.toLowerCase();
}

/// An owner key for the screen: `<first 8…last 8>` for a whole one, `<start…>` for a fingerprint.
String ownerKeyWords(String hex) => hex.length == 64 ? '<${hex.substring(0, 8)}…${hex.substring(56)}>' : '<$hex…>';

/// The channels `get autoreply` names, after its last ": ": "#test-se-jkp (home) + legacy
/// #test-jkg" gives "#test-se-jkp and #test-jkg". Null when it names none.
String? autoReplyChannels(String reply) {
  final at = reply.lastIndexOf(': ');
  if (at < 0) return null;
  final names = RegExp(r'#[A-Za-z0-9-]+').allMatches(reply.substring(at + 2)).map((m) => m.group(0)!).toList();
  if (names.isEmpty) return null;
  return names.length == 1 ? names.first : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// The choices for the auto-scope beacon, in minutes (`region beacon`; the firmware takes 0 or
/// 5-1440).
const List<int> beaconMinutes = [0, 360, 720, 1440];

/// "lou firmware" on the owner's card (mockups 15, 15b), for a repeater whose `ver` names lou:
/// auto-reply on or off and its region code; remote control on or off, the owner key (read only,
/// a tap says why), and relaying; auto-scope's region and beacon. Each part shows only when the
/// repeater answers its `get`, so a flavour without it shows nothing of it.
///
/// Command names from the lou fork (examples/simple_repeater: AutoReply.cpp, MqttCommandHooks.cpp,
/// MqttControl.cpp, AutoScopeHooks.cpp). `get mqtt.iata` is the Observer fork's and was not read
/// from source here: it is shown, never set.
class LouSection extends StatefulWidget {
  const LouSection({super.key, required this.app, required this.contact, required this.firmware});

  final AppState app;
  final Contact contact;
  final LouFirmware firmware;

  @override
  State<LouSection> createState() => _LouSectionState();
}

class _LouSectionState extends State<LouSection> {
  bool? _autoReply;
  String? _channels;
  String? _iata;
  bool? _cmd;
  bool _keyRead = false;
  String? _ownerKey;
  String? _relay;
  bool _scopeRead = false;
  String? _scope;
  int? _beacon;
  final Map<String, String> _notes = {};
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _readAll();
  }

  /// [by]: through that radio, also when another has taken over: it is the one that knows why no answer came.
  Future<String?> _ask(String line, [RepeaterControl? by]) => (by ?? widget.app.remote).command(widget.contact, line);

  Future<void> _readAll() async {
    Future<String?> read(String line) async {
      final answer = await _ask(line);
      return mounted ? answer : null;
    }

    final autoReply = await read('get autoreply');
    if (autoReply != null && autoReply.startsWith('> ')) {
      _autoReply = getValue(autoReply).startsWith('on');
      _channels = autoReplyChannels(autoReply);
      final iata = await read('get mqtt.iata');
      if (iata != null && iata.startsWith('> ')) _iata = getValue(iata);
    }
    final cmd = await read('get cmd');
    if (cmd != null && cmd.startsWith('> ')) {
      _cmd = getValue(cmd).startsWith('on');
      final key = await read('get cmd.pubkey');
      if (key != null && key.startsWith('> ')) {
        _keyRead = true;
        _ownerKey = ownerKeyIn(key);
      }
      final relay = await read('get relay');
      if (relay != null && relay.startsWith('> ')) _relay = getValue(relay).split(',').first.trim();
    }
    final scope = await read('region client-default');
    if (scope != null && scope.contains('client-default is')) {
      _scopeRead = true;
      final words = scope.trim().split(' ');
      _scope = words.length >= 3 && words[2] != '<null>' ? words[2] : null;
      final beacon = await read('region beacon');
      final minutes = beacon == null ? null : RegExp(r'every (\d+) min').firstMatch(beacon)?.group(1);
      if (minutes != null) _beacon = int.parse(minutes);
    }
    if (mounted) setState(() {});
  }

  /// Sends [line]; true when the repeater took it.
  Future<bool> _send(String part, String line) async {
    setState(() {
      _busy.add(part);
      _notes.remove(part);
    });
    final remote = widget.app.remote;
    final reply = await _ask(line, remote);
    if (!mounted) return false;
    final r = reply?.trim().toLowerCase() ?? '';
    final ok = reply != null && !(r.startsWith('err') || r.startsWith('unknown'));
    setState(() {
      _busy.remove(part);
      _notes[part] = reply == null ? (remote.outOfReach ? strings.remoteOutOfReach : strings.ctlNoAnswer) : (ok ? strings.ctlSaved : strings.ctlRefused(reply.trim()));
    });
    return ok;
  }

  void _whyReadOnly() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('lou-key-why'),
        title: Text(strings.louOwnerKeyTitle),
        content: Text(strings.louOwnerKeyWhy),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(strings.louOk))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final body = StafettType.body.copyWith(color: colors.ink);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: Space.l),
          child: Semantics(header: true, child: Text(strings.louTitle, style: StafettType.title.copyWith(color: colors.ink))),
        ),
        Text(strings.louWhat(widget.firmware.words), key: const Key('lou-what'), style: muted),
        if (_autoReply != null) ...[
          _heading(strings.louAutoReply),
          _row('autoreply', strings.louAnswersTests, Switch(
            key: const Key('lou-autoreply'),
            value: _autoReply!,
            onChanged: _busy.contains('autoreply')
                ? null
                : (on) async {
                    if (await _send('autoreply', 'set autoreply ${on ? 'on' : 'off'}')) setState(() => _autoReply = on);
                  },
          )),
          if (_iata != null) _row('mqtt.iata', strings.louRegionCode, Text(_iata!, key: const Key('lou-iata'), style: body)),
          if (_channels != null) Text(strings.louAnswersOn(_channels!), key: const Key('lou-channels'), style: muted),
        ],
        if (_cmd != null) ...[
          _heading(strings.louRemote),
          _row('cmd', strings.louTakesCommands, Switch(
            key: const Key('lou-cmd'),
            value: _cmd!,
            onChanged: _busy.contains('cmd')
                ? null
                : (on) async {
                    if (await _send('cmd', 'set cmd ${on ? 'on' : 'off'}')) setState(() => _cmd = on);
                  },
          )),
          if (_keyRead)
            InkWell(
              key: const Key('lou-owner-key'),
              onTap: _whyReadOnly,
              child: _row('cmd.pubkey', strings.louOwnerKey, Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      _ownerKey == null ? strings.louOwnerKeyNone : ownerKeyWords(_ownerKey!),
                      style: body.copyWith(fontFamily: StafettType.mono),
                    ),
                  ),
                  const SizedBox(width: Space.xs),
                  Icon(Icons.info_outline, size: 18, color: colors.inkMuted),
                ],
              ), wide: true),
            ),
          if (_relay != null)
            _row('relay', strings.louRelay, DropdownButton<String>(
              key: const Key('lou-relay'),
              value: _relay,
              items: [
                for (final mode in {'off', 'own', _relay!})
                  DropdownMenuItem(
                    value: mode,
                    child: Text(switch (mode) {
                      'off' => strings.louRelayOff,
                      'own' => strings.louRelayOwn,
                      'any' => strings.louRelayAny,
                      _ => mode,
                    }, style: body),
                  ),
              ],
              onChanged: _busy.contains('relay')
                  ? null
                  : (mode) async {
                      if (mode == null || mode == _relay || (mode != 'off' && mode != 'own')) return;
                      if (await _send('relay', 'set relay $mode')) setState(() => _relay = mode);
                    },
            )),
        ],
        if (_scopeRead) ...[
          _heading(strings.louAutoScope),
          _row('region client-default', strings.louScopeRegion, Text(_scope ?? strings.louScopeNone, key: const Key('lou-scope'), style: body)),
          if (_beacon != null)
            _row('region beacon', strings.louBeacon, DropdownButton<int>(
              key: const Key('lou-beacon'),
              value: _beacon,
              items: [
                for (final minutes in {...beaconMinutes, _beacon!})
                  DropdownMenuItem(
                    value: minutes,
                    child: Text(
                      minutes == 0 ? strings.ctlAdvertOff : (minutes % 60 == 0 ? strings.louBeaconEvery(minutes ~/ 60) : '$minutes min'),
                      style: body,
                    ),
                  ),
              ],
              onChanged: _busy.contains('region beacon') || _scope == null
                  ? null
                  : (minutes) async {
                      if (minutes == null || minutes == _beacon || !beaconMinutes.contains(minutes)) return;
                      if (await _send('region beacon', 'region beacon $minutes')) setState(() => _beacon = minutes);
                    },
            )),
        ],
      ],
    );
  }

  Widget _heading(String words) => Padding(
    padding: const EdgeInsets.only(top: Space.m, bottom: Space.xs),
    child: Text(words, style: StafettType.metaBold.copyWith(color: StafettColors.of(context).inkMuted)),
  );

  /// A label, the command key under it, and the control at the right. A [wide] control goes under the
  /// label when the two do not fit on one line, as with the phone's text set large.
  Widget _row(String key, String label, Widget control, {bool wide = false}) {
    final colors = StafettColors.of(context);
    final note = _notes[key];
    final names = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: StafettType.body.copyWith(color: colors.ink)),
        Text(key, style: StafettType.meta.copyWith(color: colors.inkMuted, fontFamily: StafettType.mono)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (wide)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.m,
              children: [names, control],
            )
          else
            Row(children: [Expanded(child: names), const SizedBox(width: Space.s), control]),
          if (note != null)
            Text(
              note,
              key: Key('lou-$key-note'),
              style: (note == strings.ctlSaved ? StafettType.meta : StafettType.metaBold).copyWith(
                color: note == strings.ctlSaved ? colors.inkMuted : colors.warning,
              ),
            ),
        ],
      ),
    );
  }
}
