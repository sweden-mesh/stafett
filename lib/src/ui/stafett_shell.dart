import 'dart:async';

import 'package:flutter/material.dart';

import '../app/group_links.dart';
import '../app/app_state.dart';
import '../app/radio_parts.dart';
import '../app/app_update.dart';
import '../app/radio_map.dart';
import '../background/background.dart';
import '../firstrun/kept_radio.dart';
import '../firstrun/nearby_hello.dart';
import '../firstrun/own_radios.dart';
import '../firstrun/start_connect.dart';
import '../link/link.dart';
import '../report/outside.dart';
import '../report/reports.dart';
import '../radio/channel_list.dart';
import '../radio/group_link.dart';
import '../store/chat_store.dart';
import 'screens/join_group_dialog.dart';
import 'screens/chat_screen.dart';
import 'screens/first_run_screen.dart';
import 'screens/my_radio_screen.dart';
import 'screens/own_radios_list.dart';
import 'stafett_app.dart';
import 'widgets/rebuild_on.dart';
import 'widgets/swipe_back.dart';

/// The app with its first run: [StafettApp] on a link that the owner chooses.
///
/// - With no radio chosen, the welcome's "Connect your radio" (or, with chats kept, the status line and
///   the button under it) opens the first run.
/// - With one chosen, its link is opened at the start, tried again while the radio is away, and
///   opened again after a drop when it does not reconnect by itself (see [StartConnect]).
/// - A tap on a message's notification opens that conversation in place of whatever screen is open,
///   so that back goes to the list; a group joined from a link opens the same way.
/// - With one chosen, a tap on the status line opens "Settings", connected or not. From there the
///   first run is opened again: by "Search for radios" while the link is off, with the remembered
///   radio kept, and by "Use another radio", which first disconnects and forgets it.
class StafettShell extends StatefulWidget {
  const StafettShell({
    super.key,
    required this.app,
    required this.own,
    required this.firstRun,
    this.background,
    this.reports,
    this.outside,
    this.links,
    this.updates,
    this.now = DateTime.now,
    this.useInheritedMediaQuery = false,
  });

  final AppState app;
  final OwnRadios own;
  final FirstRun firstRun;

  /// The service and the notifications. Null where there are none: "Settings" then has no switch.
  final Background? background;

  /// The kept report and "Report a problem". Null where there are none.
  final Reports? reports;

  /// The phone's browser, for "See where relays are". Null where there is none.
  final Outside? outside;

  /// The private-group links the phone opens the app with. Null where there are none.
  final GroupLinks? links;

  /// A newer beta: looked for at the start, at most once a day, and every time "Settings" opens.
  /// Null where there is none.
  final Updates? updates;
  final DateTime Function() now;
  final bool useInheritedMediaQuery;

  @override
  State<StafettShell> createState() => _StafettShellState();
}

class _StafettShellState extends State<StafettShell> {
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  final GlobalKey _header = GlobalKey();
  late final StartConnect _starter = StartConnect(widget.app, timer: widget.firstRun.radios.timer);

  /// A transmission, like the setup advert, and behind the same switch.
  late final NearbyHello _hello = NearbyHello(enabled: widget.firstRun.advert.enabled);
  StreamSubscription<ConversationId>? _taps;
  StreamSubscription<void>? _alarmTaps;
  StreamSubscription<AppStatus>? _names;
  StreamSubscription<GroupLink>? _offers;
  StreamSubscription<bool>? _inFront;
  String? _keptName;
  bool _pairing = false;

  @override
  void initState() {
    super.initState();
    // A radio the person disconnected stays so, across a restart, until they tap "Connect".
    if (widget.own.hasRadio && !widget.app.heldByYou) _starter.start();
    _taps = widget.background?.opened.listen(_openChat);
    _alarmTaps = widget.background?.alarmOpened.listen((_) => _openRadio(toAlarm: true));
    _names = widget.app.statuses.listen(_keepName);
    _keepName(widget.app.status);
    _lookForUpdates();
    final links = widget.links;
    if (links != null) {
      _offers = links.offers.listen((_) => _offerGroup());
      // The link the app was started with, once there is a screen to ask on.
      WidgetsBinding.instance.addPostFrameCallback((_) => _offerGroup());
    }
  }

  /// A newer beta is looked for while the app is on the screen: at the start, then every 15 minutes.
  void _lookForUpdates() {
    final updates = widget.updates;
    if (updates == null) return;
    final lifecycle = widget.app.attention.lifecycle;
    if (lifecycle.inFront) updates.start();
    _inFront = lifecycle.changes.listen((inFront) => inFront ? updates.start() : updates.stop());
  }

  @override
  void didUpdateWidget(StafettShell old) {
    super.didUpdateWidget(old);
    if (old.updates == widget.updates) return;
    old.updates?.stop();
    _inFront?.cancel();
    _lookForUpdates();
  }

  @override
  void dispose() {
    _starter.stop();
    _taps?.cancel();
    _alarmTaps?.cancel();
    _names?.cancel();
    _offers?.cancel();
    _inFront?.cancel();
    widget.updates?.stop();
    super.dispose();
  }

  /// The radio's own name is remembered whenever the radio says it, so that "Settings" shows the
  /// person's name, and not the radio's Bluetooth name, while the radio is away.
  void _keepName(AppStatus status) {
    final name = status.radioName;
    if (name == null || name.trim().isEmpty || name == _keptName) return;
    _keptName = name;
    widget.app.store.saveOwnName(name);
  }

  /// The conversation of a tapped notification, unless it is the one on the screen or is gone.
  Future<void> _openChat(ConversationId id) async {
    final kept = await widget.app.store.conversation(id);
    if (kept == null || !mounted || widget.app.attention.onScreen == id) return;
    _navigator.currentState?.pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) => SwipeBack(child: ChatScreen(app: widget.app, id: id, title: kept.title, now: widget.now)),
      ),
      (route) => route.isFirst,
    );
  }

  /// Asks whether to join the private group of a link, and opens its chat when it was joined.
  Future<void> _offerGroup() async {
    final group = widget.links?.takeWaiting();
    final navigator = _navigator.currentState;
    if (group == null || navigator == null || !mounted) return;
    final slot = await showDialog<ChannelSlot>(
      context: navigator.context,
      builder: (_) => JoinGroupDialog(app: widget.app, group: group),
    );
    if (slot == null || !mounted) return;
    final id = ConversationId.channel(slot);
    await widget.app.store.keepConversation(id, title: slot.name);
    if (!mounted) return;
    navigator.pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) => SwipeBack(child: ChatScreen(app: widget.app, id: id, title: slot.name, now: widget.now)),
      ),
      (route) => route.isFirst,
    );
  }

  /// [instead]: the radio the found one takes the place of. Without it, it is one more, or the first.
  Future<void> _pair({OwnRadio? instead}) async {
    if (_pairing) return;
    _pairing = true;
    _starter.stop();
    final before = _remembered;
    await _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => FirstRunScreen(app: widget.app, own: widget.own, firstRun: widget.firstRun, instead: instead),
      ),
    );
    _pairing = false;
    if (!mounted) return;
    setState(() {});
    // Left in the middle of a change of radio there is none behind the link just now, but one is remembered.
    final some = widget.own.hasRadio || widget.own.all.any((radio) => radio.kept != null);
    if (some && !widget.app.heldByYou) {
      // Of several radios, one that waits for its "Connect" goes on waiting: this was about another.
      _starter.start(asked: before < 2);
      // But a permission that was given here is for all of them.
      for (final radio in widget.own.all) {
        if (radio.link.fault == LinkFault.permissionMissing) widget.app.reconnect(radio.parts);
      }
    }
    // One more was added: the list says which one is used, and what the others see.
    // Not over a chat a notification opened in the place of the setup.
    var onChats = false;
    _navigator.currentState?.popUntil((route) {
      onChats = route.isFirst;
      return true;
    });
    if (onChats && before > 0 && _remembered > before) _openRadios();
  }

  int get _remembered => widget.own.all.where((radio) => radio.kept != null).length;

  /// The list of the owner's radios, under the header.
  void _openRadios() {
    final navigator = _navigator.currentState;
    if (navigator == null || !navigator.mounted) return;
    final header = _header.currentContext?.findRenderObject() as RenderBox?;
    final foot = header == null || !header.hasSize ? 0.0 : header.localToGlobal(Offset(0, header.size.height)).dy;
    final above = MediaQuery.paddingOf(navigator.context).top;
    OwnRadiosList.show(
      navigator.overlay!.context,
      (_) => OwnRadiosList(
        app: widget.app,
        own: widget.own,
        under: foot > above ? foot - above : 0,
        onAdd: _searchFromRadio,
        onSetUp: (radio) => _searchFromRadio(instead: radio),
        onRemove: _remove,
        onConnectAll: _connect,
      ),
    );
  }

  /// [radio] is let go of from the list: the others go on as they are.
  Future<void> _remove(OwnRadio radio) async {
    await widget.own.letGo(radio);
    if (mounted) await _keepShownName();
  }

  /// The name "Settings" shows while no radio is there: not that of one that was let go of.
  Future<void> _keepShownName() async {
    _keptName = widget.own.hasRadio ? widget.app.status.radioName : null;
    // A name that cannot be written keeps nobody here.
    await widget.app.store.saveOwnName(_keptName).catchError((Object _) {});
  }

  /// Settings, over the list: from the list itself, or in place of what was over it, from a
  /// notification. [toUpdate] scrolled down to the newer beta, [toAlarm] with its page "Radio" open.
  void _openRadio({bool toUpdate = false, bool toAlarm = false}) {
    _navigator.currentState?.pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) => MyRadioScreen(
          app: widget.app,
          countryCode: widget.firstRun.countryCode,
          service: widget.background?.service,
          permissions: widget.firstRun.permissions,
          onSearch: () => _searchFromRadio(instead: widget.own.shown),
          onUseAnother: _useAnother,
          onAdd: _searchFromRadio,
          kept: (radio) => widget.own.of(radio)?.kept,
          onDisconnect: _disconnect,
          onConnect: _connect,
          outside: widget.outside,
          updates: widget.updates,
          hello: _hello,
          toUpdate: toUpdate,
          toAlarm: toAlarm,
        ),
      ),
      (route) => route.isFirst,
    );
  }

  /// "Settings" closes and the pairing opens in its place.
  void _searchFromRadio({OwnRadio? instead}) {
    // Opened from the list already, while the radio was let go of.
    if (_pairing) return;
    // Not one step: the page can have been left while a radio was let go of.
    _navigator.currentState?.popUntil((route) => route.isFirst);
    _pair(instead: instead);
  }

  /// "Disconnect": the tries from here end first, then the link closes, which ends its own.
  Future<void> _disconnect() async {
    _starter.stop();
    await widget.app.disconnect();
  }

  /// "Connect": the same tries as at the start, which end the hold with their first connect.
  Future<void> _connect() async {
    _starter.start();
  }

  /// [radio] is let go of, the others stay, and the pairing opens. When the phone cannot save that, nothing has
  /// changed.
  Future<void> _useAnother(RadioParts radio) async {
    final place = widget.own.of(radio);
    _starter.stop();
    try {
      if (place != null) await widget.own.letGo(place);
    } catch (_) {
      if (!widget.app.heldByYou) _starter.start();
      rethrow;
    }
    await _keepShownName();
    _searchFromRadio();
  }

  @override
  Widget build(BuildContext context) {
    return RebuildOn(
      streams: [widget.own.choices, widget.app.link.states],
      builder: (context) => StafettApp(
        app: widget.app,
        hasRadio: widget.own.hasRadio,
        onPairRadio: _pair,
        onOpenRadio: _openRadio,
        onOpenRadios: widget.own.all.length > 1 ? _openRadios : null,
        headerKey: _header,
        hello: _hello,
        reports: widget.reports,
        outside: widget.outside,
        // The country is the one the first run goes by, and the language is the phone's first.
        mapLink: radioMapLink(
          widget.firstRun.countryCode,
          languageCode: WidgetsBinding.instance.platformDispatcher.locale.languageCode,
        ),
        updates: widget.updates,
        onOpenUpdate: () => _openRadio(toUpdate: true),
        navigatorKey: _navigator,
        now: widget.now,
        useInheritedMediaQuery: widget.useInheritedMediaQuery,
      ),
    );
  }
}
