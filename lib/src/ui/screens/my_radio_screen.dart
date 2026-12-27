import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/alarm_sender.dart';
import '../../app/app_state.dart';
import '../../app/radio_parts.dart';
import '../../app/app_update.dart';
import '../../app/lou_settings.dart';
import '../../app/version.dart';
import '../../background/link_service.dart';
import '../../firstrun/factory_name.dart';
import '../../firstrun/kept_radio.dart';
import '../../firstrun/nearby_hello.dart';
import '../../firstrun/phone_permissions.dart';
import '../../link/link.dart';
import '../../radio/battery.dart';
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
import '../widgets/rebuild_on.dart';
import '../widgets/sender_picture.dart';
import '../widgets/settings_row.dart';
import '../widgets/swipe_back.dart';
import '../widgets/update_offer.dart';
import 'about_screen.dart';
import 'companion_check.dart';
import 'new_chat_screen.dart' show helloFailed, helloWords;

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

/// The model without the screen type the firmware ends it with ("Heltec V4 R8 OLED"): that says which
/// firmware file runs, not whether a screen is fitted. "About this radio" keeps the whole name.
String modelWithoutScreen(String model) => model.replaceFirst(RegExp(r' (OLED|TFT)$'), '');

/// "Settings": the app's settings in categories (NEWCOMER-APP-60), as chat apps lay theirs out. At
/// the top a card with a round picture, the name, whether the radio is connected, its battery and how many
/// relays nearby pass messages on; under it a radio set for another area, only when it is, and
/// "Connect" or "Search for radios" while the radio is not connected, so that the way back to a
/// radio is on the first page. Then four rows, each with one line on what it holds and each
/// opening a page of its own:
///
/// - "Radio": the connection ("Disconnect", "Use another radio" and its "Forget this radio",
///   staying connected in the background), the name (a tap changes it), the region in use with
///   where to change it, "Check my radio's settings", the lou radio's plain part, and "About this
///   radio": the model, the firmware, how it is connected and the radio settings;
/// - "App": the lists (what Groups adds by itself, the Repeaters tab), how full the radio's list of
///   people is, the map's tiles, and whether notifications are allowed;
/// - "Advanced", while a radio is connected: the region with the owner's four choices, each with
///   what it would give now, "Ask the relays now", the radio's public address, the lou radio's
///   advanced part;
/// - "About Stafett".
///
/// Last of all the version line ("Running Stafett v…"), where chat apps keep theirs, and under it a
/// newer beta with "Update" when there is one.
///
/// Nothing else belongs here: no position, no telemetry, no administration of other radios, and no
/// key but the public one.
class MyRadioScreen extends StatefulWidget {
  const MyRadioScreen({
    super.key,
    required this.app,
    required this.countryCode,
    this.service,
    this.permissions,
    required this.onSearch,
    required this.onUseAnother,
    this.onAdd,
    this.kept,
    this.onDisconnect,
    this.onConnect,
    this.outside,
    this.updates,
    this.hello,
    this.toUpdate = false,
    this.toAlarm = false,
  });

  final AppState app;

  /// The phone's country, for the preset check. Null when it is not known.
  final String? countryCode;

  /// The foreground service and its switch. Null where there is none: no switch is shown.
  final LinkService? service;

  /// For whether notifications are allowed, and the way to the phone's settings.
  final PhonePermissions? permissions;

  /// Opens the pairing with the remembered radio kept, for a radio that is away or has a fault.
  final VoidCallback onSearch;

  /// Disconnects and forgets the radio it is given, and opens the pairing.
  final Future<void> Function(RadioParts radio) onUseAnother;

  /// "Add another radio": opens the pairing for one more, and lets go of none. Null where there is none.
  final VoidCallback? onAdd;

  /// What is remembered of one of several radios. Null where only one is known of.
  final KeptRadio? Function(RadioParts radio)? kept;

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

  /// "Tell people nearby I am here", offered while the radio is connected. Null where there is none.
  final NearbyHello? hello;

  /// Opened from the toast of a newer beta: the list goes down to the update, the last part.
  final bool toUpdate;

  /// Opened from the notification of an alarm that was given up: "Radio" opens at once, which says
  /// what became of it and has the control to send it again.
  final bool toAlarm;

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

  /// The radio the question "Use another radio" is about, its name and what is remembered of it: those it was
  /// asked with, whatever radio the page speaks of when it is answered. Null while it is not asked.
  (RadioParts, String, KeptRadio?)? _leaving;
  bool get _forgetting => _leaving != null;

  /// Counts every change of this state: the pages opened from the top page are routes of their
  /// own, built from this state, and rebuild on it. Not disposed: a page still sliding away after
  /// this screen closed lets go of it then.
  final ValueNotifier<int> _changes = ValueNotifier(0);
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

  /// The radio's battery in millivolts, asked for when this screen opens and once a minute while it
  /// is open. Null while the radio is away, has not answered, or measures none.
  int? _battery;
  Timer? _batteryAgain;
  StreamSubscription<Object?>? _radioHere;

  /// The public address of the radio last seen here. What a tap gave stands only under that radio.
  String? _radio;

  AppState get _app => widget.app;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _changes.value++;
  }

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
    _radioHere = _app.statuses.listen((_) {
      _followBattery();
      _followRadio();
    });
    _followBattery();
    _followRadio();
    if (widget.toUpdate) WidgetsBinding.instance.addPostFrameCallback((_) => _toUpdate(8));
    if (widget.toAlarm) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _openRadioPage() : null);
  }

  /// To the end of the list, where the update is: again over a few frames, while the parts built on
  /// the way down make the list longer.
  void _toUpdate(int left) {
    if (!mounted || !_scroll.hasClients) return;
    final end = _scroll.position.maxScrollExtent;
    if (_scroll.offset != end) _scroll.jumpTo(end);
    if (left > 0) WidgetsBinding.instance.addPostFrameCallback((_) => _toUpdate(left - 1));
  }

  /// Asks for the battery at once when the radio is here, then every minute, until it is away.
  void _followBattery() {
    if (_app.status.link != LinkState.connected || !_app.status.isStarted) {
      _batteryAgain?.cancel();
      _batteryAgain = null;
      if (_battery != null) setState(() => _battery = null);
    } else if (_batteryAgain == null) {
      _batteryAgain = Timer.periodic(const Duration(minutes: 1), (_) => _askBattery());
      _askBattery();
    }
  }

  /// Another radio than before: what became of the taps was about the other one, and a name being
  /// written was for it. A tap whose answer is still awaited ends when the link drops, so its outcome
  /// is here before the next radio is.
  void _followRadio() {
    final info = _app.session.selfInfo;
    if (info == null) return;
    final now = keyHex(info.publicKey);
    if (now == _radio) return;
    final first = _radio == null;
    _radio = now;
    if (first) return;
    setState(() {
      _told = _toldAll = null;
      _askNote = _settingsProblem = null;
      _copied = _naming = false;
      _battery = null;
    });
    if (_batteryAgain != null) _askBattery();
  }

  Future<void> _askBattery() async {
    final session = _app.session;
    int? now;
    try {
      now = await readBattery(session);
    } on RadioException {
      return; // The last answer stands until the radio is away.
    }
    if (mounted && identical(session, _app.session) && now != _battery) setState(() => _battery = now);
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
    _radioHere?.cancel();
    _batteryAgain?.cancel();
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
    final session = _app.session;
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
      // Another radio is in use by now: what became of this one's name is not about it.
      if (!identical(session, _app.session)) return;
      _nameProblem = problem;
      _naming = problem != null;
    });
  }

  Future<void> _switchSettings(RadioParameters usual) async {
    final session = _app.session;
    setState(() => _busy = true);
    String? problem;
    try {
      await session.setRadioParameters(usual);
    } on RadioException {
      problem = strings.radioNoAnswer;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (identical(session, _app.session)) _settingsProblem = problem;
    });
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    try {
      await widget.onDisconnect!();
    } finally {
      // Also when the phone could not save it: the radio is let go, and "Connect" must work.
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    await widget.onConnect!();
    if (mounted) setState(() => _busy = false);
  }

  /// Back to the top page from a page opened on it: what comes next closes "Settings" itself.
  void _toTop() {
    final mine = ModalRoute.of(context);
    if (mine != null) Navigator.of(context).popUntil((route) => route == mine);
  }

  void _search() {
    _toTop();
    widget.onSearch();
  }

  Future<void> _forget(RadioParts radio, KeptRadio? asked) async {
    // Another radio took its place meanwhile, from a setup that was left: that one was not asked about.
    if (!identical(widget.kept?.call(radio), asked)) return setState(() => _leaving = null);
    setState(() => _busy = true);
    _toTop();
    try {
      await widget.onUseAnother(radio);
    } catch (_) {
      if (mounted) setState(() => _busy = false);
      rethrow;
    }
  }

  void _useRegion() {
    final name = regionNameTyped(_region.text);
    if (name == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _app.scope.chooseScope(name);
  }

  /// Has the radio ask the radios nearby for their region. The button rests for 60 seconds after a
  /// tap, as the radio asks at most once a minute.
  Future<void> _askRadios() async {
    final scope = _app.scope;
    setState(() {
      _askResting = true;
      _askNote = null;
    });
    _askRest?.cancel();
    _askRest = Timer(const Duration(seconds: 60), () {
      if (mounted) setState(() => _askResting = false);
    });
    String? note;
    try {
      await scope.askRadios();
      note = strings.askedRadios;
    } on RadioRefused {
      note = strings.askRefused;
    } on RadioException {
      note = strings.radioNoAnswer;
    } on StateError {
      note = null; // The radio turned out not to learn, and the button goes with that.
    }
    if (mounted && identical(scope, _app.scope)) setState(() => _askNote = note);
  }

  Future<void> _copyKey(List<int> key) async {
    await Clipboard.setData(ClipboardData(text: keyHex(key)));
    if (mounted) setState(() => _copied = true);
  }

  List<Stream<Object?>> get _streams => [_app.statuses, _app.link.states, _app.contactsChanged, _app.louChanged];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(strings.myRadio)),
      body: SafeArea(
        child: RebuildOn(streams: _streams, builder: _parts),
      ),
    );
  }

  void _openRadioPage() => _open(strings.settingsRadio, 'radio', _radioParts);

  /// Opens one of the pages under the top page: [parts] built from this state, again at each of
  /// its changes and at each of the radio's.
  void _open(String title, String name, List<Widget> Function(BuildContext context) parts) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwipeBack(
          child: Scaffold(
            key: Key('page-$name'),
            appBar: AppBar(title: Text(title)),
            body: SafeArea(
              child: ListenableBuilder(
                listenable: _changes,
                builder: (context, _) => RebuildOn(
                  streams: _streams,
                  builder: (context) => ListView(padding: const EdgeInsets.only(bottom: Space.l), children: parts(context)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The radio's own name; while it is away, the one it last gave; failing that, what the list of
  /// radios called it. With several radios it is the one the link's state is about.
  String get _known =>
      _app.radios.length > 1 ? _nameOf(_app.radioShown) : (_app.session.selfInfo?.name ?? _ownName ?? _kept?.name ?? '').trim();

  String _nameOf(RadioParts radio) => (radio.session.selfInfo?.name ?? widget.kept?.call(radio)?.name ?? '').trim();

  /// The link's state, with the radio's model when it is connected and says it.
  StatusWords _linkState(AppStatus status) {
    final model = _app.session.deviceInfo?.model;
    if (status.link == LinkState.connected && status.isStarted && model != null) return StatusWords(strings.connectedTo(modelWithoutScreen(model)));
    return linkWords(status);
  }

  /// The top page: the card, what to mend or do now, the four rows, and the version.
  Widget _parts(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final status = _app.status;
    final info = _app.session.selfInfo;
    final area = info == null
        ? const <Widget>[]
        : _areaParts(colors, body, checkPreset(info, widget.countryCode, repeatersHeard: status.repeatersHeard, table: presetTable));

    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: Space.l),
      children: [
        _Card(
          name: _known,
          link: _linkState(status),
          todo: linkTodo(status),
          battery: _battery == null ? null : strings.batteryWords(batteryLevel(_battery!)),
          nearby: info == null ? null : strings.radiosNearby(status.repeatersHeard),
          // What the list's short line leaves out: why the number matters. Not over a radio set for
          // another area: that part says why nobody is heard, and has enough to read.
          why: info == null || area.isNotEmpty ? null : strings.radiosNearbyWhy(status.repeatersHeard),
        ),
        ...area,
        ..._connectParts(status),
        if (status.isStarted && (widget.hello?.enabled ?? false)) ..._tellParts(colors),
        const SizedBox(height: Space.m),
        SettingsRow(
          key: const Key('settings-radio'),
          whatKey: const Key('settings-radio-what'),
          title: strings.settingsRadio,
          what: strings.settingsRadioWhat,
          onTap: _openRadioPage,
        ),
        SettingsRow(
          key: const Key('settings-app'),
          whatKey: const Key('settings-app-what'),
          title: strings.settingsApp,
          what: strings.settingsAppWhat,
          onTap: () => _open(strings.settingsApp, 'app', _appParts),
        ),
        // What it holds is the connected radio's: a radio that is away has nothing to show in it.
        if (info != null)
          SettingsRow(
            key: const Key('settings-advanced'),
          whatKey: const Key('settings-advanced-what'),
            title: strings.advanced,
            what: strings.settingsAdvancedWhat,
            onTap: () => _open(strings.advanced, 'advanced', _advancedParts),
          ),
        SettingsRow(
          key: const Key('about-app'),
          whatKey: const Key('about-app-what'),
          title: strings.aboutApp,
          what: strings.settingsAboutWhat,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SwipeBack(child: AboutScreen(outside: widget.outside, updatesFrom: updatesFrom(widget.updates))),
            ),
          ),
        ),
        // The version last, where chat apps keep theirs.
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

  /// "Tell people nearby I am here" and "Tell people far away I am here": the radio says its name
  /// once. They stand here whenever a radio is connected, for the places in the lists come and go
  /// with what is in them. Both are transmissions and follow a tap only.
  List<Widget> _tellParts(StafettColors colors) => [
    _Button(strings.tellNearby, key: const Key('tell-nearby'), onTap: _telling ? null : _tell),
    _toldPart(colors, _told, helloWords, 'told', strings.tellNearbyWhat, 'tell-nearby-what'),
    _Button(strings.tellAll, key: const Key('tell-all'), onTap: _tellingAll ? null : _tellAll),
    _toldPart(colors, _toldAll, _allWords, 'told-all', strings.tellAllWhat, 'tell-all-what'),
  ];

  static String _allWords(HelloOutcome told) => told == HelloOutcome.sent ? strings.tellAllDone : helloWords(told);

  /// What a tap does or, after one, what became of it.
  Widget _toldPart(StafettColors colors, HelloOutcome? told, String Function(HelloOutcome) words, String toldKey, String what, String whatKey) {
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    if (told == null) return _Words(what, key: Key(whatKey), style: muted);
    return Semantics(
      liveRegion: true,
      child: _Words(
        words(told),
        key: Key(toldKey),
        style: helloFailed(told) ? StafettType.metaBold.copyWith(color: colors.warning) : muted,
      ),
    );
  }

  HelloOutcome? _told;
  bool _telling = false;

  Future<void> _tell() async {
    final session = _app.session;
    setState(() => _telling = true);
    HelloOutcome told = HelloOutcome.failed;
    try {
      told = await widget.hello!.send(_app);
    } finally {
      if (mounted) {
        setState(() {
          _telling = false;
          if (identical(session, _app.session)) _told = told;
        });
      }
    }
  }

  HelloOutcome? _toldAll;
  bool _tellingAll = false;

  Future<void> _tellAll() async {
    final session = _app.session;
    setState(() => _tellingAll = true);
    HelloOutcome told = HelloOutcome.failed;
    try {
      told = await widget.hello!.sendToAll(_app);
    } finally {
      if (mounted) {
        setState(() {
          _tellingAll = false;
          if (identical(session, _app.session)) _toldAll = told;
        });
      }
    }
  }

  /// "Connect" for a radio the person disconnected, "Search for radios" for one that is away.
  List<Widget> _connectParts(AppStatus status) {
    if (status.link != LinkState.off || _forgetting) return const [];
    if (status.heldByYou && widget.onConnect != null) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
          child: FilledButton(key: const Key('connect'), onPressed: _busy ? null : _connect, child: Text(strings.connectRadio)),
        ),
      ];
    }
    return [_Button(strings.searchForRadios, key: const Key('search'), onTap: _search)];
  }

  /// "Radio": the connection, the name, the region in use, the check, and "About this radio".
  List<Widget> _radioParts(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final status = _app.status;
    final info = _app.session.selfInfo;
    final device = _app.session.deviceInfo;
    final known = _known;
    return [
      _Heading(strings.settingsConnection),
      _LinkLine(state: _linkState(status), todo: linkTodo(status)),
      // An alarm does not go with the radio: what becomes of it is said here until it is back. That
      // it was given up is said here as well after a tap on its notification: its own part, which says
      // it too, may be further down than the screen.
      if (info == null || !(_app.louSettings?.has('sos') ?? false))
        AlarmStatus(alarm: _app.alarm)
      else if (widget.toAlarm)
        AlarmStatus(alarm: _app.alarm, rest: false),
      ..._connectParts(status),
      // Beside "Use another radio": both let go of the radio, and this one keeps it remembered.
      if (status.link != LinkState.off && widget.onDisconnect != null && !_forgetting) ...[
        _Button(strings.disconnectRadio, key: const Key('disconnect'), onTap: _busy ? null : _disconnect),
        // While connected the radio does not show itself to other apps.
        const SizedBox(height: Space.xs),
        _Words(strings.disconnectForOtherApp, key: const Key('disconnect-why'), style: muted),
      ],
      // Nothing to add to before there is one.
      if (widget.onAdd != null && widget.kept?.call(_app.radioShown) != null && _leaving == null) ...[
        _Button(strings.addRadio, key: const Key('add-radio'), onTap: _busy ? null : widget.onAdd),
        const SizedBox(height: Space.xs),
        _Words(strings.addRadioWhat, key: const Key('add-radio-what'), style: muted),
      ],
      ..._forgetParts(colors, body),
      if (widget.service != null) ..._serviceParts(colors),
      _Heading(strings.yourName),
      _Profile(
        name: known,
        // The name is the radio's to keep: it can be changed only while the radio is here.
        onTap: info != null && !_naming ? () => _startNaming(known) : null,
      ),
      if (info != null && _naming) ..._nameParts(colors, body, known),
      if (info != null) ...[
        _Heading(strings.region),
        _Words('${strings.regionInUse(status.scope)} ${strings.regionChangeIt}', key: const Key('radio-region'), style: body),
        if (_app.louSettings != null) LouSection(settings: _app.louSettings!, part: LouPart.plain, alarm: _app.alarm),
        CompanionCheck(app: _app, countryCode: widget.countryCode),
        ..._aboutParts(RadioParameters.of(info), device?.model, device?.version, _kept),
      ],
    ];
  }

  /// "App": the lists, the radio's list of people, the map's tiles and notifications.
  List<Widget> _appParts(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final info = _app.session.selfInfo;
    final room = _app.session.deviceInfo?.maxContacts ?? 0;
    final may = _mayNotify;
    return [
      _Heading(strings.lists),
      _Switch(name: 'auto-channels', title: strings.autoAddChannels, on: _app.autoAddChannels, onTap: _switchAutoChannels),
      _Words(
        _app.autoAddChannels ? strings.autoAddChannelsOn : strings.autoAddChannelsOff,
        key: const Key('auto-channels-what'),
        style: muted,
      ),
      const SizedBox(height: Space.s),
      _Switch(name: 'repeaters-tab', title: strings.showRepeaters, on: _app.showsRepeaters, onTap: _switchRepeatersTab),
      _Words(strings.showRepeatersWhat, key: const Key('repeaters-tab-what'), style: muted),
      if (info != null) ...[
        const SizedBox(height: Space.l),
        _Words(strings.contactsOnRadio(_app.contacts.contacts.length, room), key: const Key('contacts'), style: body),
        const SizedBox(height: Space.s),
        _Words(strings.contactsTidy(tidyFillPercent), style: muted),
      ],
      ..._mapParts(colors),
      if (widget.permissions != null && may != null) ...[
        _Heading(strings.settingsNotifications),
        _Words(
          may ? strings.notificationsOnWhat : strings.notificationsRefused,
          key: Key(may ? 'notifications-on' : 'notifications-refused'),
          style: body,
        ),
        // The phone's page for Stafett, where notifications are allowed or not.
        _Button(strings.openSettings, key: const Key('open-settings'), onTap: widget.permissions!.openAppSettings),
      ],
    ];
  }

  /// "Advanced": the region, the public address, and the lou radio's advanced part.
  List<Widget> _advancedParts(BuildContext context) {
    final colors = StafettColors.of(context);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final info = _app.session.selfInfo;
    // The radio went away while the page was open: nothing here is the radio's now.
    if (info == null) return [const SizedBox(height: Space.s), _LinkLine(state: _linkState(_app.status), todo: linkTodo(_app.status))];
    return [
      const SizedBox(height: Space.s),
      _Words(strings.settingsAdvancedWhat, style: muted),
      ..._regionParts(colors, _app.status),
      ..._keyParts(colors, info.publicKey),
      if (_app.louSettings != null)
        LouSection(
          settings: _app.louSettings!,
          part: LouPart.advanced,
          nameOfKey: (start) {
            for (final person in _app.known) {
              if (LouSettings.keyHex(person.publicKey).startsWith(start)) return person.name;
            }
            return null;
          },
        ),
    ];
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
      _Button(strings.saveName, onTap: _busy || problem != null || same ? null : _saveName),
      _Button(strings.cancel, onTap: _busy ? null : () => setState(() => _naming = false)),
      const SizedBox(height: Space.s),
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

  /// The switch for staying connected, with one sentence on what it means.
  List<Widget> _serviceParts(StafettColors colors) {
    final service = widget.service!;
    return [
      const SizedBox(height: Space.m),
      _Switch(title: strings.stayConnected, on: service.on, onTap: _switchService),
      _Words(
        service.on ? strings.stayConnectedOn : strings.stayConnectedOff,
        key: const Key('service-what'),
        style: StafettType.meta.copyWith(color: colors.inkMuted),
      ),
    ];
  }

  /// The switch for keeping map tiles on the phone, what it means, and "Clear map tiles" while
  /// some are kept. Nothing where the app has no map.
  List<Widget> _mapParts(StafettColors colors) {
    final keep = _mapKeep;
    if (keep == null) return const [];
    return [
      const SizedBox(height: Space.l),
      _Switch(name: 'map-keep', title: strings.mapKeep, on: keep, onTap: _switchMapKeep),
      _Words(
        keep ? strings.mapKeepOn(_app.mapTiles!.cap ~/ 1000000) : strings.mapKeepOff,
        key: const Key('map-keep-what'),
        style: StafettType.meta.copyWith(color: colors.inkMuted),
      ),
      if (_mapBytes > 0) _Button(strings.mapClear((_mapBytes / 1000000).toStringAsFixed(1)), key: const Key('map-clear'), onTap: _clearMapTiles),
    ];
  }

  /// "Use another radio", and after its press the one sentence and the two answers: "Forget this
  /// radio" in the warning colour, and "Keep this radio".
  List<Widget> _forgetParts(StafettColors colors, TextStyle body) {
    final leaving = _leaving;
    if (leaving == null) {
      return [_Button(strings.useAnotherRadio, key: const Key('use-another'), onTap: () => setState(() => _leaving = (_app.radioShown, _nameOf(_app.radioShown), widget.kept?.call(_app.radioShown))))];
    }
    // Under a line and its own name, so that the sentence is not read as what the button over it
    // does.
    return [
      const SizedBox(height: Space.m),
      const Divider(),
      const SizedBox(height: Space.m),
      _Words(
        _app.radios.length > 1 ? strings.useAnotherInsteadOf(leaving.$2) : strings.useAnotherRadio,
        key: const Key('forget-head'),
        style: StafettType.bodyBold.copyWith(color: body.color),
      ),
      const SizedBox(height: Space.xs),
      _Words(strings.forgetWhy, key: const Key('forget-why'), style: body),
      _Button(strings.forgetRadio, key: const Key('forget'), warning: true, onTap: _busy ? null : () => _forget(leaving.$1, leaving.$3)),
      _Button(strings.keepRadio, onTap: _busy ? null : () => setState(() => _leaving = null)),
    ];
  }

  /// "About this radio", the end of "Radio": what somebody who helps asks for, as the radio says it.
  List<Widget> _aboutParts(RadioParameters settings, String? model, String? version, KeptRadio? kept) {
    return [
      _Heading(strings.aboutRadio),
      if (model != null) _Fact(strings.aboutModel, model, valueKey: const Key('about-model')),
      if (version != null) _Fact(strings.aboutFirmware, version, valueKey: const Key('about-firmware')),
      if (_battery != null) _Fact(strings.aboutBattery, '${(_battery! / 1000).toStringAsFixed(2)} V', valueKey: const Key('about-battery')),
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

  /// The region in use, the owner's four choices each with what it gives now, the typed name, and
  /// "Ask the relays now" while the radio's own learning is in use.
  List<Widget> _regionParts(StafettColors colors, AppStatus status) {
    final body = StafettType.body.copyWith(color: colors.ink);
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
      // What can be chosen: one of four, with a ring before each and a dot in the one that holds, in
      // the order of the mock-ups: the app, the radio, none, a name.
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
        pill: _app.scope.automaticScope ?? strings.regionPillNone,
        what: strings.regionAutomaticWhat,
        chosen: owner.isAutomatic,
        onTap: _app.scope.chooseAutomatic,
      ),
      _Choice(
        key: const Key('region-radio'),
        title: strings.regionRadio,
        // The radio's own, when it can learn one and has said it.
        pill: _app.scope.radioOwnScope,
        what: _app.scope.radioCanDecide ? strings.regionRadioWhat : strings.regionRadioCannot,
        chosen: owner.radioDecides,
        unavailable: !_app.scope.radioCanDecide,
        onTap: _app.scope.radioCanDecide ? _app.scope.letRadioDecide : null,
      ),
      _Choice(
        key: const Key('region-none'),
        title: strings.regionNone,
        pill: strings.regionPillNone,
        what: strings.regionNoneWhat,
        chosen: owner.noScope,
        onTap: _app.scope.chooseNoScope,
      ),
      _Choice(
        key: const Key('region-named'),
        title: strings.regionNamed,
        pill: named ?? strings.regionPillTyped,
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
      // Only while the radio's own learning is in use: it is the radio that asks.
      if (_app.scope.radioLearns) ...[
        const SizedBox(height: Space.s),
        _Button(strings.askRadios, key: const Key('ask-radios'), onTap: _askResting ? null : _askRadios),
        if (_askNote != null) ...[
          const SizedBox(height: Space.xs),
          _Words(_askNote!, key: const Key('ask-note'), style: muted),
        ],
      ],
    ];
  }

  /// The radio's public key, as "your radio's public address", and the button that copies it.
  List<Widget> _keyParts(StafettColors colors, List<int> publicKey) {
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    return [
      _Heading(strings.publicKey),
      _Words(strings.publicKeyWhat, style: muted),
      const SizedBox(height: Space.s),
      // Every character as wide as the next, so that none is taken for another.
      _Words(keyInGroups(publicKey), key: const Key('public-key'), style: body.copyWith(fontFamily: StafettType.mono)),
      _Button(strings.copyKey, key: const Key('copy-key'), onTap: () => _copyKey(publicKey)),
      if (_copied) ...[
        const SizedBox(height: Space.xs),
        _Words(strings.keyCopied, key: const Key('key-copied'), style: muted),
      ],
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

/// The card at the top of "Settings", as the profile of a chat app: the round picture with the
/// name's initials, the name, whether the radio is connected and, for a radio that is here, how
/// many relays nearby pass messages on. A link that is off says what to do under it.
class _Card extends StatelessWidget {
  const _Card({required this.name, required this.link, required this.todo, required this.battery, required this.nearby, required this.why});

  /// The radio's name. Empty when none is known: the outline of a person, and words that say so.
  final String name;
  final StatusWords link;
  final String? todo;

  /// How full the radio's battery is, in words. Null when that is not known.
  final String? battery;
  final String? nearby;
  final String? why;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
      child: DecoratedBox(
        key: const Key('profile'),
        decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(Shape.bubble)),
        child: Padding(
          padding: const EdgeInsets.all(Space.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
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
                        const SizedBox(height: Space.xs),
                        _LinkLine(state: link, todo: null, inset: false, style: muted),
                        if (battery != null) Text(battery!, key: const Key('radio-battery'), style: muted),
                      ],
                    ),
                  ),
                ],
              ),
              if (todo != null) ...[
                const SizedBox(height: Space.s),
                Text(todo!, key: const Key('link-todo'), style: StafettType.body.copyWith(color: colors.ink)),
              ],
              if (nearby != null) ...[
                const SizedBox(height: Space.s),
                Text(nearby!, key: const Key('radios-nearby'), style: StafettType.body.copyWith(color: colors.ink)),
              ],
              if (why != null) Text(why!, key: const Key('radios-why'), style: muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// The name on the Radio page, as the profile of a chat app: a round picture with the name's initials on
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

/// The name of a part of a page of Settings, at the size of a screen's title.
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

/// Something to tap that is not the main thing on the screen: an outlined button from margin to
/// margin. Never underlined words: this is an app, not a web page (operator 2026-12-22). A
/// [warning] one, for what cannot be taken back, is drawn in the warning colour.
class _Button extends StatelessWidget {
  const _Button(this.words, {super.key, required this.onTap, this.warning = false});

  final String words;
  final VoidCallback? onTap;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
      child: OutlinedButton(
        onPressed: onTap,
        style: warning
            ? ButtonStyle(
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.disabled) ? colors.inkMuted : colors.warning,
                ),
                side: WidgetStateProperty.resolveWith(
                  (states) => BorderSide(color: states.contains(WidgetState.disabled) ? colors.surface : colors.warning, width: Shape.line),
                ),
              )
            : null,
        child: Text(words, textAlign: TextAlign.center),
      ),
    );
  }
}

/// The link's state in the status line's words and, for a link that is off, what to do. A fault is
/// bold, in the warning colour, with the "not sent" disc before it, as on the status line.
class _LinkLine extends StatelessWidget {
  const _LinkLine({required this.state, required this.todo, this.inset = true, this.style});

  final StatusWords state;
  final String? todo;

  /// At the screen's margin; false inside the card, which has its own.
  final bool inset;

  /// The words of a link that is not at fault; the body's by default.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final todo = this.todo;
    final padding = inset ? const EdgeInsets.fromLTRB(Space.m, 0, Space.l, 0) : EdgeInsets.zero;
    if (!state.isFault) return Padding(padding: padding, child: Text(state.words, key: const Key('link'), style: style ?? body));
    return Padding(
      padding: padding,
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
  const _Choice({
    super.key,
    required this.title,
    required this.what,
    required this.chosen,
    this.pill,
    this.unavailable = false,
    this.onTap,
  });

  final String title;

  /// What the choice gives now, in a pill beside its name: the region, or "none". Null where it is
  /// not known.
  final String? pill;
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
                            child: Wrap(
                              spacing: Space.s,
                              runSpacing: Space.xs,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(title, style: StafettType.bodyBold.copyWith(color: unavailable ? colors.inkMuted : colors.ink)),
                                if (pill != null) _Pill(pill!, key: key is ValueKey<String> ? Key('${(key as ValueKey<String>).value}-pill') : null),
                              ],
                            ),
                          ),
                          if (chosen) ...[
                            const SizedBox(width: Space.s),
                            Text(strings.chosen, style: StafettType.metaBold.copyWith(color: colors.ink)),
                          ],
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

/// What a choice gives now: a short name in a rounded box, in letters of one width.
class _Pill extends StatelessWidget {
  const _Pill(this.words, {super.key});

  final String words;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Space.s + Space.xs / 2, vertical: Space.xs / 2),
      decoration: ShapeDecoration(
        color: colors.surface,
        shape: StadiumBorder(side: BorderSide(color: colors.rule, width: Shape.hairline)),
      ),
      child: Text(
        words,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: StafettType.meta.copyWith(color: colors.ink, fontFamily: StafettType.mono),
      ),
    );
  }
}
