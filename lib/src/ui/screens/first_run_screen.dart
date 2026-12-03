import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../firstrun/factory_name.dart';
import '../../firstrun/kept_radio.dart';
import '../../firstrun/phone_permissions.dart';
import '../../firstrun/radios.dart';
import '../../firstrun/setup_advert.dart';
import '../../link/ble_link.dart';
import '../../link/ble_radio.dart';
import '../../link/chosen_link.dart';
import '../../link/link.dart';
import '../../radio/outbox.dart';
import '../../radio/preset.dart';
import '../../radio/radio_exception.dart';
import '../../radio/radio_session.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';

/// What the first run works with, besides the app itself.
class FirstRun {
  const FirstRun({
    required this.radios,
    required this.permissions,
    required this.countryCode,
    this.advert = const SetupAdvert(enabled: false),
  });

  final Radios radios;
  final PhonePermissions permissions;

  /// The phone's country, from its language setting. Null when it names none.
  final String? countryCode;

  /// The advert at the end of setup. It transmits, so it is off unless the build turns it on.
  final SetupAdvert advert;
}

enum _Stage { starting, why, refused, searching, connecting, fault, notifications, notificationsOff, name, preset, steps }

/// What went wrong, as the fault page shows it.
class _Fault {
  const _Fault(this.happened, this.todo, {this.settings});

  final String happened;
  final String todo;

  /// Which settings page helps, if one does.
  final _Settings? settings;
}

enum _Settings { app, bluetooth }

/// The first run, from "which radio" to the conversations list: the Bluetooth permission, the list
/// of radios found, the connection, and then what a new radio still needs. Each part is shown
/// only when there is something to ask or say:
/// - the sentence before Android's Bluetooth question (on Android 11 and older, its location
///   question), while the permission is not given;
/// - the sentence before Android's notification question, once;
/// - the name, once per radio, while the radio has the name the firmware gave it;
/// - the radio's settings, when they are not the usual ones in the phone's country;
/// - the three steps, once.
/// At its end the setup advert is sent, if it is switched on and this radio's has not gone out.
/// The screen closes itself when it is done.
class FirstRunScreen extends StatefulWidget {
  const FirstRunScreen({super.key, required this.app, required this.link, required this.firstRun});

  final AppState app;
  final ChosenLink link;
  final FirstRun firstRun;

  @override
  State<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends State<FirstRunScreen> {
  static const Duration _usbLook = Duration(seconds: 2);

  /// From how many bytes left the name field says how much room there is.
  static const int _sayRoomFrom = 8;

  _Stage _stage = _Stage.starting;
  late final BleScanner _scanner = widget.firstRun.radios.scanner();
  StreamSubscription<FoundRadio>? _foundSubscription;
  Timer? _scanEnds;
  Timer? _usbTimer;
  final List<FoundRadio> _found = [];
  List<String> _usb = const [];
  bool _scanning = false;
  bool _busy = false;
  bool _forGood = false;

  /// Android 11 and older: the question before the search is about location.
  bool _needsLocation = false;
  String _target = '';
  bool _targetUsb = false;
  _Fault? _fault;
  String? _problem;
  PresetMismatch? _mismatch;
  final TextEditingController _name = TextEditingController();

  AppState get _app => widget.app;
  PhonePermissions get _permissions => widget.firstRun.permissions;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    _usbTimer = Timer.periodic(_usbLook, (_) => _lookForUsb());
    _lookForUsb();
    _begin();
  }

  @override
  void dispose() {
    _usbTimer?.cancel();
    _scanEnds?.cancel();
    _foundSubscription?.cancel();
    _scanner.stop();
    _name.dispose();
    super.dispose();
  }

  void _show(_Stage stage) {
    if (!mounted) return;
    setState(() {
      _stage = stage;
      _busy = false;
      _problem = null;
    });
  }

  // Finding the radio.

  Future<void> _begin() async {
    _needsLocation = await _permissions.scanNeedsLocation();
    if (await _permissions.hasBluetooth()) {
      await _search();
    } else {
      _show(_Stage.why);
    }
  }

  Future<void> _lookForUsb() async {
    List<String> ports;
    try {
      ports = await widget.firstRun.radios.usbPorts();
    } catch (_) {
      ports = const [];
    }
    if (!mounted || ports.join('\n') == _usb.join('\n')) return;
    setState(() => _usb = ports);
  }

  Future<void> _askBluetooth() async {
    setState(() => _busy = true);
    final answer = await _permissions.askBluetooth();
    if (answer == Permit.granted) {
      await _search();
    } else {
      _forGood = answer == Permit.refusedForGood;
      _show(_Stage.refused);
    }
  }

  Future<void> _search() async {
    await _endSearch();
    _found.clear();
    _scanning = true;
    _show(_Stage.searching);
    _foundSubscription = _scanner.found.listen(_onFound);
    try {
      await _scanner.start();
    } on LinkException catch (error) {
      await _endSearch();
      _showFault(error.fault, error.detail);
      return;
    }
    if (!mounted) return;
    _scanEnds = Timer(_scanner.timeout, () {
      if (mounted) setState(() => _scanning = false);
    });
  }

  Future<void> _endSearch() async {
    _scanEnds?.cancel();
    _scanEnds = null;
    _scanning = false;
    await _foundSubscription?.cancel();
    _foundSubscription = null;
    await _scanner.stop();
  }

  void _onFound(FoundRadio radio) {
    if (!mounted) return;
    setState(() {
      final at = _found.indexWhere((known) => known.id == radio.id);
      if (at < 0) {
        _found.add(radio);
      } else {
        _found[at] = radio;
      }
    });
  }

  // Connecting.

  Future<void> _pick(KeptRadio radio) async {
    await _endSearch();
    final before = await _app.store.loadKeptRadio();
    _target = radio.name;
    _targetUsb = radio.kind == RadioKind.usb;
    _show(_Stage.connecting);
    await widget.link.choose(widget.firstRun.radios.linkFor(radio));
    LinkException? failed;
    var answered = false;
    try {
      answered = await _app.connect();
    } on LinkException catch (error) {
      failed = error;
    }
    if (answered) {
      await _app.store.saveKeptRadio(radio);
      await _afterConnect();
      return;
    }
    // Not this radio: the one chosen before, if there was one, is the app's radio again.
    await widget.link.choose(before == null ? null : widget.firstRun.radios.linkFor(before));
    if (failed == null) {
      _fault = const _Fault(Strings.radioSilent, Strings.doRestartRadio);
      _show(_Stage.fault);
    } else if (_targetUsb) {
      _fault = const _Fault(Strings.usbFailed, Strings.doReplug);
      _show(_Stage.fault);
    } else {
      _showFault(failed.fault, failed.detail);
    }
  }

  /// The fault page for a Bluetooth fault: the link's own words for what happened, then what to do.
  void _showFault(LinkFault fault, String linkWords) {
    final (happened, rest) = _firstSentence(linkWords);
    final (todo, settings) = switch (fault) {
      LinkFault.outOfRange => (Strings.doOutOfRange, null),
      LinkFault.pairingRefused => (Strings.doPinAgain, null),
      LinkFault.staleBond => ('', _Settings.bluetooth),
      LinkFault.bluetoothOff => (Strings.doBluetoothOn, _Settings.bluetooth),
      LinkFault.permissionMissing => (Strings.doUsbInstead, _Settings.app),
      LinkFault.radioGone => (Strings.doHoldClose, null),
      LinkFault.other => (Strings.doRestartRadio, null),
    };
    _fault = _Fault(happened, [rest, todo].where((part) => part.isNotEmpty).join(' '), settings: settings);
    _show(_Stage.fault);
  }

  /// [words] cut after its first sentence.
  static (String, String) _firstSentence(String words) {
    final end = words.indexOf('. ');
    return end < 0 ? (words, '') : (words.substring(0, end + 1), words.substring(end + 2));
  }

  // What a connected radio still needs.

  Future<void> _afterConnect() async {
    if (!await _permissions.hasNotifications() && !await _app.store.notificationsAsked()) {
      _show(_Stage.notifications);
    } else {
      await _toName();
    }
  }

  Future<void> _askNotifications() async {
    setState(() => _busy = true);
    final answer = await _permissions.askNotifications();
    await _app.store.markNotificationsAsked();
    if (answer == Permit.granted) {
      await _toName();
    } else {
      _forGood = answer == Permit.refusedForGood;
      _show(_Stage.notificationsOff);
    }
  }

  Future<void> _skipNotifications() async {
    await _app.store.markNotificationsAsked();
    await _toName();
  }

  Future<void> _toName() async {
    final info = _app.session.selfInfo;
    if (info != null && looksLikeFactoryName(info.name, info.publicKey) && !await _app.store.nameAsked(info.publicKey)) {
      _show(_Stage.name);
    } else {
      await _toPreset();
    }
  }

  Future<void> _nameAsked() async {
    final key = _app.session.selfInfo?.publicKey;
    if (key != null) await _app.store.markNameAsked(key);
  }

  Future<void> _saveName() async {
    setState(() => _busy = true);
    try {
      await _app.setRadioName(_name.text);
    } on RadioException {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = Strings.radioNoAnswer;
        });
      }
      return;
    }
    await _nameAsked();
    await _toPreset();
  }

  Future<void> _keepName() async {
    await _nameAsked();
    await _toPreset();
  }

  Future<void> _toPreset() async {
    final info = _app.session.selfInfo;
    final check = info == null ? null : checkPreset(info, widget.firstRun.countryCode);
    if (check is PresetMismatch) {
      _mismatch = check;
      _show(_Stage.preset);
    } else {
      await _toSteps();
    }
  }

  Future<void> _switchSettings() async {
    setState(() => _busy = true);
    try {
      await _app.session.setRadioParameters(_mismatch!.suggested);
    } on RadioException {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = Strings.radioNoAnswer;
        });
      }
      return;
    }
    await _toSteps();
  }

  Future<void> _toSteps() async {
    if (await _app.store.stepsShown()) {
      _finish();
    } else {
      _show(_Stage.steps);
    }
  }

  Future<void> _stepsRead() async {
    await _app.store.markStepsShown();
    _finish();
  }

  void _finish() {
    unawaited(widget.firstRun.advert.send(_app, countryCode: widget.firstRun.countryCode));
    if (mounted) Navigator.of(context).pop();
  }

  // What each part looks like.

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final _Page page = switch (_stage) {
      _Stage.starting => const _Page(headline: '', parts: []),
      _Stage.why => _Page(
        headline: Strings.findRadio,
        parts: [
          _Words(_needsLocation ? Strings.locationWhy : Strings.bluetoothWhy, style: body),
          ..._usbRows(hint: false),
        ],
        main: _Action(Strings.searchForRadios, _busy ? null : _askBluetooth),
      ),
      _Stage.refused => _Page(
        headline: Strings.bluetoothRefusedTitle,
        parts: [
          _Words(_forGood ? Strings.bluetoothRefusedForGood : Strings.bluetoothRefused, style: body),
          ..._usbRows(hint: false),
        ],
        main: _forGood
            ? _Action(Strings.openSettings, _permissions.openAppSettings)
            : _Action(Strings.askAgain, _busy ? null : _askBluetooth),
        other: _forGood ? _Action(Strings.searchAgain, _busy ? null : _askBluetooth) : null,
      ),
      _Stage.searching => _Page(
        headline: Strings.radiosNearby,
        parts: [
          _Words(Strings.pinWhere, style: body),
          _SearchBar(running: _scanning),
          ..._between([
            ..._usbRows(hint: false),
            for (final radio in _found)
              _RadioRow(
                key: Key('radio-${radio.id}'),
                name: radio.name.isEmpty ? Strings.radioWithoutName : radio.name,
                detail: switch (signalOf(radio.signal)) {
                  Signal.strong => Strings.signalStrong,
                  Signal.good => Strings.signalGood,
                  Signal.weak => Strings.signalWeak,
                },
                onTap: () => _pick(KeptRadio(RadioKind.bluetooth, radio.id, name: radio.name)),
              ),
          ]),
          if (!_scanning && _found.isEmpty) _Words(Strings.noRadioFound, style: body),
        ],
        other: _scanning ? null : _Action(Strings.searchAgain, _search),
      ),
      _Stage.connecting => _Page(
        headline: Strings.connectingTo(_target),
        parts: [
          if (!_targetUsb) _Words(Strings.pinWhere, style: body),
          const _SearchBar(running: true),
        ],
      ),
      _Stage.fault => _Page(
        headline: Strings.notConnectedTitle,
        parts: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 5, right: Space.s),
                  child: ExcludeSemantics(child: DeliveryMark(state: DeliveryState.failed, showWords: false)),
                ),
                Expanded(
                  child: Text(
                    _fault!.happened,
                    key: const Key('fault-happened'),
                    style: StafettType.bodyBold.copyWith(color: colors.warning),
                  ),
                ),
              ],
            ),
          ),
          if (_fault!.todo.isNotEmpty) ...[
            const SizedBox(height: Space.s),
            _Words(_fault!.todo, key: const Key('fault-todo'), style: body),
          ],
          ..._usbRows(hint: true),
        ],
        main: switch (_fault!.settings) {
          _Settings.app => _Action(Strings.openSettings, _permissions.openAppSettings),
          _Settings.bluetooth => _Action(Strings.openBluetoothSettings, _permissions.openBluetoothSettings),
          null => _Action(Strings.searchAgain, _begin),
        },
        other: _fault!.settings == null ? null : _Action(Strings.searchAgain, _begin),
      ),
      _Stage.notifications => _Page(
        headline: Strings.notificationsTitle,
        parts: [_Words(Strings.notificationsWhy, style: body)],
        main: _Action(Strings.allowNotifications, _busy ? null : _askNotifications),
        other: _Action(Strings.notNow, _busy ? null : _skipNotifications),
      ),
      _Stage.notificationsOff => _Page(
        headline: Strings.notificationsOffTitle,
        parts: [_Words(Strings.notificationsOff, style: body)],
        main: _Action(Strings.withoutNotifications, _toName),
        other: _forGood
            ? _Action(Strings.openSettings, _permissions.openAppSettings)
            : _Action(Strings.askAgain, _busy ? null : _askNotifications),
      ),
      _Stage.name => _namePage(colors, body),
      _Stage.preset => _presetPage(colors, body),
      _Stage.steps => _Page(
        headline: Strings.stepsTitle,
        parts: [
          _Step(Strings.stepRadioLead, Strings.stepRadio, const DeliveryMark(state: DeliveryState.sent)),
          _Step(Strings.stepRepeaterLead, Strings.stepRepeater, const DeliveryMark(state: DeliveryState.repeated, repeats: 2)),
          _Step(Strings.stepAnswerLead, Strings.stepAnswer, const DeliveryMark(state: DeliveryState.delivered)),
        ],
        main: _Action(Strings.openChats, _stepsRead),
      ),
    };
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(child: page),
    );
  }

  /// A plugged-in radio, offered as a row. With [hint] and nothing plugged in, one sentence says
  /// that a cable works too.
  List<Widget> _usbRows({required bool hint}) {
    if (_usb.isEmpty) {
      if (!hint) return const [];
      final colors = StafettColors.of(context);
      return [
        const SizedBox(height: Space.l),
        _Words(Strings.usbHint, style: StafettType.meta.copyWith(color: colors.inkMuted)),
      ];
    }
    final rows = [
      for (final port in _usb)
        _RadioRow(
          key: Key('usb-$port'),
          name: Strings.usbRadio,
          detail: Radios.onUsb(port).name,
          onTap: () => _pick(Radios.onUsb(port)),
        ),
    ];
    if (_stage == _Stage.searching) return rows;
    return [const SizedBox(height: Space.m), ..._between(rows)];
  }

  /// [rows] with a hairline between each two, as in the list of chats.
  static List<Widget> _between(List<Widget> rows) => [
    for (final (i, row) in rows.indexed) ...[if (i > 0) const Divider(indent: Space.m), row],
  ];

  _Page _namePage(StafettColors colors, TextStyle body) {
    final factoryName = _app.session.selfInfo?.name.trim() ?? '';
    final problem = nameProblem(_name.text, limit: RadioSession.maxNameBytes);
    final left = RadioSession.maxNameBytes - nameBytes(_name.text);
    final String? room = left < 0
        ? Strings.tooLongBy(-left)
        : left <= _sayRoomFrom
        ? Strings.roomLeft(left)
        : null;
    return _Page(
      headline: Strings.nameTitle,
      parts: [
        _Words(Strings.nameWhy(factoryName), style: body),
        const SizedBox(height: Space.m),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: TextField(
            key: const Key('name'),
            controller: _name,
            style: body,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(hintText: Strings.nameHint),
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
        if (_problem != null) ...[
          const SizedBox(height: Space.s),
          _Words(_problem!, key: const Key('problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
        ],
      ],
      main: _Action(Strings.saveName, _busy || problem != null ? null : _saveName),
      other: _Action(factoryName.isEmpty ? Strings.keepNoName : Strings.keepName(factoryName), _busy ? null : _keepName),
    );
  }

  _Page _presetPage(StafettColors colors, TextStyle body) {
    final mismatch = _mismatch!;
    final country = widget.firstRun.countryCode!;
    String written(RadioParameters p) => Strings.radioSettings(
      frequencyKhz: p.frequencyKhz,
      bandwidthHz: p.bandwidthHz,
      spreadingFactor: p.spreadingFactor,
      codingRate: p.codingRate,
    );
    final label = StafettType.meta.copyWith(color: colors.inkMuted);
    final values = StafettType.meta.copyWith(color: colors.ink);
    return _Page(
      headline: Strings.presetTitle,
      parts: [
        _Words(Strings.presetWhy(country), style: body),
        const SizedBox(height: Space.m),
        _Words(Strings.presetNow, style: label),
        _Words(written(mismatch.current), style: values),
        const SizedBox(height: Space.s),
        _Words(Strings.presetUsual(country), style: label),
        _Words(written(mismatch.suggested), style: values),
        if (_problem != null) ...[
          const SizedBox(height: Space.m),
          _Words(_problem!, key: const Key('problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
        ],
      ],
      main: _Action(Strings.switchSettings, _busy ? null : _switchSettings),
      other: _Action(Strings.keepSettings, _busy ? null : _toSteps),
    );
  }
}

/// A button's words and what it does. Null for [run] shows the button switched off.
class _Action {
  const _Action(this.label, this.run);

  final String label;
  final FutureOr<void> Function()? run;
}

/// One part of the first run: a headline, what there is to read or choose, and at most two
/// buttons at the foot, of which one is the yellow one.
class _Page extends StatelessWidget {
  const _Page({required this.headline, required this.parts, this.main, this.other});

  final String headline;
  final List<Widget> parts;
  final _Action? main;
  final _Action? other;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final main = this.main;
    final other = this.other;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: Space.m),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
                child: Text(headline, style: StafettType.display.copyWith(color: colors.ink)),
              ),
              ...parts,
            ],
          ),
        ),
        if (main != null || other != null)
          Padding(
            padding: const EdgeInsets.all(Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (main != null) FilledButton(onPressed: main.run, child: Text(main.label)),
                if (main != null && other != null) const SizedBox(height: Space.s),
                if (other != null) OutlinedButton(onPressed: other.run, child: Text(other.label)),
              ],
            ),
          ),
      ],
    );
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

/// The one thing that moves: a thin bar while the search or the connection runs. With Android's
/// "remove animations" on, the word instead.
class _SearchBar extends StatelessWidget {
  const _SearchBar({required this.running});

  final bool running;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final Widget bar;
    if (!running) {
      bar = const SizedBox(height: 2);
    } else if (MediaQuery.disableAnimationsOf(context)) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.s),
        child: Text(Strings.searching, style: StafettType.meta.copyWith(color: colors.inkMuted)),
      );
    } else {
      bar = Semantics(label: Strings.searching, child: const LinearProgressIndicator(minHeight: 2));
    }
    return Padding(padding: const EdgeInsets.only(top: Space.m), child: bar);
  }
}

/// A radio to choose: its name, and one line about it. A list row, edge to edge.
class _RadioRow extends StatelessWidget {
  const _RadioRow({super.key, required this.name, required this.detail, required this.onTap});

  final String name;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Shape.row),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: StafettType.bodyBold.copyWith(color: colors.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: Space.xs),
              Text(detail, style: StafettType.meta.copyWith(color: colors.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the three steps: what happens, and the mark a message of yours shows when it has.
class _Step extends StatelessWidget {
  const _Step(this.lead, this.words, this.mark);

  final String lead;
  final String words;
  final Widget mark;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.l, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$lead ', style: StafettType.bodyBold),
                TextSpan(text: words),
              ],
            ),
            style: StafettType.body.copyWith(color: colors.ink),
          ),
          const SizedBox(height: Space.s),
          mark,
        ],
      ),
    );
  }
}
