import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_state.dart';
import '../../app/app_update.dart';
import '../../app/lou_settings.dart';
import '../../app/version.dart';
import '../../background/link_service.dart';
import '../../firstrun/factory_name.dart';
import '../../firstrun/kept_radio.dart';
import '../../firstrun/phone_permissions.dart';
import '../../link/chosen_link.dart';
import '../../link/link.dart';
import '../../radio/contact_tidy.dart';
import '../../report/outside.dart';
import '../../radio/preset.dart';
import '../../radio/preset_table.dart';
import '../../radio/radio_exception.dart';
import '../../radio/radio_session.dart';
import '../../scope/region_announcement.dart';
import '../../store/chat_store.dart';
import '../status_line.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';
import '../widgets/fold.dart';
import '../widgets/rebuild_on.dart';
import '../widgets/sender_picture.dart';
import '../widgets/swipe_back.dart';
import '../widgets/update_offer.dart';
import 'about_screen.dart';
import 'companion_check.dart';

part 'my_radio_lou.dart';

/// The region's name in what the owner typed, as the scope controller takes it: without the spaces
/// around it, a `#` in front and capital letters. Null when what is left is not a region's name.
String? regionNameTyped(String typed) {
  var name = typed.trim().toLowerCase();
  if (name.startsWith('#')) name = name.substring(1);
  return RegionAnnouncement.isRegionName(name) ? name : null;
}

/// The link's state as a sentence, without the radios nearby: those have a line of their own here.
StatusWords linkWords(AppStatus status) =>
    status.link == LinkState.connected && status.isStarted ? StatusWords(strings.connected) : statusWords(status);

/// A public key as it is shown: lower-case hex in groups of 8.
String keyInGroups(List<int> key) {
  final hex = keyHex(key);
  return [for (var i = 0; i < hex.length; i += 8) hex.substring(i, i + 8 > hex.length ? hex.length : i + 8)].join(' ');
}

/// A public key as it is copied: lower-case hex, unbroken.
String keyHex(List<int> key) => key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// "Settings": the app's settings screen in effect, laid out as chat apps lay theirs out. At the
/// top a round picture and the name, as a profile; under it short plain rows in the order a person
/// needs them; the rare things last.
///
/// The order: the name (a tap changes it); whether the radio is connected, in the status line's
/// words; how many relays nearby pass messages on; a radio set for another area, only when it is;
/// the switch for staying connected in the background; notifications, only when they are off;
/// "Use another radio".
///
/// "Advanced" comes next, one level, closed until it is opened, and says that nothing in it is needed
/// to chat: the region in use with the owner's four choices, the radio's public key, how full the
/// radio's own list is, the switch for what the Groups list adds by itself, the switch for the
/// Repeaters tab, and at its end
/// "About this radio": the model, the firmware, how it is connected and the radio settings, for
/// whoever helps and asks. It is there while the radio is
/// connected; a radio that is away has nothing to show in it.
///
/// Last of all, under "Advanced" whether it is open or closed, the version line ("Running Stafett
/// v…"), where chat apps keep theirs, and under it a newer beta with "Update" when there is one.
///
/// Nothing else belongs here: no position, no telemetry, no administration of other radios, and no
/// key but the public one.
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
    this.onDisconnect,
    this.onConnect,
    this.outside,
    this.updates,
    this.toUpdate = false,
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

  /// "Disconnect": lets go of the radio and stops every try to reconnect, until [onConnect]. Null
  /// where there is none: no button is shown.
  final Future<void> Function()? onDisconnect;

  /// "Connect", for a radio the person disconnected.
  final Future<void> Function()? onConnect;

  /// The phone's browser, for the links on "About Stafett". Null where there is none.
  final Outside? outside;

  /// A newer beta, looked for every time this screen opens and offered under the version line. Null
  /// where there is none.
  final Updates? updates;

  /// Opened from the toast of a newer beta: the list goes down to the update, the last part.
  final bool toUpdate;

  @override
  State<MyRadioScreen> createState() => _MyRadioScreenState();
}

class _MyRadioScreenState extends State<MyRadioScreen> {
  /// From how many bytes left the name field says how much room there is.
  static const int _sayRoomFrom = 8;

  final TextEditingController _name = TextEditingController();
  final TextEditingController _region = TextEditingController();
  final FocusNode _regionField = FocusNode();
  KeptRadio? _kept;

  /// The name the radio gave for itself when it last answered. Shown while the radio is away.
  String? _ownName;
  StreamSubscription<bool>? _front;

  /// Whether Android lets the app show notifications. Null until it has answered.
  bool? _mayNotify;
  bool _naming = false;
  bool _busy = false;
  bool _forgetting = false;
  bool _advanced = false;

  /// The "Advanced" row: opened, the list jumps so that it is at the top of the screen, with what it
  /// opened below it (operator 2026-12-19). A jump, not a slide: nothing on this screen moves.
  final GlobalKey _foldKey = GlobalKey();
  final ScrollController _scroll = ScrollController();
  bool _copied = false;
  String? _nameProblem;
  String? _settingsProblem;

  /// "Ask the relays now": what the last tap gave, and the 60 seconds the button rests after it.
  String? _askNote;
  bool _askResting = false;
  Timer? _askRest;

  /// "Keep map tiles for offline use", and the bytes the kept tiles take; null until read.
  bool? _mapKeep;
  int _mapBytes = 0;

  AppState get _app => widget.app;

  @override
  void initState() {
    super.initState();
    widget.updates?.look(always: true);
    _name.addListener(_changed);
    _region.addListener(_changed);
    final owner = OwnerScope.of(_app.status.scope);
    if (owner.name != null) _region.text = owner.name!;
    _app.store.loadKeptRadio().then((kept) {
      if (mounted) setState(() => _kept = kept);
    });
    _app.store.loadOwnName().then((name) {
      if (mounted) setState(() => _ownName = name);
    });
    _front = _app.attention.lifecycle.changes.listen((inFront) {
      if (inFront) _askNotifications();
    });
    _askNotifications();
    _readMapTiles();
    if (widget.toUpdate) WidgetsBinding.instance.addPostFrameCallback((_) => _toUpdate(8));
  }

  /// To the end of the list, where the update is: again over a few frames, while the parts built on
  /// the way down make the list longer.
  void _toUpdate(int left) {
    if (!mounted || !_scroll.hasClients) return;
    final end = _scroll.position.maxScrollExtent;
    if (_scroll.offset != end) _scroll.jumpTo(end);
    if (left > 0) WidgetsBinding.instance.addPostFrameCallback((_) => _toUpdate(left - 1));
  }

  Future<void> _readMapTiles() async {
    final tiles = _app.mapTiles;
    if (tiles == null) return;
    final keep = await tiles.keeping();
    final bytes = await tiles.size();
    if (mounted) {
      setState(() {
        _mapKeep = keep;
        _mapBytes = bytes;
      });
    }
  }

  Future<void> _switchMapKeep() async {
    await _app.mapTiles!.keep(!_mapKeep!);
    await _readMapTiles();
  }

  Future<void> _clearMapTiles() async {
    await _app.mapTiles!.clear();
    await _readMapTiles();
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
    _askRest?.cancel();
    _scroll.dispose();
    _name.dispose();
    _region.dispose();
    _regionField.dispose();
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
      problem = strings.radioNoAnswer;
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
      problem = strings.radioNoAnswer;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _settingsProblem = problem;
    });
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    await widget.onDisconnect!();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    await widget.onConnect!();
    if (mounted) setState(() => _busy = false);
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

  /// Has the radio ask the radios nearby for their region. The button rests for 60 seconds after a
  /// tap, as the radio asks at most once a minute.
  Future<void> _askRadios() async {
    setState(() {
      _askResting = true;
      _askNote = null;
    });
    _askRest?.cancel();
    _askRest = Timer(const Duration(seconds: 60), () {
      if (mounted) setState(() => _askResting = false);
    });
    String note;
    try {
      await _app.scope.askRadios();
      note = strings.askedRadios;
    } on RadioRefused {
      note = strings.askRefused;
    } on RadioException {
      note = strings.askNoRadio;
    } on StateError {
      note = strings.askNoRadio;
    }
    if (mounted) setState(() => _askNote = note);
  }

  Future<void> _copyKey(List<int> key) async {
    await Clipboard.setData(ClipboardData(text: keyHex(key)));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(strings.myRadio)),
      body: SafeArea(
        child: RebuildOn(
          streams: [_app.statuses, widget.link.states, _app.contacts.changed, _app.louChanged],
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
    // The radio's own name; while it is away, the one it last gave; failing that, what the list of
    // radios called it.
    final known = (info?.name ?? _ownName ?? kept?.name ?? '').trim();
    final link = linkWords(status);
    final todo = linkTodo(status);

    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: Space.l),
      children: [
        _Profile(
          name: known,
          // The name is the radio's to keep: it can be changed only while the radio is here.
          onTap: info != null && !_naming ? () => _startNaming(known) : null,
        ),
        if (info != null && _naming) ..._nameParts(colors, body, known),
        const SizedBox(height: Space.s),
        _LinkLine(state: link, todo: todo),
        if (info != null) ...[
          const SizedBox(height: Space.s),
          _Words(strings.radiosNearby(status.repeatersHeard), key: const Key('radios-nearby'), style: body),
          // What the list's short line leaves out: why the number matters. Not over a radio set
          // for another area: that part says why nobody is heard, and has enough to read.
          if (_areaParts(colors, body, checkPreset(info, widget.countryCode, repeatersHeard: status.repeatersHeard, table: presetTable)).isEmpty)
            _Words(
              strings.radiosNearbyWhy(status.repeatersHeard),
              key: const Key('radios-why'),
              style: StafettType.meta.copyWith(color: colors.inkMuted),
            ),
          ..._areaParts(colors, body, checkPreset(info, widget.countryCode, repeatersHeard: status.repeatersHeard, table: presetTable)),
        ],
        if (status.link == LinkState.off && status.heldByYou && widget.onConnect != null && !_forgetting)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
            child: FilledButton(key: const Key('connect'), onPressed: _busy ? null : _connect, child: Text(strings.connectRadio)),
          )
        else if (status.link == LinkState.off && !_forgetting)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
            child: OutlinedButton(onPressed: widget.onSearch, child: Text(strings.searchForRadios)),
          ),
        if (widget.service != null || _mayNotify == false) ..._backgroundParts(colors, body),
        if (info != null && _app.louSettings != null) LouSection(settings: _app.louSettings!, part: LouPart.plain),
        const SizedBox(height: Space.s),
        // Beside "Use another radio": both let go of the radio, and this one keeps it remembered.
        if (status.link != LinkState.off && widget.onDisconnect != null && !_forgetting) ...[
          _Link(strings.disconnectRadio, key: const Key('disconnect'), onTap: _busy ? null : _disconnect),
          // While connected the radio does not show itself to other apps.
          _Words(strings.disconnectForOtherApp, key: const Key('disconnect-why'), style: StafettType.meta.copyWith(color: colors.inkMuted)),
        ],
        ..._forgetParts(body),
        if (info != null) ...[
          const SizedBox(height: Space.s),
          const Divider(),
          Fold(key: _foldKey, open: _advanced, onTap: _toggleAdvanced),
          if (_advanced) ...[
            ..._advancedParts(colors, body, status, info.publicKey, device?.maxContacts ?? 0),
            if (_app.louSettings != null)
              LouSection(
                settings: _app.louSettings!,
                part: LouPart.advanced,
                nameOfKey: (start) {
                  for (final person in _app.contacts.contacts) {
                    if (LouSettings.keyHex(person.publicKey).startsWith(start)) return person.name;
                  }
                  return null;
                },
              ),
            CompanionCheck(app: _app, countryCode: widget.countryCode),
            ..._aboutParts(RadioParameters.of(info), device?.model, device?.version, kept),
          ],
        ],
        ..._mapParts(colors),
        _Link(
          strings.aboutApp,
          key: const Key('about-app'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => SwipeBack(child: AboutScreen(outside: widget.outside))),
          ),
        ),
        // The version last, under "Advanced", where chat apps keep theirs.
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, 0),
          child: Text(
            strings.runningVersion(stafettVersion),
            key: const Key('version'),
            style: StafettType.small.copyWith(color: colors.inkMuted),
          ),
        ),
        if (widget.updates != null) UpdateOfferView(updates: widget.updates!),
      ],
    );
  }

  /// The field for a new name, under the profile: what the name is for, how much room is left when
  /// little is, and the two answers.
  List<Widget> _nameParts(StafettColors colors, TextStyle body, String current) {
    final problem = nameProblem(_name.text, limit: RadioSession.maxNameBytes);
    final left = RadioSession.maxNameBytes - nameBytes(_name.text);
    final String? room = left < 0
        ? strings.tooLongBy(-left)
        : left <= _sayRoomFrom
        ? strings.roomLeft(left)
        : null;
    final same = _name.text.trim() == current;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, 0),
        child: Semantics(
          label: strings.yourName,
          child: TextField(
            key: const Key('name'),
            controller: _name,
            style: body,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(hintText: strings.yourName),
          ),
        ),
      ),
      const SizedBox(height: Space.s),
      if (room == null)
        _Words(strings.nameWhy, style: StafettType.meta.copyWith(color: colors.inkMuted))
      else
        _Words(
          room,
          key: const Key('name-room'),
          style: left < 0 ? StafettType.metaBold.copyWith(color: colors.warning) : StafettType.meta.copyWith(color: colors.inkMuted),
        ),
      if (_nameProblem != null) ...[
        const SizedBox(height: Space.s),
        _Words(_nameProblem!, key: const Key('name-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton(
              onPressed: _busy || problem != null || same ? null : _saveName,
              child: Text(strings.saveName),
            ),
            TextButton(
              onPressed: _busy ? null : () => setState(() => _naming = false),
              child: Text(strings.cancel),
            ),
          ],
        ),
      ),
    ];
  }

  /// A radio that is not set as the country's radios are: the first run's words and its one button.
  /// A radio that is, or a country with no usual settings: nothing at all.
  List<Widget> _areaParts(StafettColors colors, TextStyle body, PresetCheck check) {
    final country = widget.countryCode;
    if (check is! PresetMismatch || country == null) return const [];
    return [
      const SizedBox(height: Space.m),
      _Words(strings.areaTitle, key: const Key('area'), style: StafettType.bodyBold.copyWith(color: colors.ink)),
      const SizedBox(height: Space.xs),
      _Words(strings.areaWhy(country), key: const Key('area-why'), style: body),
      const SizedBox(height: Space.s),
      _Words(strings.areaSafe, key: const Key('area-safe'), style: body),
      if (_settingsProblem != null) ...[
        const SizedBox(height: Space.s),
        _Words(_settingsProblem!, key: const Key('settings-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
        child: FilledButton(
          onPressed: _busy ? null : () => _switchSettings(check.suggested),
          child: Text(strings.areaSwitch(country)),
        ),
      ),
    ];
  }

  /// The switch for staying connected with one sentence on what it means, and notifications only
  /// when the phone does not allow them.
  List<Widget> _backgroundParts(StafettColors colors, TextStyle body) {
    final service = widget.service;
    return [
      const SizedBox(height: Space.s),
      if (service != null) ...[
        _Switch(title: strings.stayConnected, on: service.on, onTap: _switchService),
        _Words(
          service.on ? strings.stayConnectedOn : strings.stayConnectedOff,
          key: const Key('service-what'),
          style: StafettType.meta.copyWith(color: colors.inkMuted),
        ),
      ],
      if (_mayNotify == false) ...[
        const SizedBox(height: Space.m),
        _Words(strings.notificationsRefused, key: const Key('notifications-refused'), style: body),
        _Link(strings.openSettings, onTap: widget.permissions!.openAppSettings),
      ],
    ];
  }

  /// The switch for keeping map tiles on the phone, what it means, and "Clear map tiles" while
  /// some are kept. Nothing where the app has no map.
  List<Widget> _mapParts(StafettColors colors) {
    final keep = _mapKeep;
    if (keep == null) return const [];
    return [
      const SizedBox(height: Space.s),
      _Switch(name: 'map-keep', title: strings.mapKeep, on: keep, onTap: _switchMapKeep),
      _Words(
        keep ? strings.mapKeepOn(_app.mapTiles!.cap ~/ 1000000) : strings.mapKeepOff,
        key: const Key('map-keep-what'),
        style: StafettType.meta.copyWith(color: colors.inkMuted),
      ),
      if (_mapBytes > 0) _Link(strings.mapClear((_mapBytes / 1000000).toStringAsFixed(1)), key: const Key('map-clear'), onTap: _clearMapTiles),
    ];
  }

  /// "Use another radio", and after its press the one sentence and the two answers.
  List<Widget> _forgetParts(TextStyle body) {
    if (!_forgetting) {
      return [_Link(strings.useAnotherRadio, onTap: () => setState(() => _forgetting = true))];
    }
    // Under a line and its own name, so that the sentence is not read as what the button over it
    // does: a radio set for another area has "Set it for ..." right there.
    return [
      const SizedBox(height: Space.s),
      const Divider(),
      const SizedBox(height: Space.m),
      _Words(strings.useAnotherRadio, key: const Key('forget-head'), style: StafettType.bodyBold.copyWith(color: body.color)),
      const SizedBox(height: Space.xs),
      _Words(strings.forgetWhy, key: const Key('forget-why'), style: body),
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton(onPressed: _busy ? null : _forget, child: Text(strings.forgetRadio)),
            TextButton(
              onPressed: _busy ? null : () => setState(() => _forgetting = false),
              child: Text(strings.keepRadio),
            ),
          ],
        ),
      ),
    ];
  }

  void _toggleAdvanced() {
    setState(() => _advanced = !_advanced);
    if (!_advanced) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final fold = _foldKey.currentContext;
      if (fold != null && fold.mounted) Scrollable.ensureVisible(fold, alignment: 0);
    });
  }

  /// "About this radio", the end of "Advanced": what somebody who helps asks for, as the radio says it.
  List<Widget> _aboutParts(RadioParameters settings, String? model, String? version, KeptRadio? kept) {
    return [
      _Heading(strings.aboutRadio),
      if (model != null) _Fact(strings.aboutModel, model, valueKey: const Key('about-model')),
      if (version != null) _Fact(strings.aboutFirmware, version, valueKey: const Key('about-firmware')),
      if (kept != null)
        _Fact(
          strings.aboutLink,
          kept.kind == RadioKind.usb ? strings.onUsb : strings.onBluetooth,
          valueKey: const Key('about-link'),
        ),
      _Fact(
        strings.aboutSettings,
        strings.radioSettings(
          frequencyKhz: settings.frequencyKhz,
          bandwidthHz: settings.bandwidthHz,
          spreadingFactor: settings.spreadingFactor,
          codingRate: settings.codingRate,
        ),
        valueKey: const Key('about-settings'),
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
      _Heading(strings.region),
      _Words(strings.regionWhat, style: muted),
      const SizedBox(height: Space.s),
      // What holds now: information, in a box of its own, apart from what can be chosen.
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, 0),
        child: DecoratedBox(
          key: const Key('region-now'),
          decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(Shape.bubble)),
          child: Padding(
            padding: const EdgeInsets.all(Space.m),
            child: Text(strings.regionInUse(status.scope), key: const Key('region-in-use'), style: body),
          ),
        ),
      ),
      // Only while the radio's own learning is in use: it is the radio that asks.
      if (_app.scope.radioLearns) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, Space.m, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('ask-radios'),
              // Resting, it reads as resting: the theme gives a text button one colour only.
              style: ButtonStyle(
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.disabled) ? colors.inkMuted : colors.ink,
                ),
              ),
              onPressed: _askResting ? null : _askRadios,
              child: Text(strings.askRadios),
            ),
          ),
        ),
        if (_askNote != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, 0),
            child: Text(_askNote!, key: const Key('ask-note'), style: muted),
          ),
      ],
      // What can be chosen: one of four, with a ring before each and a dot in the one that holds.
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.xs),
        child: Semantics(
          header: true,
          child: Text(strings.regionPick, key: const Key('region-pick'), style: StafettType.bodyBold.copyWith(color: colors.ink)),
        ),
      ),
      _Choice(
        key: const Key('region-automatic'),
        title: strings.regionAutomatic,
        what: strings.regionAutomaticWhat,
        chosen: owner.isAutomatic,
        onTap: _app.scope.chooseAutomatic,
      ),
      _Choice(
        key: const Key('region-none'),
        title: strings.regionNone,
        what: strings.regionNoneWhat,
        chosen: owner.noScope,
        onTap: _app.scope.chooseNoScope,
      ),
      _Choice(
        key: const Key('region-radio'),
        title: strings.regionRadio,
        what: _app.scope.radioCanDecide ? strings.regionRadioWhat : strings.regionRadioCannot,
        chosen: owner.radioDecides,
        unavailable: !_app.scope.radioCanDecide,
        onTap: _app.scope.radioCanDecide ? _app.scope.letRadioDecide : null,
      ),
      _Choice(
        key: const Key('region-named'),
        title: strings.regionNamed,
        what: strings.regionNamedWhat,
        chosen: owner.name != null,
        // Chosen by typing a name: a tap on the row leads to the field.
        onTap: _regionField.requestFocus,
      ),
      // The field and its button belong to the choice above them: they start where its words do.
      Padding(
        padding: const EdgeInsets.fromLTRB(_Choice.wordsAt, 0, Space.m, 0),
        child: Semantics(
          label: strings.regionNameHint,
          child: TextField(
            key: const Key('region-name'),
            controller: _region,
            focusNode: _regionField,
            style: body,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _useRegion(),
            decoration: InputDecoration(hintText: strings.regionNameHint),
          ),
        ),
      ),
      const SizedBox(height: Space.s),
      Padding(
        padding: const EdgeInsets.fromLTRB(_Choice.wordsAt, 0, Space.l, 0),
        child: Text(
          bad ? strings.regionNameBad : strings.regionNameForm,
          key: const Key('region-form'),
          style: bad ? StafettType.metaBold.copyWith(color: colors.warning) : muted,
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(_Choice.wordsAt, Space.s, Space.m, 0),
        child: OutlinedButton(
          onPressed: named == null || named == owner.name ? null : _useRegion,
          child: Text(strings.useRegion),
        ),
      ),
      _Heading(strings.publicKey),
      _Words(strings.publicKeyWhat, style: muted),
      const SizedBox(height: Space.s),
      // Every character as wide as the next, so that none is taken for another.
      _Words(keyInGroups(publicKey), key: const Key('public-key'), style: body.copyWith(fontFamily: StafettType.mono)),
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.m, 0),
        child: Row(
          children: [
            TextButton(onPressed: () => _copyKey(publicKey), child: Text(strings.copyKey)),
            if (_copied) ...[
              const SizedBox(width: Space.s),
              Text(strings.keyCopied, key: const Key('key-copied'), style: muted),
            ],
          ],
        ),
      ),
      const SizedBox(height: Space.m),
      _Words(strings.contactsOnRadio(_app.contacts.contacts.length, room), key: const Key('contacts'), style: body),
      const SizedBox(height: Space.s),
      _Words(strings.contactsTidy(tidyFillPercent), style: muted),
      _Heading(strings.lists),
      _Switch(name: 'auto-channels', title: strings.autoAddChannels, on: _app.autoAddChannels, onTap: _switchAutoChannels),
      _Words(
        _app.autoAddChannels ? strings.autoAddChannelsOn : strings.autoAddChannelsOff,
        key: const Key('auto-channels-what'),
        style: muted,
      ),
      _Switch(name: 'repeaters-tab', title: strings.showRepeaters, on: _app.showsRepeaters, onTap: _switchRepeatersTab),
      _Words(strings.showRepeatersWhat, style: muted),
    ];
  }

  Future<void> _switchRepeatersTab() async {
    await _app.setShowsRepeaters(!_app.showsRepeaters);
    if (mounted) setState(() {});
  }

  Future<void> _switchAutoChannels() async {
    await _app.setAutoAddChannels(!_app.autoAddChannels);
    if (mounted) setState(() {});
  }
}

/// The top of the screen, as the profile of a chat app: a round picture with the name's initials on
/// the name's colour, the name, and one line that says a tap changes it. The radio has no photo to
/// show; the picture is the one other people see beside this person's messages.
class _Profile extends StatelessWidget {
  const _Profile({required this.name, required this.onTap});

  /// The radio's name. Empty when none is known: the outline of a person, and words that say so.
  final String name;

  /// Opens the name for a change. Null while it cannot be changed.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      button: onTap != null,
      child: InkWell(
        key: const Key('profile'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
          child: Row(
            children: [
              SenderPicture(name: name, size: Shape.pictureProfile),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.isEmpty ? strings.radioWithoutName : name,
                      key: const Key('radio-name'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: StafettType.title.copyWith(color: colors.ink),
                    ),
                    if (onTap != null) ...[
                      const SizedBox(height: Space.xs),
                      Text(strings.changeName, style: StafettType.meta.copyWith(color: colors.inkMuted)),
                    ],
                  ],
                ),
              ),
              // A pencil, where a chat app's profile has one: the row can be changed.
              if (onTap != null) ...[
                const SizedBox(width: Space.s),
                ExcludeSemantics(child: Icon(Icons.edit_outlined, key: const Key('edit-name'), color: colors.inkMuted)),
              ],
            ],
          ),
        ),
      ),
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

/// The name of a part of "Advanced", at the size of a screen's title.
class _Heading extends StatelessWidget {
  const _Heading(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.s),
      child: Semantics(
        header: true,
        child: Text(words, style: StafettType.title.copyWith(color: colors.ink)),
      ),
    );
  }
}

/// One fact about the radio: what it is at the left, muted, and its value at the right.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {required this.valueKey});

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: StafettType.meta.copyWith(color: colors.inkMuted)),
            const SizedBox(width: Space.m),
            Expanded(
              child: Text(value, key: valueKey, textAlign: TextAlign.end, style: StafettType.meta.copyWith(color: colors.ink)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Something to tap that is not the main thing on the screen: underlined words at the margin.
class _Link extends StatelessWidget {
  const _Link(this.words, {super.key, required this.onTap});

  final String words;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        // The button's own padding brings the words to the margin.
        padding: const EdgeInsets.only(left: Space.s),
        child: TextButton(onPressed: onTap, child: Text(words)),
      ),
    );
  }
}

/// The link's state in the status line's words and, for a link that is off, what to do. A fault is
/// bold, in the warning colour, with the "not sent" disc before it, as on the status line.
class _LinkLine extends StatelessWidget {
  const _LinkLine({required this.state, required this.todo});

  final StatusWords state;
  final String? todo;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final todo = this.todo;
    if (!state.isFault) return _Words(state.words, key: const Key('link'), style: body);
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
                child: ExcludeSemantics(child: DeliveryMark.fault()),
              ),
              Expanded(
                child: Text(state.words, key: const Key('link'), style: StafettType.bodyBold.copyWith(color: colors.warning)),
              ),
            ],
          ),
          if (todo != null) ...[
            const SizedBox(height: Space.xs),
            Text(todo, key: const Key('link-todo'), style: body),
          ],
        ],
      ),
    );
  }
}

/// A switch as chat apps draw one: what it is for, and a track with a round knob that stands at the
/// right, on a filled track, while it is on. The whole row is the tap target, and nothing moves:
/// the knob is at one end or at the other.
class _Switch extends StatelessWidget {
  const _Switch({required this.title, required this.on, required this.onTap, this.name = 'service'});

  /// The start of the keys: `<name>-switch` on the row, `<name>-on` or `<name>-off` on the knob.
  final String name;

  final String title;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      toggled: on,
      child: InkWell(
        key: Key('$name-switch'),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: Shape.touch),
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Row(
            children: [
              Expanded(child: Text(title, style: StafettType.body.copyWith(color: colors.ink))),
              const SizedBox(width: Space.m),
              ExcludeSemantics(
                child: Container(
                  key: Key(on ? '$name-on' : '$name-off'),
                  width: Shape.switchWidth,
                  height: Shape.switchHeight,
                  padding: const EdgeInsets.all(Space.xs),
                  alignment: on ? Alignment.centerRight : Alignment.centerLeft,
                  decoration: ShapeDecoration(
                    color: on ? colors.ink : null,
                    shape: StadiumBorder(side: BorderSide(color: on ? colors.ink : colors.rule, width: Shape.line)),
                  ),
                  child: Container(
                    width: Shape.switchHeight - 2 * Space.xs,
                    height: Shape.switchHeight - 2 * Space.xs,
                    decoration: BoxDecoration(color: on ? colors.paper : colors.rule, shape: BoxShape.circle),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the owner's choices for the region: a ring to tick, its name, and one sentence about it.
/// The one that holds has a dot in its ring and the word "Chosen" at the right. One that is
/// [unavailable] on this radio is drawn muted and cannot be tapped.
class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.title, required this.what, required this.chosen, this.unavailable = false, this.onTap});

  final String title;
  final String what;
  final bool chosen;
  final bool unavailable;
  final VoidCallback? onTap;

  /// The ring's size, and where the words start: after the margin, the ring and the gap.
  static const double ring = 24;
  static const double wordsAt = Space.m + ring + Space.m;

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
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Container(
                    key: chosen ? const Key('choice-dot') : null,
                    width: ring,
                    height: ring,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: unavailable ? colors.divider : (chosen ? colors.ink : colors.rule),
                        width: chosen ? 2 : Shape.line,
                      ),
                    ),
                    child: chosen
                        ? DecoratedBox(
                            decoration: BoxDecoration(shape: BoxShape.circle, color: colors.ink),
                            child: const SizedBox(width: ring / 2, height: ring / 2),
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(title, style: StafettType.bodyBold.copyWith(color: unavailable ? colors.inkMuted : colors.ink)),
                          ),
                          if (chosen) Text(strings.chosen, style: StafettType.metaBold.copyWith(color: colors.ink)),
                        ],
                      ),
                      const SizedBox(height: Space.xs),
                      Text(what, style: StafettType.meta.copyWith(color: colors.inkMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
