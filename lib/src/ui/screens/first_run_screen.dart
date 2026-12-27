import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../firstrun/factory_name.dart';
import '../../firstrun/kept_radio.dart';
import '../../firstrun/own_radios.dart';
import '../../firstrun/phone_permissions.dart';
import '../../firstrun/radios.dart';
import '../../firstrun/setup_advert.dart';
import '../../link/ble_link.dart';
import '../../link/ble_radio.dart';
import '../../link/link.dart';
import '../../radio/preset.dart';
import '../../radio/preset_table.dart';
import '../../radio/radio_exception.dart';
import '../../radio/radio_session.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';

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

enum _Stage { starting, why, refused, locationOff, searching, connecting, fault, notifications, notificationsOff, name, area }

/// What went wrong, as the fault page shows it: what happened as the page's title, what to do
/// under it.
class _Fault {
  const _Fault(this.happened, this.todo, {this.settings, this.details});

  final String happened;
  final String todo;

  /// Which settings page helps, if one does.
  final _Settings? settings;

  /// The link's own words for a fault that has no plain ones: the only place a code is shown.
  final String? details;
}

enum _Settings { app, bluetooth }

/// The first run, from "which radio" to the conversations list: the Bluetooth permission, the list
/// of radios found, the connection, and then what a new radio still needs. Every part is one
/// question or one thing to do, and is shown only when there is something to ask or say:
/// - the sentence before Android's Bluetooth question (on Android 11 and older, its location
///   question), while the permission is not given;
/// - on Android 11 and older, what to do while the phone's location switch is off;
/// - the sentence before Android's notification question, once;
/// - the name, once per radio, while the radio has the name the firmware gave it;
/// - the radio's settings, when they are not the usual ones in the phone's country.
/// Nothing is explained before the first chat: what the ticks mean is behind the three dots.
/// At its end the setup advert is sent, if it is switched on and this radio's has not gone out.
/// The screen closes itself when it is done.
class FirstRunScreen extends StatefulWidget {
  const FirstRunScreen({super.key, required this.app, required this.own, required this.firstRun, this.instead, this.onSettled});

  final AppState app;
  final OwnRadios own;
  final FirstRun firstRun;

  /// The radio the found one takes the place of. Null for one more, and for the first.
  final OwnRadio? instead;

  /// The choice of radio is made, also when the screen was left meanwhile.
  final VoidCallback? onSettled;

  /// How long a search may find nothing before one line says what to do with the radio.
  static const Duration sayHoldCloseAfter = Duration(seconds: 4);

  @override
  State<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends State<FirstRunScreen> with WidgetsBindingObserver {
  static const Duration _usbLook = Duration(seconds: 2);

  /// From how many bytes left the name field says how much room there is.
  static const int _sayRoomFrom = 8;

  _Stage _stage = _Stage.starting;
  late final BleScanner _scanner = widget.firstRun.radios.scanner();
  StreamSubscription<FoundRadio>? _foundSubscription;
  Timer? _scanEnds;
  Timer? _sayHoldClose;
  Timer? _usbTimer;
  final List<FoundRadio> _found = [];
  List<String> _usb = const [];
  bool _scanning = false;
  bool _waitedLong = false;
  bool _busy = false;
  bool _forGood = false;

  /// Android 11 and older: the question before the search is about location.
  bool _needsLocation = false;
  String _target = '';
  bool _targetUsb = false;

  /// The phone pairs with the radio for the first time and asks for the PIN, maybe only in a notification.
  bool _pairing = false;
  StreamSubscription<bool>? _pairingSubscription;
  _Fault? _fault;
  String? _problem;
  PresetMismatch? _mismatch;
  bool _detailsOpen = false;
  final TextEditingController _name = TextEditingController();

  /// The radio being set up, from its connection on: the steps after it are about this one, also when
  /// another of the owner's is in use.
  OwnRadio? _place;

  /// The radio [_place] was begun with, when it is one more or in the place of one of several: leaving gives it up.
  /// Null for the only radio, which goes on, as the app has nothing else to do.
  KeptRadio? _optional;

  AppState get _app => widget.app;
  RadioSession get _session => (_place?.parts ?? _app.radioInUse).session;
  PhonePermissions get _permissions => widget.firstRun.permissions;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _name.addListener(() => setState(() {}));
    _usbTimer = Timer.periodic(_usbLook, (_) => _lookForUsb());
    _lookForUsb();
    _begin();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _usbTimer?.cancel();
    _scanEnds?.cancel();
    _sayHoldClose?.cancel();
    _foundSubscription?.cancel();
    _pairingSubscription?.cancel();
    _scanner.stop();
    _name.dispose();
    _giveUp().ignore();
    super.dispose();
  }

  /// Back from the phone's settings: when what was missing is there now, the search starts by
  /// itself.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _backFromSettings();
  }

  Future<void> _backFromSettings() async {
    final stage = _stage;
    if (stage == _Stage.locationOff) {
      if (await _permissions.locationIsOn() && mounted && _stage == stage) await _search();
    } else if (stage == _Stage.refused && _forGood) {
      if (await _permissions.hasBluetooth() && mounted && _stage == stage) await _search();
    }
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
    ports = [for (final port in ports) if (!widget.own.holds(Radios.onUsb(port), but: widget.instead)) port];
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
    // Android 11 and older find nothing while the phone's location switch is off, and say nothing.
    if (_needsLocation && !await _permissions.locationIsOn()) {
      _show(_Stage.locationOff);
      return;
    }
    if (!mounted) return;
    _found.clear();
    _scanning = true;
    _waitedLong = false;
    _show(_Stage.searching);
    _foundSubscription = _scanner.found.listen(_onFound);
    try {
      await _scanner.start();
    } on LinkException catch (error) {
      await _endSearch();
      _showFault(error.fault, error.detail, error.about);
      return;
    }
    if (!mounted) {
      // The screen was left while the phone started the search: [dispose] had nothing to stop yet.
      await _scanner.stop();
      return;
    }
    _sayHoldClose = Timer(FirstRunScreen.sayHoldCloseAfter, () {
      if (mounted) setState(() => _waitedLong = true);
    });
    _scanEnds = Timer(_scanner.timeout, () {
      if (mounted) setState(() => _scanning = false);
    });
  }

  Future<void> _endSearch() async {
    _scanEnds?.cancel();
    _scanEnds = null;
    _sayHoldClose?.cancel();
    _sayHoldClose = null;
    _scanning = false;
    await _foundSubscription?.cancel();
    _foundSubscription = null;
    await _scanner.stop();
  }

  void _onFound(FoundRadio radio) {
    if (!mounted || widget.own.holds(KeptRadio(RadioKind.bluetooth, radio.id), but: widget.instead)) return;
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
    // A second tap while the search ends.
    if (_picking) return;
    _picking = true;
    try {
      await _connectTo(radio);
    } finally {
      _picking = false;
    }
  }

  bool _picking = false;

  /// The screen was left. It is still there while it slides away, or something slides over it.
  bool get _left => !mounted || !(ModalRoute.of(context)?.isActive ?? true);

  /// The screen is left: a radio that has not answered is then not wanted. [OwnRadios] knows whether the try is over
  /// already.
  Future<void> _giveUp() async {
    final place = _place, radio = _optional;
    if (place != null && radio != null) await widget.own.giveBack(place, radio);
  }

  Future<void> _connectTo(KeptRadio radio) async {
    await _endSearch();
    _target = radio.name;
    _targetUsb = radio.kind == RadioKind.usb;
    _show(_Stage.connecting);
    final place = _place = await widget.own.begin(radio, instead: widget.instead);
    _optional = widget.own.all.length > 1 ? radio : null;
    // Left before there was a try to give up: the app is not told to connect either.
    if (_left && _optional != null) return _giveUp();
    final chosen = place.link.chosen;
    if (chosen is BleLink) {
      _pairingSubscription = chosen.pairingChanges.listen((now) {
        if (mounted) setState(() => _pairing = now);
      });
    }
    LinkException? failed;
    var answered = false;
    try {
      answered = await _app.connect(radio: place.parts);
    } on LinkException catch (error) {
      failed = error;
    }
    await _pairingSubscription?.cancel();
    _pairingSubscription = null;
    _pairing = false;
    if (_left) await _giveUp();
    if (answered) {
      final kept = await widget.own.keep(place, radio);
      widget.onSettled?.call();
      if (kept) await _afterConnect();
      return;
    }
    // Not this radio: the one chosen before, if there was one, is the app's radio again.
    _place = null;
    await widget.own.giveBack(place, radio);
    widget.onSettled?.call();
    if (failed == null) {
      _fault = _Fault(strings.faultSilentTitle, _targetUsb ? strings.faultRestart : strings.faultSilent);
      _show(_Stage.fault);
    } else if (_targetUsb) {
      _fault = _Fault(strings.faultUsbTitle, strings.faultUsb);
      _show(_Stage.fault);
    } else {
      _showFault(failed.fault, failed.detail, failed.about);
    }
  }

  /// The fault page for a Bluetooth fault, in the words of somebody who knows no Bluetooth word.
  /// A fault that has no plain ones gets a line of details: made from [about], and where the link
  /// gave none, [linkWords], its own line as it is.
  void _showFault(LinkFault fault, String linkWords, FaultDetail? about) {
    _fault = switch (fault) {
      LinkFault.outOfRange => _Fault(strings.faultAwayTitle, strings.faultAway),
      LinkFault.pairingRefused => _Fault(strings.faultPinTitle, strings.faultPin),
      LinkFault.staleBond => _Fault(
        strings.faultForgottenTitle,
        strings.faultForgotten,
        settings: _Settings.bluetooth,
      ),
      LinkFault.bluetoothOff => _Fault(
        strings.faultBluetoothOffTitle,
        strings.faultBluetoothOff,
        settings: _Settings.bluetooth,
      ),
      LinkFault.permissionMissing => _Fault(
        strings.bluetoothRefusedTitle,
        strings.refusedForGood(location: _needsLocation),
        settings: _Settings.app,
      ),
      LinkFault.radioGone => _Fault(strings.faultDroppedTitle, strings.faultDropped),
      LinkFault.other => _Fault(strings.faultOtherTitle, strings.faultRestart, details: faultDetailWords(about) ?? linkWords),
    };
    _show(_Stage.fault);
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
    await _note(_app.store.markNotificationsAsked);
    if (answer == Permit.granted) {
      await _toName();
    } else {
      _forGood = answer == Permit.refusedForGood;
      _show(_Stage.notificationsOff);
    }
  }

  Future<void> _skipNotifications() async {
    await _note(_app.store.markNotificationsAsked);
    await _toName();
  }

  Future<void> _toName() async {
    final info = _session.selfInfo;
    if (info != null && looksLikeFactoryName(info.name, info.publicKey) && !await _app.store.nameAsked(info.publicKey)) {
      _show(_Stage.name);
    } else {
      await _toArea();
    }
  }

  Future<void> _nameAsked() async {
    final key = _session.selfInfo?.publicKey;
    if (key != null) await _note(() => _app.store.markNameAsked(key));
  }

  /// On a full phone the question is asked once more the next time, and the setup goes on.
  Future<void> _note(Future<void> Function() asked) async {
    try {
      await asked();
    } catch (_) {}
  }

  Future<void> _saveName() async {
    setState(() => _busy = true);
    try {
      await _app.setRadioName(_name.text, on: _place?.parts);
    } on RadioException {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = strings.radioNoAnswer;
        });
      }
      return;
    }
    await _nameAsked();
    await _toArea();
  }

  Future<void> _keepName() async {
    await _nameAsked();
    await _toArea();
  }

  Future<void> _toArea() async {
    final info = _session.selfInfo;
    final check = info == null ? null : checkPreset(info, widget.firstRun.countryCode, repeatersHeard: _app.status.repeatersHeard, table: presetTable);
    if (check is PresetMismatch) {
      _mismatch = check;
      _detailsOpen = false;
      _show(_Stage.area);
    } else {
      _finish();
    }
  }

  Future<void> _switchSettings() async {
    setState(() => _busy = true);
    try {
      await _session.setRadioParameters(_mismatch!.suggested);
    } on RadioException {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = strings.radioNoAnswer;
        });
      }
      return;
    }
    _finish();
  }

  /// Setup is over: the advert goes out, and the list of chats shows, which says what to do first.
  void _finish() {
    unawaited(widget.firstRun.advert.send(_app, countryCode: widget.firstRun.countryCode, radio: _place?.parts));
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    // Something can lie over it by now, and somebody can have gone back: only this screen is closed.
    route.isCurrent ? Navigator.of(context).pop() : Navigator.of(context).removeRoute(route);
  }

  // What each part looks like.

  /// How far setup has come, for the quiet bar at the top. A share and not a count: which parts
  /// come is not known before the radio has answered. A fault stands where the search does.
  double? get _done => switch (_stage) {
    _Stage.starting => null,
    _Stage.why || _Stage.refused || _Stage.locationOff => 0.15,
    _Stage.searching || _Stage.fault => 0.3,
    _Stage.connecting => 0.45,
    _Stage.notifications || _Stage.notificationsOff => 0.6,
    _Stage.name => 0.75,
    _Stage.area => 0.9,
  };

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final _Page page = switch (_stage) {
      _Stage.starting => const _Page(headline: '', parts: []),
      _Stage.why => _Page(
        headline: strings.findRadio,
        parts: [
          _Words(_needsLocation ? strings.locationWhy : strings.bluetoothWhy, style: body),
          ..._usbRows(hint: false),
        ],
        main: _Action(strings.next, _busy ? null : _askBluetooth),
      ),
      _Stage.refused => _Page(
        headline: strings.bluetoothRefusedTitle,
        parts: [
          _Words(
            _forGood ? strings.refusedForGood(location: _needsLocation) : strings.bluetoothRefused,
            key: const Key('refused'),
            style: body,
          ),
          ..._usbRows(hint: true),
        ],
        main: _forGood
            ? _Action(strings.openSettings, _permissions.openAppSettings)
            : _Action(strings.askAgain, _busy ? null : _askBluetooth),
        other: _forGood ? _Action(strings.tryAgain, _busy ? null : _askBluetooth) : null,
      ),
      _Stage.locationOff => _Page(
        headline: strings.locationOffTitle,
        parts: [
          _Words(strings.locationOff, style: body),
          ..._usbRows(hint: true),
        ],
        main: _Action(strings.openLocationSettings, _permissions.openLocationSettings),
        other: _Action(strings.tryAgain, _begin),
      ),
      _Stage.searching => _searchPage(body),
      _Stage.connecting => _Page(
        headline: strings.connectingTo(_target),
        parts: [
          // Right under the title, at the top of the screen: the phone's own PIN question opens over
          // the middle, and this has to be read while it is up.
          if (!_targetUsb) _Words(strings.pinWhere, key: const Key('pin-where'), strong: pinWithoutScreen, style: body),
          if (_pairing) ...[
            const SizedBox(height: Space.m),
            _Words(strings.pinNotification, key: const Key('pin-notification'), style: body),
          ],
        ],
        busy: strings.busyConnecting,
      ),
      _Stage.fault => _Page(
        headline: _fault!.happened,
        headlineKey: const Key('fault-happened'),
        parts: [
          _Words(_fault!.todo, key: const Key('fault-todo'), strong: pinWithoutScreen, style: body),
          ..._usbRows(hint: true),
          // Last and small: for whoever is asked to help, not for the person.
          if (_fault!.details != null) ...[
            const SizedBox(height: Space.m),
            _Words(
              '${strings.details}: ${_fault!.details}',
              key: const Key('fault-details'),
              style: StafettType.meta.copyWith(color: colors.inkMuted),
            ),
          ],
        ],
        main: switch (_fault!.settings) {
          _Settings.app => _Action(strings.openSettings, _permissions.openAppSettings),
          _Settings.bluetooth => _Action(strings.openBluetoothSettings, _permissions.openBluetoothSettings),
          null => _Action(strings.tryAgain, _begin),
        },
        other: _fault!.settings == null ? null : _Action(strings.tryAgain, _begin),
      ),
      _Stage.notifications => _Page(
        headline: strings.notificationsTitle,
        parts: [_Words(strings.notificationsWhy, style: body)],
        main: _Action(strings.next, _busy ? null : _askNotifications),
        other: _Action(strings.notNow, _busy ? null : _skipNotifications),
      ),
      _Stage.notificationsOff => _Page(
        headline: strings.notificationsOffTitle,
        parts: [_Words(strings.notificationsOff, style: body)],
        main: _Action(strings.next, _toName),
        other: _forGood
            ? _Action(strings.openSettings, _permissions.openAppSettings)
            : _Action(strings.askAgain, _busy ? null : _askNotifications),
      ),
      _Stage.name => _namePage(colors, body),
      _Stage.area => _areaPage(colors, body),
    };
    final done = _done;
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _giveUp().ignore();
      },
      child: Scaffold(
        appBar: AppBar(titleSpacing: 0, title: done == null ? null : _Progress(done)),
        body: SafeArea(child: page),
      ),
    );
  }

  /// The radios found. While none is, the page says that it looks, and after a few seconds what to
  /// do with the radio. When the search has ended with none, that is the page, with one button.
  _Page _searchPage(TextStyle body) {
    final none = _found.isEmpty && _usb.isEmpty;
    if (none && !_scanning) {
      return _Page(
        headline: strings.noRadioTitle,
        parts: [
          _Words(strings.noRadioFound, key: const Key('no-radio'), style: body),
          ..._usbRows(hint: true),
        ],
        main: _Action(strings.searchAgain, _search),
      );
    }
    return _Page(
      headline: none ? strings.lookingForRadio : strings.whichRadio,
      parts: [
        if (none && _waitedLong) _Words(strings.holdClose, key: const Key('hold-close'), style: body),
        // Which one to pick, for somebody who knows none of these names. The PIN is not said here:
        // nothing asks for it before a radio is tapped. It is on the connecting page.
        if (_found.isNotEmpty) _Words(strings.pickClosest, key: const Key('pick-closest'), style: body),
        if (!none) const SizedBox(height: Space.s),
        ..._between([
          ..._usbRows(hint: false),
          for (final radio in _found)
            _RadioRow(
              key: Key('radio-${radio.id}'),
              name: radio.name.isEmpty ? strings.radioWithoutName : radio.name,
              detail: switch (signalOf(radio.signal)) {
                Signal.strong => strings.signalStrong,
                Signal.good => strings.signalGood,
                Signal.weak => strings.signalWeak,
              },
              onTap: () => _pick(KeptRadio(RadioKind.bluetooth, radio.id, name: radio.name)),
            ),
        ]),
      ],
      // Under the rows: the search goes on, and more may come.
      busy: _scanning ? strings.searching : null,
      other: _scanning ? null : _Action(strings.searchAgain, _search),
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
        _Words(strings.usbHint, style: StafettType.meta.copyWith(color: colors.inkMuted)),
      ];
    }
    final rows = [
      for (final port in _usb)
        _RadioRow(
          key: Key('usb-$port'),
          name: strings.usbRadio,
          detail: strings.usbDetail(Radios.onUsb(port).name),
          onTap: () => _pick(Radios.onUsb(port)),
        ),
    ];
    if (_stage == _Stage.searching) return rows;
    return [const SizedBox(height: Space.m), ..._between(rows)];
  }

  /// [rows] with a hairline between each two, from margin to margin.
  static List<Widget> _between(List<Widget> rows) => [
    for (final (i, row) in rows.indexed) ...[if (i > 0) const Divider(indent: Space.m, endIndent: Space.m), row],
  ];

  _Page _namePage(StafettColors colors, TextStyle body) {
    final problem = nameProblem(_name.text, limit: RadioSession.maxNameBytes);
    final left = RadioSession.maxNameBytes - nameBytes(_name.text);
    final String? room = left < 0
        ? strings.tooLongBy(-left)
        : left <= _sayRoomFrom
        ? strings.roomLeft(left)
        : null;
    return _Page(
      headline: strings.nameTitle,
      parts: [
        // The radio's own name is a row of letters and digits here. It is not shown: nobody
        // knows what it is, and it made "Skip for now" read as a trap.
        _Words(strings.nameWhy, key: const Key('name-why'), style: body),
        const SizedBox(height: Space.m),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: TextField(
            key: const Key('name'),
            controller: _name,
            style: body,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(hintText: strings.yourName),
          ),
        ),
        if (room != null) ...[
          const SizedBox(height: Space.s),
          _Words(
            room,
            key: const Key('name-room'),
            inset: Space.m + Space.m,
            style: left < 0 ? StafettType.metaBold.copyWith(color: colors.warning) : StafettType.meta.copyWith(color: colors.inkMuted),
          ),
        ],
        if (_problem != null) ...[
          const SizedBox(height: Space.s),
          _Words(_problem!, key: const Key('problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
        ],
      ],
      main: _Action(strings.next, _busy || problem != null ? null : _saveName),
      other: _Action(strings.skipForNow, _busy ? null : _keepName),
    );
  }

  /// A radio set for another part of the world: what that means for the person, one button that
  /// fixes it and a quiet one that does not. The numbers are behind "Details".
  _Page _areaPage(StafettColors colors, TextStyle body) {
    final mismatch = _mismatch!;
    final country = widget.firstRun.countryCode!;
    String written(RadioParameters p) => strings.radioSettings(
      frequencyKhz: p.frequencyKhz,
      bandwidthHz: p.bandwidthHz,
      spreadingFactor: p.spreadingFactor,
      codingRate: p.codingRate,
    );
    final label = StafettType.meta.copyWith(color: colors.inkMuted);
    return _Page(
      headline: strings.areaTitle,
      parts: [
        _Words(strings.areaWhy(country), style: body),
        const SizedBox(height: Space.m),
        _Words(strings.areaSafe, key: const Key('area-safe'), style: body),
        Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            button: true,
            expanded: _detailsOpen,
            child: InkWell(
              key: const Key('details'),
              onTap: () => setState(() => _detailsOpen = !_detailsOpen),
              child: Container(
                constraints: const BoxConstraints(minHeight: Shape.touch, minWidth: Shape.touch),
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                alignment: Alignment.centerLeft,
                child: Text(
                  strings.details,
                  style: label.copyWith(decoration: TextDecoration.underline, decorationColor: colors.inkMuted),
                ),
              ),
            ),
          ),
        ),
        if (_detailsOpen) ...[
          _Words('${strings.areaNow}: ${written(mismatch.current)}', key: const Key('area-now'), style: label),
          const SizedBox(height: Space.xs),
          _Words('${strings.areaThen(country)}: ${written(mismatch.suggested)}', key: const Key('area-then'), style: label),
        ],
        if (_problem != null) ...[
          const SizedBox(height: Space.m),
          _Words(_problem!, key: const Key('problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
        ],
      ],
      main: _Action(strings.areaSwitch(country), _busy ? null : _switchSettings),
      other: _Action(strings.areaKeep, _busy ? null : _finish),
    );
  }
}

/// A button's words and what it does. Null for [run] shows the button switched off.
class _Action {
  const _Action(this.label, this.run);

  final String label;
  final FutureOr<void> Function()? run;
}

/// How far setup has come: a thin bar in the top bar, filled from the left. It has no numbers and
/// no steps, because which parts come is not known at the start. It never moves by itself.
class _Progress extends StatelessWidget {
  const _Progress(this.done);

  /// Between 0 and 1.
  final double done;

  static const double height = 4;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      label: strings.setupProgress((done * 100).round()),
      child: Padding(
        // As far from the right edge as the back arrow takes at the left: the bar is in the middle.
        padding: const EdgeInsets.only(right: Shape.touch),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(height / 2),
          child: SizedBox(
            key: const Key('progress'),
            width: double.infinity,
            height: height,
            child: ColoredBox(
              color: colors.divider,
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: done,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: colors.ink, borderRadius: BorderRadius.circular(height / 2)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One part of the first run: a headline that is a plain sentence, what there is to read or
/// choose, and at the foot the one main button, with at most one quiet action under it.
class _Page extends StatelessWidget {
  const _Page({required this.headline, required this.parts, this.headlineKey, this.busy, this.main, this.other});

  final String headline;
  final Key? headlineKey;
  final List<Widget> parts;

  /// What is going on, in a word, while something runs: shown with a turning ring in the middle of
  /// the room between what is read above and the buttons below.
  final String? busy;
  final _Action? main;
  final _Action? other;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final main = this.main;
    final other = this.other;
    final busy = this.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverList.list(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, Space.m),
                    child: Semantics(
                      header: true,
                      child: Text(
                        headline,
                        key: headlineKey,
                        style: StafettType.display.copyWith(color: colors.ink),
                        // Larger than this "Connecting" is wider than a narrow phone, and is broken in the word.
                        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6),
                      ),
                    ),
                  ),
                  ...parts,
                  const SizedBox(height: Space.m),
                ],
              ),
              // All the room that is left, with the ring in its middle. On a full screen it follows
              // what is above it, and is scrolled to.
              if (busy != null) SliverFillRemaining(hasScrollBody: false, child: Center(child: _Busy(words: busy))),
            ],
          ),
        ),
        if (main != null || other != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (main != null) FilledButton(onPressed: main.run, child: Text(main.label)),
                if (main != null && other != null) const SizedBox(height: Space.xs),
                if (other != null && main != null) TextButton(onPressed: other.run, child: Text(other.label)),
                if (other != null && main == null) OutlinedButton(onPressed: other.run, child: Text(other.label)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Text at the screen's margin, short of the right edge so that a line is not too long to read.
/// [strong], where the words have it, stands in bold: the number that must not be misread.
class _Words extends StatelessWidget {
  const _Words(this.words, {super.key, required this.style, this.strong, this.inset = Space.m});

  final String words;
  final TextStyle style;
  final String? strong;

  /// The left margin: a line under a round field starts where the field's text does.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final strong = this.strong;
    final at = strong == null ? -1 : words.indexOf(strong);
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 0, Space.l, 0),
      child: at < 0
          ? Text(words, style: style)
          : Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: words.substring(0, at)),
                  TextSpan(text: strong, style: const TextStyle(fontWeight: StafettType.bold)),
                  TextSpan(text: words.substring(at + strong!.length)),
                ],
              ),
              style: style,
            ),
    );
  }
}

/// The one thing that moves: a turning ring while the search or the connection runs, always with
/// the word for it under it, because a ring alone reads as something that broke. It is not a
/// bar, so that it is not taken for the bar at the top. With Android's "remove animations" on, the
/// word alone.
class _Busy extends StatelessWidget {
  const _Busy({required this.words});

  /// What is going on, in a word.
  final String words;

  static const double ring = 48;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!still) ...[
            SizedBox(
              width: ring,
              height: ring,
              // The word under it is what a screen reader reads.
              child: ExcludeSemantics(child: CircularProgressIndicator(strokeWidth: 4, color: colors.ink)),
            ),
            const SizedBox(height: Space.m),
          ],
          Text(words, textAlign: TextAlign.center, style: StafettType.body.copyWith(color: colors.ink)),
        ],
      ),
    );
  }
}

/// A radio to choose: its name, one line about it, and an arrow that says the row leads on. A list
/// row, edge to edge.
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
          child: Row(
            children: [
              Expanded(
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
              // The one sign that the row is to be tapped: it leads on.
              ExcludeSemantics(child: Icon(Icons.chevron_right, color: colors.inkMuted)),
            ],
          ),
        ),
      ),
    );
  }
}
