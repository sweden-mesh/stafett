import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../app/app_state.dart';
import '../../app/repeater_control.dart';
import '../../app/secrets.dart';
import '../../radio/contact.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/label_row.dart';
import '../widgets/position_map.dart';
import '../widgets/sheet.dart';
import 'repeater_advanced.dart';

/// What a `get` gives: the value after "> ", or the whole answer when it has no such start.
String getValue(String reply) => reply.startsWith('> ') ? reply.substring(2).trim() : reply.trim();

/// Whether a repeater's name follows the Swedish pattern `SE-<county>-<place>`.
bool followsNamePattern(String name) => RegExp(r'^SE-[A-Z]{2,4}-\S.*$').hasMatch(name.trim());

/// A name that follows the pattern, for one that does not: the county from the home region
/// ("se-jkp" gives JKP) and the first word of the name as the place. Null when either is missing.
String? suggestedName(String name, String? homeRegion) {
  final county = RegExp(r'^se-([a-z]{2,4})$').firstMatch(homeRegion?.trim().toLowerCase() ?? '')?.group(1);
  final place = name.trim().split(RegExp(r'\s+')).first.replaceAll(RegExp(r'[^\p{L}\p{N}_]', unicode: true), '');
  if (county == null || place.isEmpty) return null;
  return 'SE-${county.toUpperCase()}-$place';
}

/// What a region command's answer names: " home is se-jkp" and " default scope is se" give the
/// last word; `*` and `<null>` are none.
String? regionIn(String reply) {
  final last = reply.trim().split(' ').last;
  return last == '*' || last == '<null>' || last.isEmpty ? null : last;
}

/// One line of the repeater's `region` answer (src/helpers/RegionMap.cpp, printChildRegions): the
/// region tree, a region a line, a child indented one space under its parent, `^` after the home
/// region's name and ` F` when it lets floods through, e.g. "* F", " se F", "  se-jkp^ F". `*` is
/// the messages that name no region.
class RegionLine {
  const RegionLine(this.name, {required this.flood, this.home = false});

  final String name;
  final bool flood;
  final bool home;

  @override
  bool operator ==(Object other) => other is RegionLine && other.name == name && other.flood == flood && other.home == home;

  @override
  int get hashCode => Object.hash(name, flood, home);

  @override
  String toString() => 'RegionLine($name${home ? '^' : ''}${flood ? ' F' : ''})';
}

/// The lines of a `region` answer, in its order. A line that is no region line (an error, an older
/// firmware's "Unknown command") is left out.
List<RegionLine> regionLines(String reply) {
  final all = <RegionLine>[];
  for (final raw in reply.split('\n')) {
    final match = RegExp(r'^([^\s^]+)(\^?)( F)?$').firstMatch(raw.trim());
    if (match == null || !isRegionName(match.group(1)!)) continue;
    all.add(RegionLine(match.group(1)!, flood: match.group(3) != null, home: match.group(2)!.isNotEmpty));
  }
  return all;
}

/// A name the firmware takes for a region (RegionEntry.h: letters, digits, '-', '$' and '#', at
/// most 30 bytes), or `*`. The app writes new ones in lower case, as the national names are.
bool isRegionName(String name) => name == '*' || RegExp(r'^[\p{L}0-9$#][\p{L}0-9$#-]*$', unicode: true).hasMatch(name) && name.length <= 30;

/// The lines that let floods of [name] through, then save: `allowf` for a region the repeater
/// has, and `put` first for one it has not. `put` is never sent for one it has: on a region that
/// exists it moves the region to the top of the tree (RegionMap::putRegion).
List<String> allowRegionLines(String name, Iterable<String> known) => [
  if (!known.contains(name)) 'region put $name',
  'region allowf $name',
  'region save',
];

/// The lines that stop floods of [name], then save. `denyf` rather than `remove`: it keeps the
/// region, its place in the tree, and any home or default that names it, and works on `*` and on a
/// region with regions under it, which `remove` refuses ("Err - not empty").
List<String> denyRegionLines(String name) => ['region denyf $name', 'region save'];

/// The point the two numbers name, or null: not numbers, off the globe, or both 0, which is how
/// the firmware says it has no position.
LatLng? positionOf(String lat, String lon) {
  final a = double.tryParse(lat.trim());
  final b = double.tryParse(lon.trim());
  if (a == null || b == null || a.abs() > 90 || b.abs() > 180 || (a == 0 && b == 0)) return null;
  return LatLng(a, b);
}

/// The choices for the advert to the whole mesh (operator 2026-12-20): off, every 23 h, every 47 h.
/// The firmware's `flood.advert.interval`, in hours, 0 for off.
const List<int> advertHours = [0, 23, 47];

/// The plain controls of a repeater's owner (NEWCOMER-APP-27, answer 2; mockups 09-12): the name,
/// with a suggestion only when it is off the pattern; the position; the home and default regions;
/// the advert to the whole mesh as a dropdown; the admin password; and the actions. Each is read
/// with the firmware's own `get` and changed with its `set` or command (src/helpers/CommonCLI.cpp),
/// one line at a time, and what the repeater answered is said under it.
///
/// The allowed regions (mockup 10) are the regions whose floods the repeater lets through, as chips
/// under the default region: × stops them, "Add a region" lets one through.
///
/// The position is shown on a map when the app has map tiles (NEWCOMER-APP-35, mockup 09): a tap
/// moves the pin and writes its position in the two number fields under the map, which stay the
/// exact values; Save sends them as before.
class OwnerControls extends StatefulWidget {
  const OwnerControls({super.key, required this.app, required this.contact, required this.now});

  final AppState app;
  final Contact contact;
  final DateTime Function() now;

  @override
  State<OwnerControls> createState() => _OwnerControlsState();
}

class _OwnerControlsState extends State<OwnerControls> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _lat = TextEditingController();
  final TextEditingController _lon = TextEditingController();
  final TextEditingController _home = TextEditingController();
  final TextEditingController _default = TextEditingController();
  String? _savedName;
  String? _homeRegion;
  int? _advert;
  String? _clock;

  /// The regions whose floods the repeater lets through, in its order; null until `region` answers.
  List<String>? _allowed;

  /// Every region the repeater has, flood or not.
  Set<String> _known = {};
  bool _kept = false;

  /// What the repeater answered last, by the part it was for.
  final Map<String, String> _notes = {};
  final Set<String> _busy = {};

  /// The fields still waiting for their first answer: each says "Reading…" until its answer or its
  /// wait ends (NEWCOMER-APP-34). About 2.5 s a line over a direct way, so the last field waits
  /// some 20 s, and an empty field must not look like an unset value meanwhile.
  final Set<String> _reading = {'name', 'lat', 'lon', 'home', 'default', 'allowed', 'advert'};

  @override
  void initState() {
    super.initState();
    _readAll();
  }

  @override
  void dispose() {
    for (final field in [_name, _lat, _lon, _home, _default]) {
      field.dispose();
    }
    super.dispose();
  }

  /// [by]: through that radio, also when another has taken over: it is the one that knows why no answer came.
  Future<String?> _ask(String line, [RepeaterControl? by]) => (by ?? widget.app.remote).command(widget.contact, line);

  /// One line at a time, as the repeater answers one at a time.
  Future<void> _readAll() async {
    _kept = await widget.app.secrets.read(adminPasswordName(widget.contact)) != null;
    // Each answer is used only while the card is still open.
    Future<String?> read(String line) async {
      final answer = await _ask(line);
      return mounted ? answer : null;
    }

    // A `get` answers "> value"; anything else (an older firmware's "Unknown command") is no value.
    Future<String?> get(String key) async {
      final answer = await read('get $key');
      return answer != null && answer.startsWith('> ') ? getValue(answer) : null;
    }

    // The field's answer has come, or its wait has ended.
    void done(String part) {
      if (mounted) setState(() => _reading.remove(part));
    }

    final name = await get('name');
    if (name != null) _name.text = _savedName = name;
    done('name');
    final lat = await get('lat');
    if (lat != null) _lat.text = lat;
    done('lat');
    final lon = await get('lon');
    if (lon != null) _lon.text = lon;
    done('lon');
    final home = await read('region home');
    if (home != null && home.contains(' home is ')) _home.text = _homeRegion = regionIn(home) ?? '';
    done('home');
    final fallback = await read('region default');
    if (fallback != null && fallback.contains(' scope is ')) _default.text = regionIn(fallback) ?? '';
    done('default');
    final regions = await read('region');
    final lines = regions == null ? const <RegionLine>[] : regionLines(regions);
    if (lines.isNotEmpty) {
      _known = {for (final line in lines) line.name};
      _allowed = [for (final line in lines) if (line.flood) line.name];
    }
    done('allowed');
    final advert = await get('flood.advert.interval');
    if (advert != null) _advert = int.tryParse(advert);
    done('advert');
    final clock = await read('clock');
    if (clock != null && clock.contains('UTC')) _clock = clock.trim();
    if (mounted) setState(() {});
  }

  /// Sends [lines] in turn and says how the last one went under [part]. True when all were taken.
  Future<bool> _send(String part, List<String> lines) async {
    setState(() {
      _busy.add(part);
      _notes.remove(part);
    });
    final remote = widget.app.remote;
    String? reply;
    for (final line in lines) {
      reply = await _ask(line, remote);
      if (reply == null || _refused(reply)) break;
    }
    if (!mounted) return false;
    final ok = reply != null && !_refused(reply);
    setState(() {
      _busy.remove(part);
      _notes[part] = reply == null ? (remote.outOfReach ? strings.remoteOutOfReach : strings.ctlNoAnswer) : (ok ? strings.ctlSaved : strings.ctlRefused(reply.trim()));
    });
    return ok;
  }

  static bool _refused(String reply) {
    final r = reply.trim().toLowerCase();
    return r.startsWith('err') || r.startsWith('(err') || r.startsWith('error') || r.startsWith('unknown');
  }

  Future<void> _saveName(String name) async {
    if (await _send('name', ['set name ${name.trim()}'])) setState(() => _name.text = _savedName = name.trim());
  }

  Future<void> _changePassword() async {
    final done = await showSheet<bool>(
      context,
      (sheet) => PasswordSheet(app: widget.app, contact: widget.contact),
      tall: true,
    );
    if (mounted && done == true) setState(() => _notes['password'] = strings.ctlPasswordDone);
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final saved = _savedName;
    final suggestion = saved == null || followsNamePattern(saved) ? null : suggestedName(saved, _homeRegion);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(strings.ctlName),
        _field('name', _name),
        if (saved != null && !followsNamePattern(saved)) ...[
          const SizedBox(height: Space.s),
          Text(
            suggestion == null ? strings.ctlNamePattern : '${strings.ctlNamePattern} ${strings.ctlNameSuggest(suggestion)}',
            key: const Key('ctl-name-pattern'),
            style: body,
          ),
          if (suggestion != null) ...[
            const SizedBox(height: Space.s),
            OutlinedButton(
              key: const Key('ctl-name-use'),
              onPressed: _busy.contains('name') ? null : () => _saveName(suggestion),
              child: Text(strings.ctlNameUse(suggestion)),
            ),
            Text(strings.ctlNameOnlySuggestion, style: muted),
          ],
        ],
        _saveButton('name', () => _saveName(_name.text), enabled: _name.text.trim().isNotEmpty && _name.text.trim() != saved),
        _note('name'),
        _Heading(strings.ctlPosition),
        Text(strings.ctlPositionWhy, style: muted),
        const SizedBox(height: Space.s),
        ..._map(muted),
        LabelRow(
          label: _field('lat', _lat, hint: strings.ctlLatitude, number: true),
          value: _field('lon', _lon, hint: strings.ctlLongitude, number: true),
          beside: (lat, lon) => Row(children: [Expanded(child: lat), const SizedBox(width: Space.s), Expanded(child: lon)]),
        ),
        _saveButton('position', () => _send('position', ['set lat ${_lat.text.trim()}', 'set lon ${_lon.text.trim()}']),
            enabled: double.tryParse(_lat.text.trim()) != null && double.tryParse(_lon.text.trim()) != null),
        _note('position'),
        _Heading(strings.ctlRegions),
        Text(strings.ctlRegionsWhy, style: muted),
        const SizedBox(height: Space.s),
        Text(strings.ctlHome, style: StafettType.metaBold.copyWith(color: colors.inkMuted)),
        _field('home', _home),
        const SizedBox(height: Space.s),
        Text(strings.ctlDefault, style: StafettType.metaBold.copyWith(color: colors.inkMuted)),
        _field('default', _default),
        Text(strings.ctlDefaultWhy, style: muted),
        _saveButton('regions', () async {
          final home = _home.text.trim().toLowerCase();
          final fallback = _default.text.trim().toLowerCase();
          if (await _send('regions', [
            if (home.isNotEmpty) 'region home $home',
            'region default ${fallback.isEmpty ? '<null>' : fallback}',
            'region save',
          ])) {
            setState(() => _homeRegion = home);
          }
        }),
        _note('regions'),
        ..._allowedRegions(colors),
        _Heading(strings.ctlAdvert),
        DropdownButton<int>(
          key: const Key('ctl-advert'),
          isExpanded: true,
          value: _advert,
          hint: _reading.contains('advert') ? Text(strings.ctlReading, key: const Key('ctl-advert-reading'), style: muted) : null,
          items: [
            for (final hours in {...advertHours, ?_advert})
              DropdownMenuItem(value: hours, child: Text(hours == 0 ? strings.ctlAdvertOff : strings.ctlAdvertEvery(hours), style: body)),
          ],
          onChanged: _busy.contains('advert') || _reading.contains('advert')
              ? null
              : (hours) async {
                  if (hours == null || hours == _advert) return;
                  if (await _send('advert', ['set flood.advert.interval $hours'])) setState(() => _advert = hours);
                },
        ),
        Text(strings.ctlAdvertWhy, style: muted),
        _note('advert'),
        _Heading(strings.ctlPassword),
        Text(_kept ? strings.ctlPasswordKept : strings.ctlPasswordNotKept, style: muted),
        const SizedBox(height: Space.s),
        OutlinedButton(key: const Key('ctl-password'), onPressed: _changePassword, child: Text(strings.ctlPasswordChange)),
        _note('password'),
        _Heading(strings.ctlActions),
        _action('restart', strings.ctlRestart, strings.ctlRestartWhy, ['reboot']),
        _action('advert-now', strings.ctlAdvertNow, strings.ctlAdvertNowWhy, ['advert.zerohop']),
        _action(
          'clock',
          strings.ctlClock,
          _clock == null ? null : strings.ctlClockWhy(_clock!),
          ['time ${widget.now().millisecondsSinceEpoch ~/ 1000}'],
        ),
        const SizedBox(height: Space.m),
        OwnerAdvanced(app: widget.app, contact: widget.contact),
      ],
    );
  }

  /// The map over the two number fields, once both are read; nothing when the app has no tiles.
  List<Widget> _map(TextStyle muted) {
    final tiles = widget.app.mapTiles;
    if (tiles == null) return const [];
    if (_reading.contains('lat') || _reading.contains('lon')) {
      return [
        SizedBox(
          height: PositionMap.height,
          child: Center(child: Text(strings.ctlReading, key: const Key('ctl-map-reading'), style: muted)),
        ),
        const SizedBox(height: Space.s),
      ];
    }
    final pin = positionOf(_lat.text, _lon.text);
    final self = widget.app.session.selfInfo;
    return [
      PositionMap(
        tiles: tiles,
        pin: pin,
        center: pin ??
            positionOf('${widget.contact.latitude}', '${widget.contact.longitude}') ??
            positionOf('${self?.latitude}', '${self?.longitude}') ??
            PositionMap.sweden,
        onPick: (point) => setState(() {
          _lat.text = point.latitude.toStringAsFixed(5);
          _lon.text = point.longitude.toStringAsFixed(5);
        }),
      ),
      const SizedBox(height: Space.xs),
      Text(strings.ctlMapTap, style: muted),
      const SizedBox(height: Space.s),
    ];
  }

  /// "Allowed regions": a chip a region, × to stop its floods, and "Add a region".
  List<Widget> _allowedRegions(StafettColors colors) {
    final allowed = _allowed;
    final reading = _reading.contains('allowed');
    if (allowed == null && !reading) return const [];
    final busy = _busy.contains('allowed');
    return [
      const SizedBox(height: Space.m),
      Text(strings.ctlAllowed, style: StafettType.metaBold.copyWith(color: colors.inkMuted)),
      const SizedBox(height: Space.s),
      if (reading)
        Text(strings.ctlReading, key: const Key('ctl-allowed-reading'), style: StafettType.meta.copyWith(color: colors.inkMuted))
      else ...[
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          children: [
            // The regions in the repeater's order, and the messages with no region last (mockup 10).
            for (final name in [...allowed!.where((n) => n != '*'), if (allowed.contains('*')) '*'])
              InputChip(
                key: Key('ctl-allowed-$name'),
                // A chip has one line: the longest words are drawn smaller at the largest text sizes, not cut.
                label: FittedBox(fit: BoxFit.scaleDown, child: Text(name == '*' ? strings.ctlNoRegion : name)),
                onDeleted: busy ? null : () => _deny(name),
                deleteButtonTooltipMessage: strings.ctlAllowedRemove(name == '*' ? strings.ctlNoRegion : name),
              ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(key: const Key('ctl-allowed-add'), onPressed: busy ? null : _addRegion, child: Text(strings.ctlAllowedAdd)),
        ),
      ],
      _note('allowed'),
    ];
  }

  Future<void> _deny(String name) async {
    if (await _send('allowed', denyRegionLines(name))) setState(() => _allowed!.remove(name));
  }

  Future<void> _addRegion() async {
    final name = await showDialog<String>(context: context, builder: (context) => const _AddRegionDialog());
    if (name == null || !mounted) return;
    if (await _send('allowed', allowRegionLines(name, _known))) {
      setState(() {
        _known.add(name);
        if (!_allowed!.contains(name)) _allowed!.add(name);
      });
    }
  }

  Widget _field(String part, TextEditingController controller, {String? hint, bool number = false}) => TextField(
    key: Key('ctl-$part'),
    controller: controller,
    readOnly: _reading.contains(part),
    keyboardType: number ? const TextInputType.numberWithOptions(signed: true, decimal: true) : TextInputType.text,
    style: StafettType.body.copyWith(color: StafettColors.of(context).ink),
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(hintText: _reading.contains(part) ? strings.ctlReading : hint),
  );

  Widget _saveButton(String part, VoidCallback onSave, {bool enabled = true}) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      key: Key('ctl-$part-save'),
      onPressed: enabled && !_busy.contains(part) ? onSave : null,
      child: Text(strings.ctlSave),
    ),
  );

  Widget _note(String part) {
    final note = _notes[part];
    if (note == null) return const SizedBox.shrink();
    final colors = StafettColors.of(context);
    final good = note == strings.ctlSaved || note == strings.ctlDone || note == strings.ctlPasswordDone;
    return Text(
      note,
      key: Key('ctl-$part-note'),
      style: (good ? StafettType.meta : StafettType.metaBold).copyWith(color: good ? colors.inkMuted : colors.warning),
    );
  }

  Widget _action(String part, String title, String? why, List<String> lines) {
    final colors = StafettColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton(
            key: Key('ctl-$part'),
            onPressed: _busy.contains(part)
                ? null
                : () async {
                    if (await _send(part, lines)) setState(() => _notes[part] = strings.ctlDone);
                  },
            child: Text(title),
          ),
          if (why != null) Text(why, style: StafettType.meta.copyWith(color: colors.inkMuted)),
          _note(part),
        ],
      ),
    );
  }
}

/// "Add a region": a name the firmware takes, in lower case; null when cancelled.
class _AddRegionDialog extends StatefulWidget {
  const _AddRegionDialog();

  @override
  State<_AddRegionDialog> createState() => _AddRegionDialogState();
}

class _AddRegionDialogState extends State<_AddRegionDialog> {
  final TextEditingController _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final typed = _field.text.trim().toLowerCase();
    final ok = typed != '*' && isRegionName(typed);
    return AlertDialog(
      title: Text(strings.ctlAllowedAdd),
      content: TextField(
        key: const Key('ctl-allowed-name'),
        controller: _field,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(hintText: 'se-jkp', errorText: typed.isEmpty || ok ? null : strings.ctlAllowedBadName),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(strings.cancel)),
        TextButton(
          key: const Key('ctl-allowed-add-confirm'),
          onPressed: ok ? () => Navigator.of(context).pop(typed) : null,
          child: Text(strings.ctlAllowedAddYes),
        ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Space.l, bottom: Space.s),
      child: Semantics(header: true, child: Text(words, style: StafettType.title.copyWith(color: StafettColors.of(context).ink))),
    );
  }
}

/// "Change the admin password" (mockup 12): the new one twice, at most 15 characters (the firmware
/// keeps 16 bytes with the zero). It is sent as `password <new>`; the phone keeps it, in place of a
/// remembered one, only after the repeater answers "password now: ...". A password the phone did
/// not remember stays not remembered.
class PasswordSheet extends StatefulWidget {
  const PasswordSheet({super.key, required this.app, required this.contact});

  static const int longest = 15;

  final AppState app;
  final Contact contact;

  @override
  State<PasswordSheet> createState() => _PasswordSheetState();
}

class _PasswordSheetState extends State<PasswordSheet> {
  final TextEditingController _new = TextEditingController();
  final TextEditingController _again = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _change() async {
    final password = _new.text;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final remote = widget.app.remote;
    final reply = await remote.command(widget.contact, 'password $password');
    final took = reply != null && reply.trim().startsWith('password now:');
    if (took) {
      final name = adminPasswordName(widget.contact);
      if (await widget.app.secrets.read(name) != null) await widget.app.secrets.write(name, password);
    }
    if (!mounted) return;
    if (took) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _problem = reply == null ? (remote.outOfReach ? strings.remoteOutOfReach : strings.ctlNoAnswer) : strings.ctlRefused(reply.trim());
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final differ = _again.text.isNotEmpty && _again.text != _new.text;
    final ready = _new.text.isNotEmpty && _new.text.length <= PasswordSheet.longest && _again.text == _new.text;
    return SafeArea(
      top: false,
      minimum: EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(strings.ctlPasswordChange, style: StafettType.bodyBold.copyWith(color: colors.ink)),
            const SizedBox(height: Space.s),
            Text(strings.ctlPasswordWhy(widget.contact.name), style: body),
            const SizedBox(height: Space.m),
            TextField(
              key: const Key('password-new'),
              controller: _new,
              obscureText: true,
              maxLength: PasswordSheet.longest,
              style: body,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: strings.ctlPasswordNew, counterText: ''),
            ),
            const SizedBox(height: Space.s),
            TextField(
              key: const Key('password-again'),
              controller: _again,
              obscureText: true,
              maxLength: PasswordSheet.longest,
              style: body,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: strings.ctlPasswordAgain, counterText: ''),
            ),
            if (differ) Text(strings.ctlPasswordDiffer, key: const Key('password-differ'), style: StafettType.metaBold.copyWith(color: colors.warning)),
            const SizedBox(height: Space.s),
            Text(strings.ctlPasswordKeptAfter, style: muted),
            if (_problem != null) ...[
              const SizedBox(height: Space.s),
              Text(_problem!, key: const Key('password-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
            ],
            const SizedBox(height: Space.m),
            FilledButton(key: const Key('password-change'), onPressed: ready && !_busy ? _change : null, child: Text(strings.ctlPasswordButton)),
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(strings.cancel)),
          ],
        ),
      ),
    );
  }
}
