import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/repeater_control.dart';
import '../../app/repeater_commands.dart';
import '../../radio/contact.dart';
import '../../radio/preset.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/fold.dart';
import '../widgets/label_row.dart';
import '../widgets/swipe_back.dart';
import 'repeater_controls.dart' show getValue;

/// What `get radio` gives ("> 869.618,62.500,8,8"), or null for any other answer.
RadioParameters? radioIn(String reply) {
  if (!reply.startsWith('> ')) return null;
  final parts = getValue(reply).split(',');
  if (parts.length != 4) return null;
  final mhz = double.tryParse(parts[0]);
  final khz = double.tryParse(parts[1]);
  final sf = int.tryParse(parts[2]);
  final cr = int.tryParse(parts[3]);
  if (mhz == null || khz == null || sf == null || cr == null) return null;
  return RadioParameters(frequencyKhz: (mhz * 1000).round(), bandwidthHz: (khz * 1000).round(), spreadingFactor: sf, codingRate: cr);
}

/// The choices for the advert to the radios near it, in minutes (`advert.interval`; the firmware
/// takes up to 240, 0 for off).
const List<int> localAdvertMinutes = [0, 60, 120, 240];

/// The route mark sizes offered: `path.hash.mode` 1 (2 bytes) and 2 (3 bytes, the default). 0, one
/// byte, is against the national guidelines (operator 2026-12-20).
const List<int> pathHashModes = [1, 2];

/// "Advanced" on the owner's card (mockups 13, 13b, 13c): the radio preset, read only; transmit
/// power; the three flood limits; route mark size; passing messages on, which asks before it goes
/// off; the advert to the radios near it; and the command line. Read when it is opened, one line at
/// a time, each with the firmware's own `get`, and changed with its `set`.
///
/// The radio preset is shown, never changed here: a repeater set to another radio than the mesh
/// is out of reach of its owner too.
class OwnerAdvanced extends StatefulWidget {
  const OwnerAdvanced({super.key, required this.app, required this.contact});

  final AppState app;
  final Contact contact;

  @override
  State<OwnerAdvanced> createState() => _OwnerAdvancedState();
}

class _OwnerAdvancedState extends State<OwnerAdvanced> {
  bool _open = false;
  bool _read = false;
  RadioParameters? _radio;
  final Map<String, String> _values = {};
  final Map<String, TextEditingController> _fields = {};
  final Map<String, String> _notes = {};
  final Set<String> _busy = {};

  static const List<String> _keys = ['tx', 'flood.max', 'flood.max.advert', 'flood.max.unscoped', 'path.hash.mode', 'repeat', 'advert.interval'];

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  TextEditingController _field(String key) => _fields.putIfAbsent(key, TextEditingController.new);

  /// [by]: through that radio, also when another has taken over: it is the one that knows why no answer came.
  Future<String?> _ask(String line, [RepeaterControl? by]) => (by ?? widget.app.remote).command(widget.contact, line);

  Future<void> _toggle() async {
    setState(() => _open = !_open);
    if (!_open || _read) return;
    _read = true;
    final radio = await _ask('get radio');
    if (!mounted) return;
    if (radio != null) _radio = radioIn(radio);
    for (final key in _keys) {
      final answer = await _ask('get $key');
      if (!mounted) return;
      if (answer != null && answer.startsWith('> ')) {
        _values[key] = getValue(answer);
        _field(key).text = getValue(answer);
      }
    }
    setState(() {});
  }

  /// Sends `set <key> <value>` and keeps [value] when the repeater took it.
  Future<void> _set(String key, String value) async {
    setState(() {
      _busy.add(key);
      _notes.remove(key);
    });
    final remote = widget.app.remote;
    final reply = await _ask('set $key $value', remote);
    if (!mounted) return;
    final r = reply?.trim().toLowerCase() ?? '';
    final ok = reply != null && !(r.startsWith('err') || r.startsWith('unknown'));
    setState(() {
      _busy.remove(key);
      if (ok) {
        _values[key] = value;
        _field(key).text = value;
      } else {
        _field(key).text = _values[key] ?? '';
      }
      _notes[key] = reply == null ? (remote.outOfReach ? strings.remoteOutOfReach : strings.ctlNoAnswer) : (ok ? strings.ctlSaved : strings.ctlRefused(reply.trim()));
    });
  }

  Future<void> _repeat(bool on) async {
    if (!on) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) {
          final colors = StafettColors.of(context);
          return AlertDialog(
            title: Text(strings.advRepeatOffTitle),
            content: Text(strings.advRepeatOffWhy(widget.contact.name)),
            actions: [
              TextButton(key: const Key('repeat-keep'), onPressed: () => Navigator.of(context).pop(false), child: Text(strings.advRepeatKeep)),
              TextButton(
                key: const Key('repeat-off'),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(strings.advRepeatOffYes, style: TextStyle(color: colors.warning)),
              ),
            ],
          );
        },
      );
      if (sure != true) return;
    }
    await _set('repeat', on ? 'on' : 'off');
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final radio = _radio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Fold(open: _open, onTap: _toggle, tapKey: const Key('adv-fold'), inset: 0, what: strings.advWhat),
        if (_open) ...[
          _label(strings.advPreset),
          Text(
            radio == null ? '' : (radio == europeNarrow ? strings.advPresetEuNarrow : strings.advPresetOther),
            key: const Key('adv-preset'),
            style: StafettType.body.copyWith(color: colors.ink),
          ),
          if (radio != null) Text(strings.advPresetWhy('$radio'), style: muted),
          _numberRow('tx', strings.advTx, unit: 'dBm'),
          Text(strings.advTxWhy, style: muted),
          _label(strings.advHops),
          _numberRow('flood.max', strings.advFloodMax),
          _numberRow('flood.max.advert', strings.advFloodMaxAdvert),
          _numberRow('flood.max.unscoped', strings.advFloodMaxUnscoped),
          _dropdownRow<int>(
            'path.hash.mode',
            strings.advPathHash,
            value: int.tryParse(_values['path.hash.mode'] ?? ''),
            choices: pathHashModes,
            words: (mode) => switch (mode) {
              1 => strings.advPathHash1,
              2 => '${strings.advPathHash2} · ${strings.advPathHashDefault}',
              _ => strings.advPathHashOther(mode + 1),
            },
          ),
          _switchRow('repeat', strings.advRepeat),
          _dropdownRow<int>(
            'advert.interval',
            strings.advLocalAdvert,
            value: int.tryParse(_values['advert.interval'] ?? ''),
            choices: localAdvertMinutes,
            words: (minutes) => minutes == 0 ? strings.ctlAdvertOff : (minutes % 60 == 0 ? strings.advLocalEvery(minutes ~/ 60) : '$minutes min'),
          ),
          const SizedBox(height: Space.m),
          OutlinedButton(
            key: const Key('adv-command-line'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => SwipeBack(child: CommandLineScreen(app: widget.app, contact: widget.contact))),
            ),
            child: Text(strings.advOpenCommandLine),
          ),
        ],
      ],
    );
  }

  Widget _label(String words) => Padding(
    padding: const EdgeInsets.only(top: Space.m, bottom: Space.xs),
    child: Text(words, style: StafettType.metaBold.copyWith(color: StafettColors.of(context).inkMuted)),
  );

  /// A label, the command key under it, and the control at the right.
  /// [wide]: a control that takes a label's room at the phone's largest text sizes; it then goes under the label.
  Widget _row(String key, String label, Widget control, {bool wide = false}) {
    final colors = StafettColors.of(context);
    final note = _notes[key];
    final name = Column(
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
          if (wide && labelsStacked(context)) ...[
            name,
            Align(alignment: Alignment.centerLeft, child: control),
          ] else
            Row(children: [Expanded(child: name), control]),
          if (note != null)
            Text(
              note,
              key: Key('adv-$key-note'),
              style: (note == strings.ctlSaved ? StafettType.meta : StafettType.metaBold).copyWith(
                color: note == strings.ctlSaved ? colors.inkMuted : colors.warning,
              ),
            ),
        ],
      ),
    );
  }

  Widget _numberRow(String key, String label, {String? unit}) => _row(
    key,
    label,
    SizedBox(
      // The number grows with the phone's text size, and the room for it with it.
      width: MediaQuery.textScalerOf(context).scale(unit == null ? 72 : 104),
      child: TextField(
        key: Key('adv-$key'),
        controller: _field(key),
        enabled: !_busy.contains(key) && _values.containsKey(key),
        textAlign: TextAlign.end,
        keyboardType: const TextInputType.numberWithOptions(signed: true),
        textInputAction: TextInputAction.done,
        style: StafettType.body.copyWith(color: StafettColors.of(context).ink),
        decoration: InputDecoration(suffixText: unit, isDense: true),
        onSubmitted: (value) {
          final number = int.tryParse(value.trim());
          if (number == null || '$number' == _values[key]) {
            _field(key).text = _values[key] ?? '';
            return;
          }
          _set(key, '$number');
        },
      ),
    ),
    wide: true,
  );

  Widget _dropdownRow<T>(String key, String label, {required T? value, required List<T> choices, required String Function(T) words}) => _row(
    key,
    label,
    DropdownButton<T>(
      key: Key('adv-$key'),
      value: value,
      items: [
        for (final choice in {...choices, ?value})
          DropdownMenuItem(value: choice, child: Text(words(choice), style: StafettType.body.copyWith(color: StafettColors.of(context).ink))),
      ],
      onChanged: _busy.contains(key) || value == null
          ? null
          : (choice) {
              if (choice == null || choice == value || !choices.contains(choice)) return;
              _set(key, '$choice');
            },
    ),
  );

  Widget _switchRow(String key, String label) => _row(
    key,
    label,
    Switch(
      key: Key('adv-$key'),
      value: _values[key] == 'on',
      onChanged: _busy.contains(key) || !_values.containsKey(key) ? null : _repeat,
    ),
  );
}

/// One line of the command line's history: what was typed, and what came back or why it was not sent.
class CommandLineEntry {
  const CommandLineEntry(this.line, this.answer, {this.refused = false});

  final String line;
  final String answer;
  final bool refused;
}

/// The command line (mockup 14): for settings without a form. Typing searches the commands
/// ([commandsMatching]); a tap on one puts it in the field. A line Stafett will not send
/// ([refusal]) is answered on the phone, and nothing is sent.
class CommandLineScreen extends StatefulWidget {
  const CommandLineScreen({super.key, required this.app, required this.contact});

  final AppState app;
  final Contact contact;

  @override
  State<CommandLineScreen> createState() => _CommandLineScreenState();
}

class _CommandLineScreenState extends State<CommandLineScreen> {
  final TextEditingController _line = TextEditingController();
  final List<CommandLineEntry> _history = [];
  bool _busy = false;

  @override
  void dispose() {
    _line.dispose();
    super.dispose();
  }

  static String _refusalWords(RepeaterRefusal why) => switch (why) {
    RepeaterRefusal.privateKey => strings.cliRefusedKey,
    RepeaterRefusal.erase => strings.cliRefusedErase,
    RepeaterRefusal.firmware => strings.cliRefusedFirmware,
    RepeaterRefusal.pathHash => strings.cliRefusedPathHash,
  };

  Future<void> _send() async {
    final line = _line.text.trim();
    if (line.isEmpty || _busy) return;
    final why = refusal(line);
    if (why != null) {
      setState(() {
        _history.add(CommandLineEntry(line, _refusalWords(why), refused: true));
        _line.clear();
      });
      return;
    }
    setState(() => _busy = true);
    final remote = widget.app.remote;
    final answer = await remote.command(widget.contact, line);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _history.add(CommandLineEntry(line, answer?.trim() ?? (remote.outOfReach ? strings.remoteOutOfReach : strings.cliNoAnswer)));
      _line.clear();
    });
  }

  /// A command from the search, up to where a value goes.
  void _pick(RepeaterCommand command) {
    final at = command.line.indexOf('<');
    final bar = command.line.indexOf('|');
    final cut = [at, bar].where((i) => i >= 0).fold<int>(command.line.length, (a, b) => b < a ? b : a);
    var text = command.line.substring(0, cut);
    if (bar >= 0 && (at < 0 || bar < at)) text = text.substring(0, text.lastIndexOf(' ') + 1);
    _line.text = text;
    _line.selection = TextSelection.collapsed(offset: text.length);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final mono = StafettType.body.copyWith(color: colors.ink, fontFamily: StafettType.mono);
    final query = _line.text.trim();
    final found = query.isEmpty ? const <RepeaterCommand>[] : commandsMatching(query);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(strings.cliTitle),
            Text(widget.contact.name, style: StafettType.meta.copyWith(color: colors.inkMuted)),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
              child: Text(strings.cliWhy, style: StafettType.meta.copyWith(color: colors.inkMuted)),
            ),
            Expanded(
              child: ListView(
                key: const Key('cli-history'),
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                children: [
                  for (final (index, entry) in _history.indexed)
                    Padding(
                      key: Key('cli-entry-$index'),
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('> ${entry.line}', style: mono.copyWith(color: colors.inkMuted)),
                          Text(
                            entry.answer,
                            style: entry.refused ? StafettType.metaBold.copyWith(color: colors.warning) : mono,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (found.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: Material(
                  color: colors.surface,
                  child: ListView(
                    key: const Key('cli-found'),
                    shrinkWrap: true,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
                        child: Text(strings.cliMatching(query), style: StafettType.metaBold.copyWith(color: colors.inkMuted)),
                      ),
                      for (final command in found)
                        ListTile(
                          key: Key('cli-found-${command.line}'),
                          dense: true,
                          title: Text(command.line, style: mono),
                          subtitle: Text(command.what, style: StafettType.meta.copyWith(color: colors.inkMuted)),
                          onTap: () => _pick(command),
                        ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(Space.m),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('cli-line'),
                      controller: _line,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: mono,
                      textInputAction: TextInputAction.send,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(hintText: strings.cliHint),
                    ),
                  ),
                  const SizedBox(width: Space.s),
                  FilledButton(key: const Key('cli-send'), onPressed: _busy || query.isEmpty ? null : _send, child: Text(strings.cliSend)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
