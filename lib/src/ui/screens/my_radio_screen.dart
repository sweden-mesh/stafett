import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_state.dart';
import '../../background/link_service.dart';
import '../../firstrun/factory_name.dart';
import '../../firstrun/kept_radio.dart';
import '../../firstrun/phone_permissions.dart';
import '../../link/chosen_link.dart';
import '../../link/link.dart';
import '../../radio/contact_tidy.dart';
import '../../radio/outbox.dart';
import '../../radio/preset.dart';
import '../../radio/radio_exception.dart';
import '../../radio/radio_session.dart';
import '../../scope/region_announcement.dart';
import '../../store/chat_store.dart';
import '../status_line.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';
import '../widgets/rebuild_on.dart';

/// The region's name in what the owner typed, as the scope controller takes it: without the spaces
/// around it, a `#` in front and capital letters. Null when what is left is not a region's name.
String? regionNameTyped(String typed) {
  var name = typed.trim().toLowerCase();
  if (name.startsWith('#')) name = name.substring(1);
  return RegionAnnouncement.isRegionName(name) ? name : null;
}

/// The link's state in the status line's words, without the repeaters and without "Tap to ...".
StatusWords linkWords(AppStatus status) => status.link == LinkState.connected && status.isStarted
    ? const StatusWords(Strings.connected)
    : statusWords(status, hasRadio: true);

/// What to do about a link that is off by a fault. Null when there is nothing to say: a link has
/// no fault while it is not off, or was closed on purpose.
String? linkTodo(AppStatus status) => switch (status.fault) {
  null => null,
  LinkFault.bluetoothOff => Strings.doBluetoothOn,
  LinkFault.staleBond || LinkFault.pairingRefused => Strings.doPairAgain,
  LinkFault.permissionMissing => Strings.doAllowAgain,
  LinkFault.outOfRange || LinkFault.radioGone || LinkFault.other => Strings.doOutOfRange,
};

/// A public key as it is shown: lower-case hex in groups of 8.
String keyInGroups(List<int> key) {
  final hex = keyHex(key);
  return [for (var i = 0; i < hex.length; i += 8) hex.substring(i, i + 8 > hex.length ? hex.length : i + 8)].join(' ');
}

/// A public key as it is copied: lower-case hex, unbroken.
String keyHex(List<int> key) => key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// "My radio": what the radio is and how it is doing, and one closed corner for the owner who
/// knows what a region is.
///
/// The plain part: the name and a way to change it, the model and firmware as the radio says
/// them, the link and its state, the repeaters heard, the radio settings with what the preset
/// check found, and "Use another radio". While the radio is not connected only the name, the link
/// and the two ways to the pairing are shown.
///
/// "Advanced", closed until it is opened: the region in use with the owner's four choices, the
/// radio's public key, and how full its contact list is.
///
/// With a [service]: one switch for staying connected in the background, with what it means in
/// the state it is in. With [permissions], and notifications refused: one sentence that says so
/// and a button to the phone's settings. It is asked again each time the app comes to the front. Nothing else belongs here: no position,
/// no telemetry, no repeater administration, and no key but the public one.
class MyRadioScreen extends StatefulWidget {
  const MyRadioScreen({
    super.key,
    required this.app,
    required this.link,
    required this.countryCode,
    this.service,
    this.permissions,
    required this.onSearch,
    required this.onUseAnother,
  });

  final AppState app;
  final ChosenLink link;

  /// The phone's country, for the preset check. Null when it is not known.
  final String? countryCode;

  /// The foreground service and its switch. Null where there is none: no switch is shown.
  final LinkService? service;

  /// For whether notifications are allowed, and the way to the phone's settings.
  final PhonePermissions? permissions;

  /// Opens the pairing with the remembered radio kept, for a radio that is away or has a fault.
  final VoidCallback onSearch;

  /// Disconnects, forgets the remembered radio and opens the pairing.
  final Future<void> Function() onUseAnother;

  @override
  State<MyRadioScreen> createState() => _MyRadioScreenState();
}

class _MyRadioScreenState extends State<MyRadioScreen> {
  /// From how many bytes left the name field says how much room there is.
  static const int _sayRoomFrom = 8;

  final TextEditingController _name = TextEditingController();
  final TextEditingController _region = TextEditingController();
  KeptRadio? _kept;
  StreamSubscription<bool>? _front;

  /// Whether Android lets the app show notifications. Null until it has answered.
  bool? _mayNotify;
  bool _naming = false;
  bool _busy = false;
  bool _forgetting = false;
  bool _advanced = false;
  bool _copied = false;
  String? _nameProblem;
  String? _settingsProblem;

  AppState get _app => widget.app;

  @override
  void initState() {
    super.initState();
    _name.addListener(_changed);
    _region.addListener(_changed);
    final owner = OwnerScope.of(_app.status.scope);
    if (owner.name != null) _region.text = owner.name!;
    _app.store.loadKeptRadio().then((kept) {
      if (mounted) setState(() => _kept = kept);
    });
    _front = _app.attention.lifecycle.changes.listen((inFront) {
      if (inFront) _askNotifications();
    });
    _askNotifications();
  }

  Future<void> _askNotifications() async {
    final may = await widget.permissions?.hasNotifications();
    if (mounted && may != _mayNotify) setState(() => _mayNotify = may);
  }

  Future<void> _switchService() async {
    final service = widget.service!;
    await service.setOn(!service.on);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _front?.cancel();
    _name.dispose();
    _region.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  void _startNaming(String current) {
    setState(() {
      _name.text = current;
      _naming = true;
      _nameProblem = null;
    });
  }

  Future<void> _saveName() async {
    setState(() => _busy = true);
    String? problem;
    try {
      await _app.setRadioName(_name.text);
    } on RadioException {
      problem = Strings.radioNoAnswer;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _nameProblem = problem;
      _naming = problem != null;
    });
  }

  Future<void> _switchSettings(RadioParameters usual) async {
    setState(() => _busy = true);
    String? problem;
    try {
      await _app.session.setRadioParameters(usual);
    } on RadioException {
      problem = Strings.radioNoAnswer;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _settingsProblem = problem;
    });
  }

  Future<void> _forget() async {
    setState(() => _busy = true);
    await widget.onUseAnother();
  }

  void _useRegion() {
    final name = regionNameTyped(_region.text);
    if (name == null) return;
    FocusScope.of(context).unfocus();
    _app.scope.chooseScope(name);
  }

  Future<void> _copyKey(List<int> key) async {
    await Clipboard.setData(ClipboardData(text: keyHex(key)));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text(Strings.myRadio)),
      body: SafeArea(
        child: RebuildOn(
          streams: [_app.statuses, widget.link.states, _app.contacts.changed],
          builder: _parts,
        ),
      ),
    );
  }

  Widget _parts(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final status = _app.status;
    final info = _app.session.selfInfo;
    final device = _app.session.deviceInfo;
    final kept = _kept;
    final known = (info?.name ?? kept?.name ?? '').trim();
    final name = known.isEmpty ? Strings.radioWithoutName : known;
    final link = linkWords(status);
    final todo = linkTodo(status);
    final onUsb = kept?.kind == RadioKind.usb;

    return ListView(
      padding: const EdgeInsets.only(bottom: Space.l),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
          child: Text(name, key: const Key('radio-name'), style: StafettType.display.copyWith(color: colors.ink)),
        ),
        if (info != null && !_naming)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: Space.s),
              child: TextButton(onPressed: () => _startNaming(known), child: const Text(Strings.changeName)),
            ),
          ),
        if (info != null && _naming) ..._nameParts(colors, body, known),
        if (info == null || _naming) const SizedBox(height: Space.m),
        if (info != null && device != null) ...[
          _Words(Strings.modelAndFirmware(device.model, device.version), key: const Key('model'), style: body),
          const SizedBox(height: Space.s),
        ],
        _LinkLine(kind: onUsb ? Strings.onUsb : Strings.onBluetooth, state: link, todo: todo),
        if (info != null) ...[
          const SizedBox(height: Space.s),
          _Words(Strings.repeatersHeard(status.repeatersHeard), key: const Key('repeaters'), style: body),
          const SizedBox(height: Space.s),
          ..._settingsParts(colors, body, checkPreset(info, widget.countryCode), RadioParameters.of(info)),
        ] else ...[
          const SizedBox(height: Space.s),
          _Words(Strings.restWhenConnected, style: body),
        ],
        if (widget.service != null || _mayNotify == false) ..._backgroundParts(colors, body),
        const SizedBox(height: Space.l),
        if (status.link == LinkState.off && !_forgetting)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
            child: OutlinedButton(onPressed: widget.onSearch, child: const Text(Strings.searchForRadios)),
          ),
        ..._forgetParts(body, name),
        if (info != null) ...[
          const SizedBox(height: Space.l),
          const Divider(),
          _Fold(open: _advanced, onTap: () => setState(() => _advanced = !_advanced)),
          if (_advanced) ..._advancedParts(colors, body, status, info.publicKey, device?.maxContacts ?? 0),
        ],
      ],
    );
  }

  List<Widget> _nameParts(StafettColors colors, TextStyle body, String current) {
    final problem = nameProblem(_name.text, limit: RadioSession.maxNameBytes);
    final left = RadioSession.maxNameBytes - nameBytes(_name.text);
    final String? room = left < 0
        ? Strings.tooLongBy(-left)
        : left <= _sayRoomFrom
        ? Strings.roomLeft(left)
        : null;
    final same = _name.text.trim() == current;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
        child: Semantics(
          label: Strings.nameHint,
          child: TextField(
            key: const Key('name'),
            controller: _name,
            style: body,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(hintText: Strings.nameHint),
          ),
        ),
      ),
      if (room != null) ...[
        const SizedBox(height: Space.s),
        _Words(
          room,
          key: const Key('name-room'),
          style: left < 0 ? StafettType.metaBold.copyWith(color: colors.warning) : StafettType.meta.copyWith(color: colors.inkMuted),
        ),
      ],
      if (_nameProblem != null) ...[
        const SizedBox(height: Space.s),
        _Words(_nameProblem!, key: const Key('name-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton(
              onPressed: _busy || problem != null || same ? null : _saveName,
              child: const Text(Strings.saveName),
            ),
            const SizedBox(height: Space.s),
            OutlinedButton(
              onPressed: _busy ? null : () => setState(() => _naming = false),
              child: Text(current.isEmpty ? Strings.keepNoName : Strings.keepName(current), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    ];
  }

  /// The settings in one line, and what the preset check found: the usual ones, or not the usual
  /// ones with the one button of the first run. For a country with no preset, nothing more.
  List<Widget> _settingsParts(StafettColors colors, TextStyle body, PresetCheck check, RadioParameters now) {
    String written(RadioParameters p) => Strings.radioSettings(
      frequencyKhz: p.frequencyKhz,
      bandwidthHz: p.bandwidthHz,
      spreadingFactor: p.spreadingFactor,
      codingRate: p.codingRate,
    );
    final country = widget.countryCode;
    final line = Strings.settingsNow(written(now));
    return [
      _Words(
        check is PresetFine && country != null ? '$line ${Strings.settingsUsual(country)}' : line,
        key: const Key('settings'),
        style: body,
      ),
      if (check is PresetMismatch && country != null) ...[
        const SizedBox(height: Space.s),
        _Words(Strings.presetWhy(country), key: const Key('settings-differ'), style: body),
        const SizedBox(height: Space.s),
        _Words(Strings.presetUsual(country), style: StafettType.meta.copyWith(color: colors.inkMuted)),
        _Words(written(check.suggested), style: StafettType.meta.copyWith(color: colors.ink)),
        if (_settingsProblem != null) ...[
          const SizedBox(height: Space.s),
          _Words(_settingsProblem!, key: const Key('settings-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
          child: FilledButton(
            onPressed: _busy ? null : () => _switchSettings(check.suggested),
            child: const Text(Strings.switchSettings),
          ),
        ),
      ],
    ];
  }

  /// The switch for staying connected with what it means, and what refused notifications cost.
  List<Widget> _backgroundParts(StafettColors colors, TextStyle body) {
    final service = widget.service;
    return [
      const SizedBox(height: Space.m),
      if (service != null) ...[
        _Switch(title: Strings.stayConnected, on: service.on, onTap: _switchService),
        _Words(
          service.on ? Strings.stayConnectedOn : Strings.stayConnectedOff,
          key: const Key('service-what'),
          style: StafettType.meta.copyWith(color: colors.inkMuted),
        ),
      ],
      if (_mayNotify == false) ...[
        const SizedBox(height: Space.m),
        _Words(Strings.notificationsRefused, key: const Key('notifications-refused'), style: body),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
          child: OutlinedButton(
            onPressed: widget.permissions!.openAppSettings,
            child: const Text(Strings.openSettings),
          ),
        ),
      ],
    ];
  }

  /// "Use another radio", and after its press the one sentence and the two answers.
  List<Widget> _forgetParts(TextStyle body, String name) {
    if (!_forgetting) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: OutlinedButton(
            onPressed: () => setState(() => _forgetting = true),
            child: const Text(Strings.useAnotherRadio),
          ),
        ),
      ];
    }
    return [
      _Words(Strings.forgetWhy(name), key: const Key('forget-why'), style: body),
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton(onPressed: _busy ? null : _forget, child: const Text(Strings.forgetRadio)),
            const SizedBox(height: Space.s),
            OutlinedButton(
              onPressed: _busy ? null : () => setState(() => _forgetting = false),
              child: const Text(Strings.keepRadio),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _advancedParts(StafettColors colors, TextStyle body, AppStatus status, List<int> publicKey, int room) {
    final owner = OwnerScope.of(status.scope);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final typed = _region.text.trim();
    final named = regionNameTyped(typed);
    final bad = typed.isNotEmpty && named == null;
    return [
      const _Heading(Strings.region),
      _Words(Strings.regionInUse(status.scope), key: const Key('region-in-use'), style: body),
      const SizedBox(height: Space.s),
      _Words(Strings.regionWhat, style: muted),
      const SizedBox(height: Space.s),
      _Choice(
        key: const Key('region-automatic'),
        title: Strings.regionAutomatic,
        what: Strings.regionAutomaticWhat,
        chosen: owner.isAutomatic,
        onTap: _app.scope.chooseAutomatic,
      ),
      const Divider(indent: Space.m),
      _Choice(
        key: const Key('region-none'),
        title: Strings.regionNone,
        what: Strings.regionNoneWhat,
        chosen: owner.noScope,
        onTap: _app.scope.chooseNoScope,
      ),
      const Divider(indent: Space.m),
      _Choice(
        key: const Key('region-radio'),
        title: Strings.regionRadio,
        what: _app.scope.radioCanDecide ? Strings.regionRadioWhat : Strings.regionRadioCannot,
        chosen: owner.radioDecides,
        onTap: _app.scope.radioCanDecide ? _app.scope.letRadioDecide : null,
      ),
      const Divider(indent: Space.m),
      _Choice(
        key: const Key('region-named'),
        title: Strings.regionNamed,
        what: Strings.regionNamedWhat,
        chosen: owner.name != null,
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, 0),
        child: Semantics(
          label: Strings.regionNameHint,
          child: TextField(
            key: const Key('region-name'),
            controller: _region,
            style: body,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _useRegion(),
            decoration: const InputDecoration(hintText: Strings.regionNameHint),
          ),
        ),
      ),
      const SizedBox(height: Space.s),
      _Words(
        bad ? Strings.regionNameBad : Strings.regionNameForm,
        key: const Key('region-form'),
        style: bad ? StafettType.metaBold.copyWith(color: colors.warning) : muted,
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
        child: OutlinedButton(
          onPressed: named == null || named == owner.name ? null : _useRegion,
          child: const Text(Strings.useRegion),
        ),
      ),
      const _Heading(Strings.publicKey),
      _Words(keyInGroups(publicKey), key: const Key('public-key'), style: body),
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.m, 0),
        child: Row(
          children: [
            TextButton(onPressed: () => _copyKey(publicKey), child: const Text(Strings.copyKey)),
            if (_copied) ...[
              const SizedBox(width: Space.s),
              Text(Strings.keyCopied, key: const Key('key-copied'), style: muted),
            ],
          ],
        ),
      ),
      const _Heading(Strings.contacts),
      _Words(Strings.contactsOnRadio(_app.contacts.contacts.length, room), key: const Key('contacts'), style: body),
      const SizedBox(height: Space.s),
      _Words(Strings.contactsTidy(tidyFillPercent), style: muted),
    ];
  }
}

/// Text at the screen's margin, short of the right edge so that a line is not too long to read.
class _Words extends StatelessWidget {
  const _Words(this.words, {super.key, required this.style});

  final String words;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.l, 0),
      child: Text(words, style: style),
    );
  }
}

/// A part of "Advanced": its name, at the size of a row's name.
class _Heading extends StatelessWidget {
  const _Heading(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.s),
      child: Semantics(
        header: true,
        child: Text(words, style: StafettType.title.copyWith(color: StafettColors.of(context).ink)),
      ),
    );
  }
}

/// The link's state in the status line's words, then how the radio is reached and, for a link
/// that is off, what to do. A fault is bold, in the warning colour, with the struck-through bar
/// before it, as on the status line.
class _LinkLine extends StatelessWidget {
  const _LinkLine({required this.kind, required this.state, required this.todo});

  final String kind;
  final StatusWords state;
  final String? todo;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final after = todo == null ? kind : '$todo $kind';
    if (!state.isFault) return _Words('${state.words} $after', key: const Key('link'), style: body);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.l, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 5, right: Space.s),
                child: ExcludeSemantics(child: DeliveryMark(state: DeliveryState.failed, showWords: false)),
              ),
              Expanded(
                child: Text(state.words, key: const Key('link'), style: StafettType.bodyBold.copyWith(color: colors.warning)),
              ),
            ],
          ),
          const SizedBox(height: Space.xs),
          Text(after, key: const Key('link-todo'), style: body),
        ],
      ),
    );
  }
}

/// A switch as this app draws one: what it is for, and the word "On" or "Off" in a box that is
/// filled while it is on. The whole row is the tap target, and nothing moves.
class _Switch extends StatelessWidget {
  const _Switch({required this.title, required this.on, required this.onTap});

  final String title;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      toggled: on,
      child: InkWell(
        key: const Key('service-switch'),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: Shape.touch),
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Row(
            children: [
              Expanded(child: Text(title, style: StafettType.bodyBold.copyWith(color: colors.ink))),
              const SizedBox(width: Space.m),
              Container(
                constraints: const BoxConstraints(minWidth: Space.xxl),
                padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xs),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on ? colors.ink : null,
                  border: Border.all(color: colors.ink, width: Shape.line),
                  borderRadius: BorderRadius.circular(Shape.corner),
                ),
                child: Text(
                  on ? Strings.switchOn : Strings.switchOff,
                  key: const Key('service-state'),
                  style: StafettType.metaBold.copyWith(color: on ? colors.paper : colors.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The row that opens and closes "Advanced". Nothing moves: the part is there or it is not.
class _Fold extends StatelessWidget {
  const _Fold({required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        key: const Key('advanced'),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: Shape.touch),
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Row(
            children: [
              Expanded(child: Text(Strings.advanced, style: StafettType.bodyBold.copyWith(color: colors.ink))),
              Text(
                open ? Strings.hide : Strings.show,
                style: StafettType.meta.copyWith(color: colors.ink, decoration: TextDecoration.underline),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the owner's choices for the region: its name, one sentence about it, and the word
/// "Chosen" on the one that holds. With no [onTap] it cannot be chosen by a tap: the head of the
/// field under it, and a choice this radio does not have.
class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.title, required this.what, required this.chosen, this.onTap});

  final String title;
  final String what;
  final bool chosen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      button: onTap != null,
      selected: chosen,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Shape.row),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(title, style: StafettType.bodyBold.copyWith(color: colors.ink))),
                    if (chosen) Text(Strings.chosen, style: StafettType.metaBold.copyWith(color: colors.ink)),
                  ],
                ),
                const SizedBox(height: Space.xs),
                Text(what, style: StafettType.meta.copyWith(color: colors.inkMuted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
