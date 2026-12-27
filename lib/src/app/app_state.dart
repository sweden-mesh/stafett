import 'alarm_sender.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;


import '../background/message_notices.dart';
import '../../connector/meshcore_protocol.dart';
import '../background/app_lifecycle.dart';
import '../link/ble_link.dart' show BleLink;
import '../link/link.dart';
import '../link/main_radio.dart';
import '../radio/channel_list.dart';
import '../radio/contact.dart';
import '../radio/contact_book.dart';
import '../radio/device_info.dart';
import '../radio/inbox.dart';
import '../radio/incoming_message.dart';
import '../radio/lou_radio.dart';
import 'alarm.dart';
import 'lou_settings.dart';
import '../radio/outbox.dart';
import '../radio/radio_exception.dart';
import '../radio/radio_session.dart';
import '../scope/scope_controller.dart';
import '../scope/scope_engine.dart';
import '../store/chat_store.dart';
import '../store/kept_group_regions.dart';
import '../store/kept_owner_scope.dart';
import '../store/kept_region.dart';
import '../store/kept_scope_debts.dart';
import '../store/kept_votes.dart';
import 'contact_tidier.dart';
import 'heard_ways.dart' show HeardWay;
import 'radio_parts.dart';
import 'kept_contacts.dart';
import 'name_history.dart';
import 'repeater_control.dart';
import 'repeaters_heard.dart';
import 'map_tiles.dart';
import 'national_guidelines.dart';
import 'own_messages.dart';
import 'group_keys.dart';
import 'secrets.dart';

/// What the status line shows, at one moment.
class AppStatus {
  const AppStatus({
    required this.link,
    required this.fault,
    required this.radioName,
    required this.scope,
    this.repeatersHeard = 0,
    this.heldByYou = false,
    this.groupsWithoutRoom = const [],
    this.noRoomOn,
    this.radiosHere = 1,
  });

  final LinkState link;

  /// Why the link went off by itself. Null while it is not off, or was closed on purpose.
  final LinkFault? fault;

  /// The radio's name. Null while the radio has not answered the start.
  final String? radioName;

  /// The scope in use and where it came from.
  final ScopeChoice scope;

  /// The repeaters this radio heard itself in the last 30 minutes. See [RepeatersHeard] for what
  /// counts as hearing one.
  final int repeatersHeard;

  /// The person disconnected the radio in "Settings", and has not connected it again: nothing tries
  /// to reconnect. See [AppState.disconnect].
  final bool heldByYou;

  /// See [AppState.groupsWithoutRoom].
  final List<String> groupsWithoutRoom;

  /// See [AppState.noRoomOn].
  final String? noRoomOn;

  /// How many of the owner's radios are connected and started, when any is: 1 with one radio.
  final int radiosHere;

  /// The link is up and the radio answered the start.
  bool get isStarted => radioName != null;

  @override
  bool operator ==(Object other) =>
      other is AppStatus &&
      other.link == link &&
      other.fault == fault &&
      other.radioName == radioName &&
      other.scope == scope &&
      other.repeatersHeard == repeatersHeard &&
      other.heldByYou == heldByYou &&
      other.radiosHere == radiosHere &&
      other.noRoomOn == noRoomOn &&
      other.groupsWithoutRoom.join('\n') == groupsWithoutRoom.join('\n');

  @override
  int get hashCode => Object.hash(link, fault, radioName, scope, repeatersHeard, heldByYou, radiosHere, noRoomOn, Object.hashAll(groupsWithoutRoom));

  @override
  String toString() => 'AppStatus(${link.name}, ${radioName ?? 'not started'}, $scope)';
}

/// An incoming message that was stored: one the store dropped as a duplicate is none.
class Arrival {
  const Arrival(this.conversation, this.title, this.senderName, this.text);

  final ConversationId conversation;

  /// The conversation's name.
  final String title;

  /// Who wrote a channel message. Null for a direct message, and for a text that carried no name.
  final String? senderName;
  final String text;

  @override
  String toString() => 'Arrival($conversation, $title, ${senderName ?? '-'}: $text)';
}

/// The one object the screens read: a radio session with everything built on it, and the store,
/// connected to each other. No Flutter in it.
///
/// The rules:
/// - [open] settles the messages the last run left unfinished and gives the scope controller the
///   owner's saved choice, both before anything can be sent to the radio;
/// - whenever the link is connected and the session is not started, the session is started. After
///   every start the contacts and the channels are read. The inbox fetches the waiting messages by
///   itself;
/// - every incoming message goes to the store, one at a time and in the order the radio gave them,
///   and not before the lists of that start are read:
///   - a channel message goes to the conversation of the channel in its slot. A slot that is not
///     known, or is empty, makes the channels be read once more; if it is still not known the
///     message is counted in [unplaced] and not kept, as there is no telling which channel it is;
///   - a direct message carries the first 6 bytes of its sender's key. It goes to the conversation
///     of the contact whose key starts with them; with no such contact the contacts are read once
///     more. The radio only takes direct messages from its contacts, so a sender that is still not
///     there was dropped by the radio after the message came: the message is kept in a conversation
///     known by those 6 bytes, with them as its title;
/// - whenever the contacts change, each such conversation whose sender is a contact again is merged
///   into that contact's conversation;
/// - after the contacts were read at a start, and when the radio says its contact list is full
///   (push 0x90), the [tidier] makes one pass. It waits until the radio's waiting messages are
///   fetched and stored, so that nobody is taken away whose message is on its way in;
/// - [sendChannel] and [sendDirect] give the message to the outbox, store it in its conversation
///   and store every later report of the outbox for it. A message sent on the outbox directly is
///   not stored;
/// - whenever the contacts or the channels change, every conversation whose contact or channel has
///   another name than its title gets that name as its title. A name that is empty changes nothing;
/// - the contacts of every radio are kept on the phone ([KeptContacts]), and the lists and names on the
///   screens are of all of them ([known]). With several, those the owner has a chat with are given to each
///   radio, and anyone else when they are written to;
/// - whenever the contacts change, [names] keeps each name a contact's key has not had before;
/// - while [autoAddChannels] is on, as it is at first, every channel the radio has in a slot is kept
///   as a conversation: when it is switched on and whenever the channels are read, at every connect
///   too. Switched off, nothing is taken away (NEWCOMER-APP-40, NEWCOMER-APP-47);
/// - whenever the channels change, the radio's groups become [radioGroups], kept across restarts
///   (NEWCOMER-APP-44);
/// - the phone keeps the groups and copies them to every radio it connects to (NEWCOMER-APP-55): at
///   every start, once the channels are read and before a waiting message is placed, every group the
///   phone keeps that anyone can join by its name ([copiesGroup]) and that is not archived is put in
///   a free slot of a radio that lacks it, the group with the latest message first. A used slot is
///   never written over: the groups that find no free slot are [groupsWithoutRoom], part of
///   [status]. A private group needs its secret, which the phone never keeps: it stays on its
///   radio, and is listed only while that radio's groups are [radioGroups];
/// - a group deleted in Stafett ([forgetGroup]) leaves the radio connected at once and every other
///   radio at its next start, until the phone keeps it again (it is added again; of its messages only
///   those of the alarm group bring it back); its freed slot takes a group that had no room. Until then auto-add does not
///   bring it back;
/// - a person is a favourite ([isFavourite]) when the radio's contact has the favourite bit, or when
///   the phone keeps them as one. [setFavourite] writes the bit on the radio when the person is among
///   its contacts, and keeps the favourite on the phone only when they are not or the radio fails.
///   With several radios the phone's own marks are the ones that count: those of each radio are taken in
///   the first time it is met, and after that every radio is set to the phone's.
///   People shows the favourites or everyone ([showsFavourites]) (NEWCOMER-APP-49);
/// - the Repeaters tab is off until it is switched on ([showsRepeaters]). Before any choice, the first
///   time the contacts list a repeater or a room, the phone looks for a password it remembers for one:
///   with one the tab is on, else off, and that is kept as if chosen (NEWCOMER-APP-51);
/// - every frame the radio pushes is shown to [RepeatersHeard]. The count is part of [status], and
///   it is said again when a repeater leaves the 30 minutes without anything being heard;
/// - [status] is said again on [statuses] whenever it changes;
/// - every incoming message that was stored is said on [arrivals], after it is in the store;
/// - [attention] knows which conversation is on the screen. It is asked by whoever treats a
///   message there as read;
/// - a radio that fails is not an error here: what failed is tried again at the next start. What
///   else goes wrong while storing goes to [errors], and the next message is still handled.
class AppState {
  AppState._(
    this._first,
    this._build,
    this.store,
    DateTime Function() now,
    this._newTimer,
    AppLifecycle lifecycle,
    this.secrets,
    this._elapsed,
  ) : _main = _first,
      attention = Attention(lifecycle),
      _repeaters = RepeatersHeard(now: now);

  /// Builds everything on [link], which may be off: [connect] opens it. [now] is the phone's clock
  /// and [newTimer] makes every timer, so a test waits for nothing. [countryCode] is the phone's
  /// country, for the scope. [lifecycle] says whether the app is in front; without one it always is.
  static Future<AppState> open(
    Link link,
    ChatStore store, {
    DateTime Function() now = DateTime.now,
    Duration Function()? elapsed,
    Timer Function(Duration, void Function()) newTimer = Timer.new,
    Duration timeout = RadioSession.defaultTimeout,
    String? countryCode,
    AppLifecycle lifecycle = const AlwaysInFront(),
    Secrets? secrets,
  }) async {
    RadioParts build(Link link, String name) =>
        RadioParts(link, name: name, now: now, newTimer: newTimer, timeout: timeout, countryCode: countryCode)
          ..scope.inFront = lifecycle.inFront;
    final main = build(link, '');
    final app = AppState._(
      main,
      build,
      store,
      now,
      newTimer,
      lifecycle,
      secrets ?? MemorySecrets(),
      elapsed ?? _stopwatch(),
    );
    app.names = await NameHistory.load(store, now: now);
    app._own = await OwnMessages.load(store);
    app._kept = await KeptContacts.load(store);
    app._held = await store.setting(heldKey) != null;
    app._autoChannels = await store.setting(autoChannelsKey) != 'off';
    final favourites = await store.setting(favouritesKey);
    app._favourites = {for (final id in (favourites ?? '').split(' ')) if (id.isNotEmpty) ConversationId.parse(id)};
    app._markedFrom = {...((await store.setting(markedFromKey)) ?? '').split(' ').where((key) => key.isNotEmpty)};
    app._leftBehind = {...((await store.setting(leftBehindKey)) ?? '').split(' ').where((key) => key.isNotEmpty)};
    app._peopleView = await store.setting(peopleViewKey);
    app._repeatersTab = await store.setting(repeatersTabKey);
    final groups = await store.setting(radioGroupsKey);
    app._radioGroups = groups == null ? null : {for (final id in groups.split(' ')) if (id.isNotEmpty) ConversationId.parse(id)};
    final deleted = await store.setting(deletedGroupsKey);
    app._deletedGroups = {for (final id in (deleted ?? '').split(' ')) if (id.isNotEmpty) ConversationId.parse(id)};
    app._groupKeys = await GroupKeys.load(store, app.secrets);
    // Those of chats whose deletion was cut off.
    unawaited(app._tidyKeys());
    app._last = app.status;
    app._listening[main] = app._follows(main);
    app._subscriptions = [
      lifecycle.changes.listen((inFront) {
        for (final radio in app._radios) {
          radio.scope.inFront = inFront;
        }
      }),
    ];
    await store.settleOutgoing();
    app._ownerScope = await KeptOwnerScope.attach(store, main.scope);
    await KeptScopeDebts.attach(store, main.scope);
    app.groupRegions = await KeptGroupRegions.load(store);
    await app._keepScope(main);
    app._listening[main]!.add(link.states.listen((state) => app._onLink(main, state)));
    app._tell();
    if (link.state == LinkState.connected) await app._startSession(main);
    return app;
  }

  final ChatStore store;

  /// The radio whose link `StartConnect` opens: the one the app was opened on, wherever it is in the
  /// owner's order, so that a new order touches no link. When it is let go of, the first of those left.
  RadioParts _first;

  /// The radio that sends, and the one the screens speak of ([mainRadio]). While none is connected it is
  /// the one that was it last.
  RadioParts _main;

  /// Every radio the app holds, in the owner's order.
  late final List<RadioParts> _radios = [_first];

  /// The same, for whoever shows them.
  List<RadioParts> get radios => List.unmodifiable(_radios);

  /// The one that sends now.
  RadioParts get radioInUse => _main;

  /// How many radios were ever added: no two get the same name while the app runs.
  int _added = 0;

  /// What the app listens to on each radio.
  final Map<RadioParts, List<StreamSubscription<Object?>>> _listening = {};

  /// When each started radio did, by [_elapsed]: a clock nobody can set.
  final Map<String, Duration> _since = {};
  final Duration Function() _elapsed;
  Timer? _chooseAgain;

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// Looks at which radio is to send, and again when one that came back has been there long enough. True
  /// when it became another one. What was given to a radio stays with it: only what is asked for from now on
  /// goes through the new one.
  bool _choose() {
    if (_disposed) return false;
    _chooseAgain?.cancel();
    _chooseAgain = null;
    final now = _elapsed();
    final (main: next, :askAgain) = mainRadio(
      order: [for (final radio in _radios) radio.name],
      connectedSince: _since,
      now: now,
      current: _main.name,
    );
    if (askAgain != null) _chooseAgain = _newTimer(askAgain - now, _choose);
    // One that was let go of is replaced whatever else goes on, also by a radio that is away.
    final gone = !_radios.contains(_main);
    final main = next ?? (gone ? _radios.first.name : null);
    if (main == null || main == _main.name || !gone && (alarmStays || _lettingGo)) return false;
    final (region, at) = _main.scope.learnedRegion;
    _main = _radios.firstWhere((radio) => radio.name == main);
    if (region != null && at != null) _main.scope.learnedByAnother(region, at);
    _known = null;
    // The new one's names, groups and region are the ones to go by.
    for (final work in [_retitle, _followNames, _firstRepeatersTab]) {
      _inTurn(work);
    }
    _regions[_main]?.takeOver();
    _contactsChanged.add(null);
    _channelsChanged.add(null);
    // Said also when the two radios have the same name and state.
    _last = null;
    _takeOver();
    return true;
  }

  /// An alarm that is not over stays with the radio that has it as long as that one is there: the one that
  /// comes back may not be able to send alarms, and could then not send the all-clear either. When the radio
  /// goes, the alarm is tried through the next one like everything else.
  bool get alarmStays => _since.containsKey(_main.name) && (_louSettings?.has('sos') ?? false) && alarm.unfinished;

  final StreamController<void> _contactsChanged = StreamController<void>.broadcast();
  final StreamController<void> _channelsChanged = StreamController<void>.broadcast();

  /// [contacts] changed, or became another radio's. For whoever listens for longer than a moment: the
  /// book's own [ContactBook.changed] is one radio's.
  Stream<void> get contactsChanged => _contactsChanged.stream;

  /// The same for [channels].
  Stream<void> get channelsChanged => _channelsChanged.stream;
  final RadioParts Function(Link link, String name) _build;

  /// Holds one more radio, on [link]: what it hands over comes into the same store, each message once,
  /// whether the main radio is there or not. It comes last in the order: it sends while none before it
  /// is there ([mainRadio]), and is then given the groups the phone copies. It has the owner's region from
  /// the start. The link is opened by whoever gave it, or with [waits] by the next "Connect", which is also
  /// what the app's start asks for. It is closed by them, before [dispose], or by [removeRadio].
  Future<RadioParts> addRadio(Link link, {bool waits = false}) async {
    final radio = _build(link, 'radio-${++_added + 1}');
    _radios.add(radio);
    _onlyOne = false;
    if (waits) _closed.add(radio);
    _listening[radio] = _follows(radio);
    // Before the start, so that the first region it is given is the owner's.
    if (_added == 1) _subscriptions.add(alarm.changed.listen((_) => _choose()));
    // From now on those another radio is kept to hold are among them.
    _knownChanged();
    _ownerScope.follow(radio.scope);
    radio.scope.sharesDebtsWith(_first.scope);
    await _keepScope(radio);
    if (_disposed) return radio;
    _listening[radio]!.add(link.states.listen((state) => _onLink(radio, state)));
    if (link.state == LinkState.connected) _startSession(radio);
    return radio;
  }

  /// Before the link of [radio] is closed for another: what it has begun to hand over is stored, while it can still
  /// say who and which group it is from. A radio that has stopped answering is not waited for longer than two
  /// questions may take.
  Future<void> handOver(RadioParts radio) async {
    if (radio.link.state != LinkState.connected) return;
    await radio.inbox.finish();
    final enough = Completer<void>();
    final timer = radio.session.newTimer(radio.session.timeout, enough.complete);
    await Future.any([radio.work, enough.future]);
    timer.cancel();
  }

  /// Lets go of [radio], one of several. The others keep their links and what they are doing. When it was the
  /// one in use, the next takes over at once, also one that is away. What it has handed over is put in the store
  /// first, while it can still say who and which group it is from; then its link is closed and it is forgotten.
  /// A message it had not heard back about is not confirmed. What it knew stays kept until
  /// [forgetContactsOf]. Nothing that goes wrong with it is thrown: it is gone all the same.
  Future<void> removeRadio(RadioParts radio) async {
    if (_radios.length == 1 || !_radios.remove(radio)) throw StateError('not one of several radios');
    _since.remove(radio.name);
    final wasFirst = identical(radio, _first);
    if (wasFirst) _first = _radios.first;
    _choose();
    // Now, not when the old one is gone: its link can take seconds to close, and the next one has no tries.
    if (wasFirst) _firstChanged.add(null);
    await handOver(radio);
    await _butSay(radio.link.close);
    // What it was doing for the store ends now that nothing answers.
    Future<void> before;
    do {
      before = radio.work;
      await Future.wait([before, radio.sharing, radio.grouping]);
    } while (!identical(before, radio.work));
    for (final subscription in _listening.remove(radio) ?? const <StreamSubscription<Object?>>[]) {
      await subscription.cancel();
    }
    _tidiers.remove(radio);
    _remotes.remove(radio);
    await _ownerScope.leave(radio.scope);
    await _regions.remove(radio)?.dispose();
    await _votes.remove(radio)?.dispose();
    await radio.dispose();
    // Closed meanwhile, the app settles its messages at its next start.
    if (_disposed) return;
    await _butSay(() => store.settleOutgoing(outbox: radio.name));
    if (_disposed) return;
    _knownChanged();
    _tell();
    if (_radios.length == 1) onlyOneLeft();
  }

  /// Does [work], and says what goes wrong on [errors].
  Future<void> _butSay(Future<void> Function() work) async {
    try {
      await work();
    } catch (error) {
      if (!_errors.isClosed) _errors.add(error);
    }
  }

  /// The radio with the public key [key] is no longer one of the owner's: it holds nobody. Those the owner has a
  /// chat with stay kept, and are given to the next radio that is there ([_leftBehind]). Throws when the phone
  /// cannot save it.
  Future<void> forgetContactsOf(String key) {
    final done = Completer<void>();
    _inTurn(() => _forgetContactsOf(key).then(done.complete, onError: done.completeError));
    return done.future;
  }

  Future<void> _forgetContactsOf(String key) async {
    final chats = {for (final chat in await store.conversations()) chat.id.value};
    final left = {for (final one in _kept.onlyOn(key)) if (chats.contains('d:$one')) one};
    // First, so that nobody is lost when the app is closed between the two.
    await _leaveBehind((now) => {...now, ...left});
    await _keepContacts(key, const []);
    _share();
  }

  /// The setting with those only a radio that was let go of knew, by public key: the owner has a chat with them, and
  /// no other radio was given them yet. Not everyone no radio holds: the owner can have taken one off the radio.
  static const String leftBehindKey = 'people.left';
  Set<String> _leftBehind = {};

  Future<void> _leaving = Future<void>.value();

  /// Sets [_leftBehind] to what [change] makes of it. One at a time: a radio is given some while another is let go of.
  Future<void> _leaveBehind(Set<String> Function(Set<String> now) change) {
    final done = _leaving.then((_) async {
      final keys = change(_leftBehind);
      if (keys.length == _leftBehind.length && keys.containsAll(_leftBehind)) return;
      await store.putSetting(leftBehindKey, keys.isEmpty ? null : keys.join(' '));
      _leftBehind = keys;
    });
    _leaving = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  /// Gives the radios the owner's order: every one of [radios], the first choice first. It counts at once,
  /// and no link is touched.
  void orderRadios(List<RadioParts> order) {
    if (order.length != _radios.length || !order.toSet().containsAll(_radios)) {
      throw ArgumentError.value(order, 'order', 'not every radio once');
    }
    _radios.setAll(0, [...order]);
    _choose();
    _tell();
  }

  /// [link] became another radio's, or that radio's tries are to be made by whoever makes those of [link].
  Stream<void> get firstChanged => _firstChanged.stream;
  final StreamController<void> _firstChanged = StreamController<void>.broadcast();

  late final OwnMessages _own;
  late final KeptContacts _kept;

  /// Everything the app does when [radio] says something. What is about the one radio the screens speak
  /// of is done for [_main] alone.
  List<StreamSubscription<Object?>> _follows(RadioParts radio) {
    radio.outbox.holds = _holds(radio);
    void Function(Object?) ifMain(void Function() then) => (_) {
      if (identical(radio, _main)) then();
    };
    return [
      radio.session.starts.listen((_) => _onStart(radio)),
      ..._storeFrom(radio),
      radio.contacts.changed.listen((_) {
        final from = RadioParts.keyText(radio.contacts.readFrom), held = radio.contacts.contacts;
        // Nothing is said of a list not read yet, or read from the radio that was on this link before. One
        // that has not answered its start could be another: its list is read again when it has.
        if (from == null || from != radio.key) return;
        _inTurn(() => _keepContacts(from, held), radio);
      }),
      radio.contacts.changed.listen(ifMain(() {
        _known = null;
        for (final work in [_retitle, _followNames, _firstRepeatersTab]) {
          _inTurn(work);
        }
        _contactsChanged.add(null);
      })),
      radio.channels.changed.listen((_) {
        if (identical(radio, _main)) _inTurn(_retitle);
        _inTurn(() => _keepChannels(radio), radio);
        _inTurn(_followGroups, radio);
        _inTurn(() async => _shareNews(radio), radio);
        if (identical(radio, _main)) _channelsChanged.add(null);
      }),
      radio.scope.choices.listen(ifMain(_tell)),
      radio.scope.firstReads.listen((_) => _scopesRead.add(null)),
      radio.scope.choices.listen((_) => _scopesRead.add(null)),
      radio.scope.announcements.listen((announcement) {
        for (final other in _radios) {
          if (!identical(other, radio)) other.scope.heardByAnother(announcement);
        }
      }),
      radio.session.pushes.listen((frame) {
        if (frame[0] == pushCodeContactsFull && identical(radio, _main)) _tidy(radio);
        if (_repeaters.take(frame)) _heardRepeater();
      }),
    ];
  }

  Future<void> _followNames() => names.follow(known);

  /// Everyone the owner's radios know: the contacts of the radio in use, and after them those that only
  /// another one holds. What the screens list and take names from. With one radio, its [contacts].
  List<Contact> get known => _radios.length == 1 ? contacts.contacts : _known ??= _kept.withThoseOf(contacts.contacts);
  List<Contact>? _known;

  /// The people among [known].
  List<Contact> get knownPeople => List.unmodifiable(known.where((contact) => contact.type == ContactType.chat));

  /// Keeps what the radio with the key [radio] holds.
  Future<void> _keepContacts(String radio, List<Contact> held) async {
    if (await _kept.follow(radio, held) && _radios.length > 1) _knownChanged();
  }

  /// What gives [radio] a contact only another one holds, just before it is needed. With one radio nothing
  /// is given: it holds everyone the app knows.
  Future<void> Function(Contact) _holds(RadioParts radio) =>
      (contact) async => _radios.length == 1 ? null : await _give(radio, contact);

  Future<void> _give(RadioParts radio, Contact contact) =>
      radio.contacts.give(contact, favourite: _favourites.contains(ConversationId.contact(contact)));

  /// Everyone the owner has a chat with is given to every radio that lacks them, the latest chat first: a
  /// radio reads only messages from those it holds. The others, and repeaters, are given when they are
  /// written to ([_holds]): a radio's own list is not filled with another's. It ends at a radio that is
  /// full or does not answer, and is tried again when something changed.
  void _share() {
    if (_radios.length == 1 && _leftBehind.isEmpty) return;
    for (final radio in _radios) {
      if (radio.shareAsked || !radio.session.isStarted) continue;
      radio.shareAsked = true;
      radio.sharing = radio.sharing.then((_) => _shareWith(radio)).catchError((Object error) {
        if (error is! RadioException && !_errors.isClosed) _errors.add(error);
      });
    }
  }

  Future<void> _shareWith(RadioParts radio) async {
    await radio.lists;
    radio.shareAsked = false;
    if (_disposed) return;
    // Before the giving, which ends at a full radio.
    if (radio.contacts.isCurrent) await _markFavourites(radio);
    final chats = await store.conversations();
    final everyone = {
      for (final key in _leftBehind) ConversationId.parse('d:$key'): ?_kept.of(key),
      for (final contact in known) ConversationId.contact(contact): contact,
    };
    final has = {for (final contact in radio.contacts.contacts) ConversationId.contact(contact)};
    // Off the note one by one, when this radio holds them: the pass can end halfway, and the owner may then take
    // somebody off the radio.
    Future<void> isHeld(ConversationId id) async {
      final key = id.value.substring(2), book = radio.contacts;
      // By its list now: another radio can have come behind the link since the pass began.
      if (!_leftBehind.contains(key) || !book.isCurrent || !book.contacts.any((held) => ConversationId.contact(held) == id)) return;
      // A full phone does not keep the others from being given.
      await _butSay(() => _leaveBehind((now) => {...now}..remove(key)));
    }

    Future<bool> isChat(ConversationId id) async => (await store.conversations()).any((chat) => chat.id == id);
    for (final chat in chats) {
      final contact = everyone[chat.id];
      if (contact == null) continue;
      if (!has.contains(chat.id) && !_isRadio(radio, chat.id)) {
        // Deleted while another one was given.
        if (!await isChat(chat.id)) continue;
        if (_disposed) return;
        await _give(radio, contact);
      }
      await isHeld(chat.id);
    }
    if (_leftBehind.isEmpty) return;
    final now = {for (final chat in await store.conversations()) chat.id.value};
    await _leaveBehind((left) => {for (final key in left) if (now.contains('d:$key')) key});
  }

  /// The name of the one of several radios that [message] went through or came to, when that radio is away: an answer
  /// goes to the same one, and waits for it. Null otherwise.
  String? awayRadioOf(StoredMessage message) {
    if (_radios.length == 1 || message.radio == null) return null;
    // The same radio can be two of them, one over Bluetooth and one on a cable.
    final same = _radios.where((radio) => radio.lastKnown?.key == message.radio);
    return same.any((radio) => radio.session.isStarted) ? null : same.firstOrNull?.lastKnown?.name;
  }

  /// Whether [id] is the radio in use itself: another of the owner's radios can have it as a contact.
  bool isOwnRadio(ConversationId id) => _radios.length > 1 && _isRadio(_main, id);

  static bool _isRadio(RadioParts radio, ConversationId id) {
    final key = radio.session.selfInfo?.publicKey;
    return key != null && ConversationId.contactKey(key) == id;
  }

  void _knownChanged() {
    _known = null;
    _share();
    _inTurn(_retitle);
    _inTurn(_followNames);
    if (!_contactsChanged.isClosed) _contactsChanged.add(null);
  }

  /// Gives [radio] the region the app learned and the votes it heard, and each group's own. Only the
  /// radio in use saves its own from then on.
  Future<void> _keepScope(RadioParts radio) async {
    bool saves() => identical(radio, _main);
    final region = await KeptRegion.attach(store, radio.scope, saves: saves);
    if (_disposed) return region.dispose();
    if (!_radios.contains(radio)) return region.dispose();
    _regions[radio] = region;
    final votes = await KeptVotes.attach(store, radio.scope, saves: saves);
    if (_disposed) return votes.dispose();
    if (!_radios.contains(radio)) return votes.dispose();
    _votes[radio] = votes;
    radio.scope.regionsOfGroups((channel) => groupRegions.of(ConversationId.channel(channel)).inUse(channel.name));
  }

  /// Everything that brings what [radio] hears and sends into the store.
  List<StreamSubscription<Object?>> _storeFrom(RadioParts radio) {
    radio.channels.given = _given;
    return [
      radio.inbox.messages.listen((message) {
        final seen = message is ChannelMessage ? radio.channels.seen(message.channelIndex, from: message.radio) : null;
        _inTurn(() => _place(radio, message, RadioParts.keyText(message.radio), seen), radio);
      }),
      // The key is read when the news comes: its turn at the store can be after the link is gone.
      radio.outbox.updates.listen((message) {
        final key = radio.key, name = radio.session.selfInfo?.name, where = radio.sent[message.id];
        if (message.isChannel && where != null && key != null && name != null) {
          if (_own.sent(where.$1, message.senderTime, message.text, radio: key, name: name)) _inTurn(_own.keepNames, radio);
        }
        _inTurn(() => _follow(radio, message, key), radio);
      }),
      radio.contacts.changed.listen((_) => _inTurn(() => _mergeKnown(), radio)),
      radio.channels.changed.listen((_) => _inTurn(() => _placeWaiting(radio), radio)),
      radio.session.pushes.listen(radio.ways.take),
    ];
  }

  /// The link of the one radio whose tries are made from outside the app (`StartConnect`), whichever is in
  /// use. The app itself makes those of the others.
  Link get link => _first.link;
  RadioSession get session => _main.session;
  ContactBook get contacts => _main.contacts;
  ChannelList get channels => _main.channels;
  Inbox get inbox => _main.inbox;
  Outbox get outbox => _main.outbox;
  ScopeController get scope => _main.scope;
  /// One for each radio, by its contact list.
  late final Map<RadioParts, ContactTidier> _tidiers = {};
  final Attention attention;

  /// Where a repeater's admin password is kept when its owner asks: the phone's keystore, never the
  /// [store]. In memory only where the phone has none, and in a test.
  final Secrets secrets;

  /// The national guidelines a repeater's owner sees it checked against. None until the app gives
  /// a web reader: main does, a test gives a fake one.
  NationalGuidelines guidelines = NationalGuidelines(null);

  /// The phone's last known position, for the radio check's county (NEWCOMER-APP-58): never
  /// asked for, null unless Android already allows location. None until main gives it.
  Future<(double, double)?> Function() phonePosition = () async => null;

  /// The alarm on #sos, with the phone's place when the owner wants that (NEWCOMER-APP-84). The
  /// place is none until main gives it.
  late final Alarm alarm = Alarm(store, radio: () => _louSettings);

  /// The map's pictures, for a repeater's position (NEWCOMER-APP-35). None until the app gives
  /// them: main does, a test gives a fake web. Without them the position is the two numbers only.
  MapTiles? mapTiles;

  /// Login, status and commands to a repeater over the mesh (NEWCOMER-APP-27),
  /// through the radio in use: a repeater logged in to through another one has to be logged in to again.
  RepeaterControl get remote =>
      _remotes[_main] ??= RepeaterControl(session, inbox, newTimer: _newTimer)..holds = _holds(_main);
  final Map<RadioParts, RepeaterControl> _remotes = {};
  final RepeatersHeard _repeaters;
  final Timer Function(Duration, void Function()) _newTimer;
  Timer? _repeaterLeaves;
  Timer? _batteryCheck;

  /// How often a lou radio's battery is read again while it is connected (a console line, no air).
  static const louBatteryEvery = Duration(minutes: 5);

  final StreamController<AppStatus> _statuses = StreamController<AppStatus>.broadcast();
  final StreamController<Object> _errors = StreamController<Object>.broadcast();
  final StreamController<Arrival> _arrivals = StreamController<Arrival>.broadcast();
  late final List<StreamSubscription<Object?>> _subscriptions;
  late final KeptOwnerScope _ownerScope;
  final Map<RadioParts, KeptVotes> _votes = {};
  final Map<RadioParts, KeptRegion> _regions = {};
  bool _disposed = false;

  /// What the person chose for each group's region, in its menu.
  late final KeptGroupRegions groupRegions;

  /// The names each contact's key has had.
  late final NameHistory names;
  AppStatus? _last;

  int _unplaced = 0;

  /// Group messages, by the key of the radio they came through, that wait until its slots are read
  /// again: only they tell which group a message is in. In memory only: they are lost when the app is closed
  /// before the radio is back.
  final Map<String, List<(ChannelMessage, SlotSeen)>> _waiting = {};

  /// [ChannelList.given] of all the radios.
  final Map<(String, int), int> _given = {};

  /// Of the radio in use. When that one is not connected: of one that is, or is on its way, then of one the
  /// person has to do something about, then of one that is out of reach. The one in use last comes first
  /// among equals.
  AppStatus get status {
    final radio = radioShown;
    return AppStatus(
      link: radio.link.state,
      fault: radio.link.fault,
      radioName: radio.session.selfInfo?.name,
      scope: scope.choice,
      repeatersHeard: _repeaters.count,
      heldByYou: _held,
      groupsWithoutRoom: groupsWithoutRoom,
      noRoomOn: noRoomOn,
      radiosHere: _since.length > 1 ? _since.length : 1,
    );
  }

  /// The radio whose link [status] speaks of.
  RadioParts get radioShown {
    int rank(RadioParts radio) => switch ((radio.link.state, radio.link.fault)) {
      (LinkState.connected, _) => 0,
      (LinkState.connecting, _) => 1,
      (_, final fault?) => fault.needsPerson ? 2 : 3,
      _ => 4,
    };
    var radio = _main;
    for (final other in _radios) {
      if (rank(other) < rank(radio)) radio = other;
    }
    return radio;
  }

  /// Every change of [status].
  Stream<AppStatus> get statuses => _statuses.stream;

  /// Every incoming message that was stored, in the order they were.
  Stream<Arrival> get arrivals => _arrivals.stream;

  /// What the owner chose for the scope: a name, no scope, automatic, or that the radio decides.
  OwnerScope get ownerScope => _ownerScope.ownerScope;

  /// Channel messages that are not kept: their slot held no known channel, or their radio went before
  /// its slots were read, and has not been back.
  int get unplaced => _waiting.values.fold(_unplaced, (sum, messages) => sum + messages.length);

  /// What went wrong while storing, other than a radio that failed.
  Stream<Object> get errors => _errors.stream;

  /// Ends when everything that has come in so far is in the store.
  Future<void> get settled async {
    List<Future<void>> work() => [for (final radio in _radios) radio.work];
    List<Future<void>> now;
    do {
      now = work();
      await Future.wait(now);
    } while (!listEquals(now, work()));
    await _ownerScope.saved;
    for (final kept in [..._votes.values]) {
      await kept.saved;
    }
    for (final kept in [..._regions.values]) {
      await kept.saved;
    }
    await groupRegions.saved;
  }

  /// The setting that keeps [heldByYou] across a restart.
  static const String heldKey = 'link.held';
  bool _held = false;

  /// The radios "Disconnect" let go of.
  final Set<RadioParts> _closed = {};

  /// "Disconnect" is closing the links.
  bool _lettingGo = false;

  /// The person disconnected the radio, and nothing is to connect it again until they do.
  bool get heldByYou => _held;

  static const String autoChannelsKey = 'chats.auto-channels';
  bool _autoChannels = true;

  /// "Auto-add channels": every channel on the radio is in the Groups list. On at first: only a
  /// kept 'off' switches it off, so an install from before, when off was the first state and was
  /// kept as nothing, is on (NEWCOMER-APP-47).
  bool get autoAddChannels => _autoChannels;

  /// Switches [autoAddChannels], and keeps it across restarts.
  Future<void> setAutoAddChannels(bool on) async {
    _autoChannels = on;
    await store.putSetting(autoChannelsKey, on ? 'on' : 'off');
    if (!on) return;
    for (final radio in _radios) {
      _inTurn(() => _keepChannels(radio), radio);
    }
  }

  /// The setting that keeps [radioGroups] across a restart: their ids, a space between two.
  static const String radioGroupsKey = 'chats.radio-groups';
  Set<ConversationId>? _radioGroups;
  late final GroupKeys _groupKeys;

  /// The groups of the radios whose channels were read last: the connected radio's once they are
  /// read, and while no radio is connected the last one's. With several radios, those of all of them, and
  /// the ones kept from before while one of them is still unread. Null until a radio's channels were read.
  Set<ConversationId>? get radioGroups => _radioGroups;

  /// Whether the lists show [id]: a group only when it is one of [radioGroups], or before any radio's
  /// channels were read. A group of another radio stays kept, with its messages, and is listed again
  /// when that radio is (NEWCOMER-APP-44).
  /// A group the phone copies to every radio ([copiesGroup]) is listed whatever radio is connected
  /// (NEWCOMER-APP-55), and so is a private one whose key the phone has. [title] is the conversation's.
  bool lists(ConversationId id, String title) =>
      !id.isChannel || (_radioGroups?.contains(id) ?? true) || copiesGroup(id, title) || _groupKeys.has(id);

  /// Whether the phone has the key of the private group of [id], to give to other radios.
  bool keepsKeyOf(ConversationId id) => _groupKeys.has(id);

  /// Whether the group of [id], called [title], is one anyone can join by its name: its id is the one
  /// its name gives ([ChannelList.hashtagId]), so it can be put on any radio from its name alone.
  static bool copiesGroup(ConversationId id, String title) => id.isChannel && 'c:${ChannelList.hashtagId(title)}' == id.value;

  /// The setting that keeps the groups deleted in Stafett that radios still have to lose: their ids,
  /// a space between two.
  static const String deletedGroupsKey = 'chats.deleted-groups';
  Set<ConversationId> _deletedGroups = {};

  /// The names of the groups that found no free slot on the radio at the last copy, latest message
  /// first. Empty when all fitted. The radio in use comes first, then the others connected: [noRoomOn].
  List<String> get groupsWithoutRoom => _fullRadio.withoutRoom;

  /// The name of the radio that [groupsWithoutRoom] is about. Null when it is the one in use.
  String? get noRoomOn => identical(_fullRadio, _main) ? null : _fullRadio.session.selfInfo?.name;

  RadioParts get _fullRadio => [_main, ..._radios]
      .firstWhere((radio) => radio.withoutRoom.isNotEmpty && (identical(radio, _main) || radio.session.isStarted), orElse: () => _main);
  Future<void> _copying = Future<void>.value();

  /// Puts the phone's groups on the radio connected, as at every start: after a group came back from
  /// the archive, was deleted, or was archived to make room. Nothing while no radio is started; a
  /// radio that fails is tried again at the next start.
  /// With several radios every one that is started gets them.
  Future<void> copyGroups() {
    _copyToOthers();
    return _inCopy(() async {});
  }

  /// [copyGroups] with several radios, when a group can have come to one of them: joined there, or brought
  /// by it. With one radio, which is given groups at its start only, just the keys of the private ones are
  /// kept ([GroupKeys]).
  void shareGroups() {
    unawaited(_keepKeys());
    if (_radios.length == 1 || _groupsAsked) return;
    _groupsAsked = true;
    _copyToOthers();
    unawaited(_inCopy(() async => _groupsAsked = false));
  }

  bool _groupsAsked = false;

  Future<void> _keepKeys() async {
    try {
      if (_deletedGroups.isNotEmpty) await _keepAgain({for (final chat in await store.conversations()) chat.id});
    } catch (error) {
      if (!_errors.isClosed) _errors.add(error);
    }
    for (final radio in [..._radios]) {
      await _keepKeysOf(radio);
    }
  }

  /// A key that cannot be kept stops nothing: it is tried again at the radio's next start.
  Future<void> _keepKeysOf(RadioParts radio) async {
    try {
      await _groupKeys.keep(radio.channels.inUse);
    } catch (error) {
      if (!_errors.isClosed) _errors.add(error);
    }
    await _tidyKeys();
  }

  Future<void> _tidyKeys() async {
    try {
      await _groupKeys.tidy();
    } catch (error) {
      if (!_errors.isClosed) _errors.add(error);
    }
  }

  /// [shareGroups] when [radio] has other groups than it had. Not at every reading: a radio that refuses a
  /// group, or does not keep it, is read again after each try, and would be tried for ever.
  void _shareNews(RadioParts radio) {
    final now = {for (final slot in radio.channels.inUse) ConversationId.channel(slot)};
    if (now.length == radio.groupsSeen.length && radio.groupsSeen.containsAll(now)) return;
    radio.groupsSeen = now;
    shareGroups();
  }

  /// The same for the radios that are not in use. Each on its own: one that does not answer holds up no other.
  void _copyToOthers() {
    for (final radio in _radios) {
      if (identical(radio, _main) || radio.groupsAsked || !radio.session.isStarted) continue;
      radio.groupsAsked = true;
      radio.grouping = radio.grouping.then((_) async {
        await radio.lists;
        radio.groupsAsked = false;
        if (!_disposed && radio.session.isStarted) await _copyTo(radio);
      }).catchError((Object error) {
        if (!_errors.isClosed) _errors.add(error);
      });
    }
  }

  Future<void> _copyTo(RadioParts radio) => _quietly(() async {
    await radio.inbox.drain();
    await _placed(radio);
    await _copyGroups(radio);
  });

  /// "Delete chat": the chat and its messages go from this phone, and a group from the radios too
  /// ([forgetGroup]). That a group is deleted is noted before its chat goes: cut off after that, no radio
  /// brings it back. False when the chat was gone already.
  Future<bool> deleteChat(ConversationId id) async {
    if (!id.isChannel) return store.deleteChat(id);
    _deleting.add(id);
    final bool deleted;
    try {
      await _keepDeleted({..._deletedGroups, id});
      deleted = await store.deleteChat(id);
    } finally {
      _deleting.remove(id);
    }
    unawaited(forgetGroup(id));
    return deleted;
  }

  /// The groups whose chats are being deleted now: noted already, and still kept.
  final Set<ConversationId> _deleting = {};

  /// A deleted group the phone keeps again ([kept]) was added again: radios keep it from now on.
  Future<void> _keepAgain(Set<ConversationId> kept) async {
    final again = _deletedGroups.intersection(kept).difference(_deleting);
    if (again.isNotEmpty) await _keepDeleted(_deletedGroups.difference(again));
  }

  /// "Delete chat" for a group, after the store took it: the group leaves the radio connected and,
  /// at their next start, every other radio ([copyGroups]). Nothing for a person. The chat need not
  /// wait for it.
  Future<void> forgetGroup(ConversationId id) async {
    if (!id.isChannel) return;
    // At once, not in its turn: a copy that runs now must not keep the group again.
    _deletedGroups = {..._deletedGroups, id};
    _copyToOthers();
    final left = _inCopy(() => _keepDeleted({..._deletedGroups, id}));
    // Its key at the same time: neither waits for the other.
    try {
      await _groupKeys.forget(id);
    } catch (error) {
      if (!_errors.isClosed) _errors.add(error);
    }
    await left;
  }

  /// [first], then a copy to the radio when one is started: one at a time, in the order asked. The
  /// messages that wait in the radio are taken and placed before the copy: each says only which slot
  /// it is in, and the copy can put another group there.
  Future<void> _inCopy(Future<void> Function() first) {
    final copy = _copying.then((_) async {
      await first();
      if (_main.session.isStarted) await _copyTo(_main);
    });
    _copying = copy.catchError((Object error) {
      if (!_errors.isClosed) _errors.add(error);
    });
    return _copying;
  }

  Future<void> _keepDeleted(Set<ConversationId> deleted) async {
    _deletedGroups = deleted;
    await store.putSetting(deletedGroupsKey, deleted.isEmpty ? null : [for (final id in deleted) id.value].join(' '));
  }

  /// Takes the groups deleted in Stafett off the radio, then puts every group the phone copies and
  /// the radio lacks in a free slot, and says which had none.
  Future<void> _copyGroups(RadioParts radio) async {
    final channels = radio.channels;
    // The owner can delete a group, or add one again, while the radio answers: each is asked anew.
    for (final slot in channels.inUse) {
      if (await _isDeleted(ConversationId.channel(slot))) await channels.leave(slot);
    }
    final kept = await store.conversations();
    await _keepAgain({for (final conversation in kept) conversation.id});
    final withoutRoom = <String>[];
    for (final group in kept) {
      if (group.archived || _deletedGroups.contains(group.id)) continue;
      // One the radio has already is given back as it is, and nothing is sent.
      try {
        if (copiesGroup(group.id, group.title)) {
          await channels.joinHashtag(group.title);
        } else if (await _groupKeys.read(group.id) case final private? when !_deletedGroups.contains(group.id)) {
          await channels.joinPrivate(private);
        }
      } on RadioNoRoom {
        withoutRoom.add(copiesGroup(group.id, group.title) ? ChannelList.hashtagName(group.title)! : group.title);
      }
    }
    radio.withoutRoom = List.unmodifiable(withoutRoom);
    _tell();
    unawaited(_keepKeysOf(radio));
  }

  /// The setting that keeps the favourites the radio does not hold, and with several radios all of them:
  /// their ids, a space between two.
  static const String favouritesKey = 'people.favourites';
  Set<ConversationId> _favourites = {};

  /// The setting that keeps the public keys of the radios whose favourites were taken into the phone's own.
  /// Empty with one radio. When it is not, the phone's marks are the ones that count.
  static const String markedFromKey = 'people.favourites.radios';
  Set<String> _markedFrom = {};

  /// The marks changed since they were last kept, and could not be kept yet.
  bool _marksUnkept = false;
  int _marksKeeping = 0;

  /// Whether the person of [id] is a favourite: their contact on the radio has the favourite bit, or
  /// the phone keeps them as one.
  bool isFavourite(ConversationId id) =>
      _favourites.contains(id) || (_markedFrom.isEmpty && (_contactOf(id, known)?.isFavourite ?? false));

  /// Makes the person of [id] a favourite, or no longer one. On the radio when they are among its
  /// contacts and it says OK; else on this phone, kept across restarts. Clearing clears both. With several
  /// radios it is done on the phone, and each radio is then set to it, one that is away at its next start.
  Future<void> setFavourite(ConversationId id, {required bool on}) async {
    var onRadio = false;
    if (_markedFrom.isEmpty) {
      final contact = _contactOf(id, contacts.contacts);
      onRadio = contact != null && await _quietly(() => contacts.setFavourite(contact, on: on));
    }
    // Asked again: the radios' marks can have been taken in while the radio answered.
    final keep = on && (!onRadio || _markedFrom.isNotEmpty);
    if (keep != _favourites.contains(id)) {
      _favourites = keep ? {..._favourites, id} : ({..._favourites}..remove(id));
      if (_markedFrom.isEmpty) return _saveFavourites();
      await _keepMarks();
    }
    _share();
    unawaited(_marksToTheOnlyOne());
  }

  /// The owner has one radio, and none that is only not added yet: said by who knows, after a start and after
  /// others were let go of.
  void onlyOneLeft() {
    _onlyOne = true;
    unawaited(_marksToTheOnlyOne());
  }

  bool _onlyOne = false;

  /// With one radio left the marks are the radio's own again, as with one from the start: it is set to the
  /// phone's, and only then do its own count. One that is away or stops answering is set at its next start.
  Future<void> _marksToTheOnlyOne() async {
    final radio = _main;
    bool isOnlyOne() => !_disposed && _onlyOne && identical(radio, _main) && _markedFrom.isNotEmpty;
    if (!isOnlyOne() || !radio.contacts.isCurrent) return;
    if (!await _quietly(() => _markFavourites(radio)) || !isOnlyOne() || !radio.contacts.isCurrent) return;
    final set = radio.contacts.contacts.every(
      (contact) => contact.type != ContactType.chat || contact.isFavourite == _favourites.contains(ConversationId.contact(contact)),
    );
    if (!set) return;
    _markedFrom = {};
    await _keepMarks();
  }

  Future<void> _saveFavourites() =>
      store.putSetting(favouritesKey, _favourites.isEmpty ? null : [for (final id in _favourites) id.value].join(' '));

  /// First the favourites, then whose they are: cut off between the two, the marks are only taken in once more.
  /// Marks that cannot be kept count until the app is closed, and are tried again with the next pass.
  Future<void> _keepMarks() async {
    final keeping = ++_marksKeeping;
    _marksUnkept = true;
    try {
      await _saveFavourites();
      await store.putSetting(markedFromKey, _markedFrom.isEmpty ? null : _markedFrom.join(' '));
      // Not when others were to be kept meanwhile: they say so themselves.
      if (keeping == _marksKeeping) _marksUnkept = false;
    } catch (error) {
      if (!_errors.isClosed) _errors.add(error);
    }
  }

  /// Sets the marks on [radio], whose list was read since its start, to the phone's. Before that, the marks of
  /// every radio whose list the app has and that was not met before are added to the phone's, so that none is
  /// lost. Those of a radio that has been away since the app started come when it does. Only people: the app
  /// marks nobody else.
  Future<void> _markFavourites(RadioParts radio) async {
    bool isPerson(Contact contact) => contact.type == ContactType.chat;
    var met = false;
    for (final one in _radios) {
      final key = RadioParts.keyText(one.contacts.readFrom);
      if (key == null || _markedFrom.contains(key)) continue;
      met = true;
      _markedFrom = {..._markedFrom, key};
      _favourites = {
        ..._favourites,
        for (final contact in one.contacts.contacts)
          if (isPerson(contact) && contact.isFavourite) ConversationId.contact(contact),
      };
    }
    if (met || _marksUnkept) await _keepMarks();
    if (met) {
      _contactsChanged.add(null);
      // The others get what this one brought.
      _share();
    }
    for (final contact in radio.contacts.contacts) {
      if (_disposed) return;
      final on = _favourites.contains(ConversationId.contact(contact));
      if (isPerson(contact) && contact.isFavourite != on) await radio.contacts.markFavourite(contact, on: on);
    }
  }

  /// The setting that keeps the owner's last choice on People: 'favourites' or 'all'.
  static const String peopleViewKey = 'people.view';
  String? _peopleView;

  /// Whether People shows only the favourites: as the owner last chose, and before any choice when
  /// there is a favourite. Without one, People shows everyone, so that nobody chatted with is out of
  /// view after an update.
  bool get showsFavourites => _peopleView == null ? _hasFavourite : _peopleView == 'favourites';

  /// Shows the favourites or everyone on People, and keeps the choice across restarts.
  Future<void> setShowsFavourites(bool favourites) async {
    _peopleView = favourites ? 'favourites' : 'all';
    await store.putSetting(peopleViewKey, _peopleView);
  }

  /// The setting that keeps [showsRepeaters]: 'on' or 'off'.
  static const String repeatersTabKey = 'tabs.repeaters';
  String? _repeatersTab;

  /// Whether the Repeaters tab is in the list's foot, as switched under "Advanced". Off at first.
  bool get showsRepeaters => _repeatersTab == 'on';

  /// Switches [showsRepeaters], and keeps it across restarts.
  Future<void> setShowsRepeaters(bool on) async {
    _repeatersTab = on ? 'on' : 'off';
    await store.putSetting(repeatersTabKey, _repeatersTab);
  }

  /// An owner who logged in to a repeater before the tab could be switched keeps it: a password this
  /// phone remembers for a repeater or a room the radio lists turns it on. A login with the phone's
  /// key alone leaves nothing to find.
  Future<void> _firstRepeatersTab() async {
    if (_repeatersTab != null) return;
    final repeaters = [for (final contact in contacts.contacts) if (contact.type != ContactType.chat) contact];
    if (repeaters.isEmpty) return;
    for (final repeater in repeaters) {
      if (await secrets.read(adminPasswordName(repeater)) != null) return setShowsRepeaters(true);
    }
    await setShowsRepeaters(false);
  }

  bool get _hasFavourite => _favourites.isNotEmpty || _markedFrom.isEmpty && known.any((contact) => contact.type == ContactType.chat && contact.isFavourite);

  static Contact? _contactOf(ConversationId id, List<Contact> among) {
    for (final contact in among) {
      if (ConversationId.contact(contact) == id) return contact;
    }
    return null;
  }

  /// "Disconnect": closes the link of every radio on purpose, which ends a Bluetooth link's own tries, and
  /// remembers it, so that the next start of the app does not open it either. The tries from
  /// outside (`StartConnect`) end by [heldByYou]. The radio stays remembered, and it is let go also
  /// when the phone cannot save that it was.
  Future<void> disconnect() {
    _held = true;
    final before = _disconnecting;
    late final Future<void> mine;
    mine = _disconnecting = Future.wait([?before, _disconnect()]).whenComplete(() {
      if (identical(_disconnecting, mine)) _disconnecting = null;
    });
    return mine;
  }

  /// "Disconnect" on its way: it waits for a message that is just coming in.
  Future<void>? _disconnecting;
  bool get isLeaving => _disconnecting != null;

  Future<void> _disconnect() async {
    try {
      await store.putSetting(heldKey, 'on');
    } finally {
      for (final radio in _radios) {
        _again.remove(radio)?.cancel();
        if (radio.link.state != LinkState.off || radio.link.fault != null) _closed.add(radio);
      }
      // All at once: the phone can take seconds to end each. No other radio is to take over on the way.
      _lettingGo = true;
      try {
        await Future.wait([for (final radio in _radios) radio.inbox.finish().then((_) => radio.link.close())]);
      } finally {
        _lettingGo = false;
        // The news of the last one may still be on its way.
        _since.removeWhere((name, _) => _radios.any((radio) => radio.name == name && radio.link.state != LinkState.connected));
        // One that was connected again before the last had gone is not in use yet.
        _choose();
        _tell();
      }
    }
  }

  /// When no "Disconnect" is on its way: a link that is being let go of cannot be opened.
  Future<void> _left() async {
    while (_disconnecting != null) {
      try {
        await _disconnecting;
      } catch (_) {
        // Told to the one who asked for it.
      }
    }
  }

  /// Opens the link and starts the session. True when the radio answered the start. Throws
  /// [LinkException] when the link cannot be opened.
  ///
  /// A connect is asked for by the person ("Connect", the first run) or by the tries that run only
  /// while nothing is held: it ends [heldByYou], also when the phone cannot save that. Then only the
  /// app's next start waits for "Connect" again.
  /// The other radios "Disconnect" let go of are opened again too, after the first. Nobody waits for them,
  /// and one that is not there says nothing here and is tried again.
  ///
  /// [again]: this is one more try for the first radio, not the person asking. One whose fault the person has to
  /// mend is then left alone, or the phone would ask for its PIN at every try.
  ///
  /// [radio]: the one the person asks for, and the one the answer is about. Those that wait for the person are
  /// then left alone.
  Future<bool> connect({bool again = false, RadioParts? radio}) async {
    if (_held) {
      _held = false;
      try {
        await store.putSetting(heldKey, null);
      } catch (_) {
        // A full phone is no reason to leave the radio alone.
      }
      _tell();
    }
    await _left();
    // Disconnected once more, or the app closed, while this waited.
    if (_held || _disposed) return false;
    final asked = radio ?? _first;
    // Let go of meanwhile.
    if (!_radios.contains(asked)) return false;
    // Bluetooth links are made one at a time, in the order they are asked for.
    _again.remove(asked)?.cancel();
    final opened = asked.link.open();
    final others = {
      ..._closed,
      // Also one that was connected, and that its own link stopped trying.
      if (!again && radio == null)
        ..._radios.where((radio) => radio.link.state == LinkState.off && (radio.link.fault?.needsPerson ?? false)),
    }..remove(asked);
    _closed.clear();
    _needPerson
      ..remove(asked)
      ..removeAll(others);
    others.forEach(_open);
    await opened;
    return _startSession(asked);
  }

  /// "Connect" for [radio] alone: it is tried until it is there, and nobody waits for it. The others are left
  /// as they are, also one that waits for the person. While the owner has disconnected ([heldByYou]) it is opened
  /// with the next [connect], and while a "Disconnect" is on its way with the one that waits for that.
  void reconnect(RadioParts radio) {
    if (_held || isLeaving) {
      _closed.add(radio);
      return;
    }
    if (radio.link.state != LinkState.off) return;
    _needPerson.remove(radio);
    if (identical(radio, _first)) {
      _firstChanged.add(null);
    } else {
      _open(radio);
    }
  }

  /// The person has to mend something before [link] is worth another try.
  bool get firstNeedsPerson => _needPerson.contains(_first);

  /// The next try for each radio other than the first that could not be opened.
  final Map<RadioParts, Timer> _again = {};

  /// Those among them that wait for the person to mend something, and then to ask for "Connect".
  final Set<RadioParts> _needPerson = {};

  /// Opens a radio other than the first, and tries again on the app's one schedule
  /// ([BleLink.reconnectDelays]) until it is there, as `StartConnect` does for the first. A fault the person
  /// has to act on, or a link closed on purpose, ends the tries.
  void _open(RadioParts radio, [int tries = 0]) {
    _again.remove(radio)?.cancel();
    // Let go of meanwhile.
    if (!_radios.contains(radio)) return;
    radio.link.open().then<void>((_) {}, onError: (Object error, StackTrace trace) {
      if (error is! LinkException) Error.throwWithStackTrace(error, trace);
      final fault = radio.link.fault;
      if (_disposed || _held || radio.link.state != LinkState.off || fault == null) return;
      if (fault.needsPerson) {
        _needPerson.add(radio);
        return;
      }
      // It became the first meanwhile: its tries are made from outside.
      if (identical(radio, _first)) return _firstChanged.add(null);
      _again[radio]?.cancel();
      const delays = BleLink.reconnectDelays;
      _again[radio] = _newTimer(delays[tries < delays.length ? tries : delays.length - 1], () {
        // Closed on purpose meanwhile.
        if (!_disposed && radio.link.fault != null) _open(radio, tries + 1);
      });
    });
  }

  /// Sends [text] on a channel and stores it. Gives the outbox's id of the message. Throws
  /// [ArgumentError] as [Outbox.sendChannel] does, and for an empty slot.
  int sendChannel(ChannelSlot channel, String text) {
    final conversation = ConversationId.channel(channel);
    final id = outbox.sendChannel(channel, text);
    _main.sent[id] = (conversation, channel.name, _sentFrom);
    return id;
  }

  /// Sends [text] to one contact and stores it. Gives the outbox's id of the message. Throws
  /// [ArgumentError] as [Outbox.sendDirect] does.
  int sendDirect(Contact to, String text) {
    final id = outbox.sendDirect(to, text), conversation = ConversationId.contact(to);
    _main.sent[id] = (conversation, _titleOf(conversation, to.name), _sentFrom);
    return id;
  }

  /// What each radio but the one in use says of itself: null for one that is away.
  List<DeviceInfo?> get otherDevices => [
    for (final radio in _radios)
      if (!identical(radio, _main)) radio.session.deviceInfo,
  ];

  /// The name of the radio in use when it is not the first one, for a message it is given.
  String? get _sentFrom => identical(_main, _radios.first) ? null : _main.session.selfInfo?.name;

  /// Gives the radio a new name, as [RadioSession.setName] does, and says the new status.
  /// [on]: that radio, whichever is in use.
  Future<void> setRadioName(String name, {RadioParts? on}) async {
    await (on ?? _main).session.setName(name);
    _tell();
  }

  /// Stops everything and closes the store. The link stays as it is.
  Future<void> dispose() async {
    _disposed = true;
    for (final subscription in [..._subscriptions, for (final radio in _listening.values) ...radio]) {
      await subscription.cancel();
    }
    _repeaterLeaves?.cancel();
    _batteryCheck?.cancel();
    _chooseAgain?.cancel();
    for (final timer in _again.values) {
      timer.cancel();
    }
    await _ownerScope.dispose();
    for (final kept in [..._votes.values]) {
      await kept.dispose();
    }
    for (final kept in [..._regions.values]) {
      await kept.dispose();
    }
    await groupRegions.dispose();
    for (final radio in _radios) {
      await radio.dispose();
    }
    await attention.dispose();
    await alarm.dispose();
    await _louSettings?.dispose();
    await _louChanged.close();
    await _statuses.close();
    await _contactsChanged.close();
    await _channelsChanged.close();
    await _scopesRead.close();
    await _firstChanged.close();
    await _errors.close();
    await _arrivals.close();
    await store.close();
  }

  /// One of the radios has said its scope after a start ([ScopeController.radioWasRead]), or has another one now.
  Stream<void> get scopesRead => _scopesRead.stream;
  final StreamController<void> _scopesRead = StreamController<void>.broadcast();

  void _tell() {
    final now = status;
    if (now == _last) return;
    _last = now;
    if (!_statuses.isClosed) _statuses.add(now);
  }

  /// Says the new count, and sees to it that it is said again when the oldest repeater leaves.
  void _heardRepeater() {
    _tell();
    final wait = _repeaters.untilNextChange;
    if (_repeaterLeaves != null || wait == null) return;
    _repeaterLeaves = _newTimer(wait, () {
      _repeaterLeaves = null;
      _heardRepeater();
    });
  }

  void _onLink(RadioParts radio, LinkState state) {
    if (state != LinkState.connected) {
      _since.remove(radio.name);
      _choose();
    }
    _tell();
    if (state == LinkState.connected) _startSession(radio);
  }

  /// One start at a time: who asks while one runs gets that one's end.
  Future<bool> _startSession(RadioParts radio) =>
      radio.starting ??= _quietly(radio.session.start).whenComplete(() => radio.starting = null);

  void _onStart(RadioParts radio) {
    if (!_radios.contains(radio)) return;
    _since.putIfAbsent(radio.name, _elapsed);
    radio.outbox.radioResends = false;
    radio.lists = _readLists(radio);
    if (!_choose() && identical(radio, _main)) _takeOver();
    _share();
    // The one in use gets its groups when it takes over.
    _copyToOthers();
    // One more is here, whichever sends.
    _tell();
  }

  /// The radio in use started, or became the one in use: what it adds to a stock radio is asked for, and
  /// it is given the groups the phone copies.
  void _takeOver() {
    final had = _louSettings != null;
    _batteryCheck?.cancel();
    _batteryCheck = null;
    _lou = null;
    _louSettings?.dispose();
    _louSettings = null;
    if (had && !_louChanged.isClosed) _louChanged.add(null);
    _tell();
    unawaited(_afterLists(_main));
  }

  static Future<bool> _readLists(RadioParts radio) async {
    final channels = radio.channels, read = await _quietly(radio.contacts.refresh);
    // An answer can be lost on the way. Twice, and the messages wait no longer.
    if (!await _quietly(channels.read) && channels.slots.isEmpty) await _quietly(channels.read);
    radio.inbox.release();
    return read;
  }

  Future<void> _afterLists(RadioParts radio) async {
    final asked = _louAsked = Object();
    final read = await radio.lists;
    if (!identical(asked, _louAsked)) return;
    await _quietly(() => _askLou(radio, asked));
    await copyGroups();
    if (read) _tidy(radio);
    await _marksToTheOnlyOne();
  }

  /// The last asking of a radio for what it adds. An answer to an earlier one is another start's, or
  /// another radio's, and is dropped.
  Object? _louAsked;

  /// What the connected radio says of itself as a lou companion, null for a stock radio and
  /// before it was asked.
  LouStatus? get lou => _lou;
  LouStatus? _lou;

  /// The settings a lou radio adds, read once at the start. Null for a stock radio.
  LouSettings? get louSettings => _louSettings;
  LouSettings? _louSettings;
  final StreamController<void> _louChanged = StreamController<void>.broadcast();

  /// Fires when [louSettings] came or went: at a start with a lou radio, and at the next start
  /// after one. The settings' own changes are told by the settings.
  Stream<void> get louChanged => _louChanged.stream;

  /// How many times a lou radio is told to try a direct message again by itself.
  static const int radioResendCount = 2;

  /// Asks a radio whose version says lou what it has. One that tries direct messages again by
  /// itself is told to, and the outbox stops its own retry: two layers that both try again would
  /// multiply the transmissions. A stock radio is asked nothing.
  Future<void> _askLou(RadioParts radio, Object asked) async {
    final RadioParts(:session, :outbox, :channels) = radio;
    final version = session.deviceInfo?.version ?? '';
    if (!isLouVersion(version)) return;
    final status = LouStatus.tryParse(await runConsole(session, 'lou'));
    if (status == null || !identical(asked, _louAsked)) return;
    _lou = status;
    if (status.has.contains('resend')) {
      final set = consoleValue(await runConsole(session, 'set resend $radioResendCount'));
      outbox.radioResends = set == '$radioResendCount';
    }
    // A radio that can send an alarm also hears them: the group they are sent in is joined, once.
    if (status.has.contains('sos')) {
      try {
        await channels.joinHashtag(alarmGroup);
      } on Exception {
        // No free place for one more group: alarms can still be sent, and are not heard.
      }
    }
    final settings = LouSettings(session, status);
    await settings.read();
    // Quiet hours are local hours: the radio is told the phone's time zone at every start.
    try {
      await settings.keepZone(session.now().timeZoneOffset);
    } on LouRefused {
      // The hours stay as the radio has them.
    }
    if (!identical(asked, _louAsked)) return settings.dispose();
    _louSettings = settings;
    if (!_louChanged.isClosed) _louChanged.add(null);
    _tell();
    _checkBatteryLater(settings);
  }

  /// The battery warning follows the battery: read again every [louBatteryEvery] while the same
  /// radio's settings are the ones in use (backlog L22-C5b).
  void _checkBatteryLater(LouSettings settings) {
    if (!settings.has('lowbatt')) return;
    _batteryCheck?.cancel();
    _batteryCheck = _newTimer(louBatteryEvery, () async {
      _batteryCheck = null;
      if (!identical(_louSettings, settings)) return;
      await settings.readBattery();
      if (!_louChanged.isClosed) _louChanged.add(null);
      _tell();
      if (identical(_louSettings, settings)) _checkBatteryLater(settings);
    });
  }

  /// One pass of the tidier, once the waiting messages are in the store.
  Future<void> _tidy(RadioParts radio) async {
    // The start tidies when the messages are let go.
    if (radio.inbox.isHeld || !await _quietly(radio.inbox.drain)) return;
    _inTurn((_tidiers[radio] ??= ContactTidier(radio.contacts, store)).pass, radio);
  }

  /// Ends when everything asked of [_inTurn] until now is done.
  Future<void> _placed(RadioParts radio) {
    final done = Completer<void>();
    _inTurn(() async => done.complete(), radio);
    return done.future;
  }

  /// True when [work] ended without the radio failing.
  static Future<bool> _quietly(Future<void> Function() work) async {
    try {
      await work();
      return true;
    } on RadioException {
      return false;
    }
  }

  /// One piece of work with the store at a time for each radio, in the order it came. The main radio's
  /// when none is named.
  void _inTurn(Future<void> Function() work, [RadioParts? of]) {
    final radio = of ?? _main;
    radio.work = radio.work.then((_) => work()).catchError((Object error) {
      if (!_errors.isClosed) _errors.add(error);
    });
  }

  /// Whether the slots of the radio in use have been read since it was connected: before that no group
  /// can be said to be missing. False while no radio is started.
  bool get groupsKnown => session.isStarted && channels.isCurrent;

  /// Puts a message [radio] handed over in its conversation. [key] is the radio's at that time: another
  /// one can have been connected on the same link since. [seen] is what was known of the message's slot when it
  /// came ([ChannelList.seen]), null for a direct one.
  Future<void> _place(RadioParts radio, IncomingMessage message, String? key, SlotSeen? seen) async {
    await radio.lists;
    switch (message) {
      case ChannelMessage():
        var slot = _slot(radio, message.channelIndex, key, seen!);
        void nearby() {
          if (message.hops == 0 && key == radio.key) radio.outbox.heardNearby(slot?.index ?? message.channelIndex);
        }
        if (slot == null && key == radio.key) {
          await _quietly(radio.channels.read);
          slot = _slot(radio, message.channelIndex, key, seen);
        }
        if (slot == null && key != null && !_slotsKnown(radio, key)) {
          nearby();
          (_waiting[key] ??= []).add((message, seen));
          return;
        }
        await _placeWaiting(radio);
        final way = slot == null ? null : radio.ways.claim(group: true, pathLength: message.pathLength, mark: slot.hash);
        await _placeInGroup(message, slot, way, key, notOwn: nearby);
      case DirectMessage():
        final way = radio.ways.claim(group: false, pathLength: message.pathLength, mark: message.senderKeyPrefix[0]);
        final unknown = ConversationId.unknownSender(message.senderKeyPrefix);
        var sender = _sender(unknown, radio);
        if (sender == null) {
          await _quietly(radio.contacts.refresh);
          sender = _sender(unknown, radio);
        }
        if (sender == null) {
          await _keep(unknown, message, unknown.value.substring(2), way, key);
        } else {
          await _keep(ConversationId.contact(sender), message, sender.name, way, key);
        }
    }
  }

  /// The slots read last are those of the radio with [key], and read since its last start.
  bool _slotsKnown(RadioParts radio, String key) =>
      radio.channels.isCurrent && RadioParts.keyText(radio.channels.readFrom) == key;

  /// [notOwn] is called when somebody else wrote [message], as far as can be told: another of the owner's
  /// radios is always near, and says nothing of who else is.
  Future<void> _placeInGroup(ChannelMessage message, ChannelSlot? slot, HeardWay? way, String? radio, {void Function()? notOwn}) async {
    if (slot == null) {
      _unplaced++;
      return;
    }
    final id = ConversationId.channel(slot);
    if (await _own.isOwn(id, message, by: radio)) return;
    notOwn?.call();
    // An alarm is never dropped.
    if (slot.name == alarmGroup || !await _isDeleted(id)) await _keep(id, message, slot.name, way, radio);
  }

  /// The group was deleted in Stafett and not added again: its messages do not bring it back, while a
  /// radio still has it.
  Future<bool> _isDeleted(ConversationId id) async =>
      _deletedGroups.contains(id) &&
      (_deleting.contains(id) || !(await store.conversations()).any((conversation) => conversation.id == id));

  /// Puts the messages that waited for the slots read last in their groups, in the order they came. How
  /// they were heard is not looked for: the packets noted now are newer than they are. One that cannot
  /// be stored is told of and counted, and keeps nothing after it back.
  Future<void> _placeWaiting(RadioParts radio) async {
    final key = RadioParts.keyText(radio.channels.readFrom), waiting = _waiting[key];
    // Another radio can be started meanwhile: the rest then go on waiting.
    while (key != null && waiting != null && waiting.isNotEmpty && _slotsKnown(radio, key)) {
      final (message, seen) = waiting.removeAt(0);
      try {
        await _placeInGroup(message, _slot(radio, message.channelIndex, key, seen), null, key);
      } catch (error) {
        _unplaced++;
        if (!_errors.isClosed) _errors.add(error);
      }
    }
  }

  /// [own] is the name by the radio it came through. The main radio's comes first: the others can still
  /// have an old one, and the chat's title would change with each message.
  Future<void> _keep(ConversationId id, IncomingMessage message, String own, HeardWay? way, String? radio) async {
    final title = _titleOf(id, own);
    // The matched packet's SNR, else the one the message frame itself carries (protocol 3); that
    // frame has no RSSI.
    final snr = way?.snr ?? message.snr;
    if (!await store.addIncoming(id, message, title: title, hops: way?.path, snr: snr, rssi: way?.rssi, radio: radio)) return;
    if (!id.isChannel) _share();
    if (!_arrivals.isClosed) _arrivals.add(Arrival(id, title, senderNameOf(message), message.text));
  }

  /// The group in slot [index] of the radio with [key], the one a message came through. Null when the slot is
  /// empty, and when the slots known are another radio's or from before this start: the message can
  /// wait its turn here while its radio goes and another one comes, or another phone can have put
  /// another group in the slot, and it must not be kept in a wrong one.
  ChannelSlot? _slot(RadioParts radio, int index, String? key, SlotSeen seen) {
    if (seen.channel == null && (key == null || !_slotsKnown(radio, key))) return null;
    return radio.channels.channelOf(index, seen);
  }

  /// The contact an unknown sender's bytes belong to. The main radio's come first, for its name,
  /// but one with a name goes before one without. With several radios also someone only a radio that is
  /// away holds. [by]: the radio that handed the message over, also when it is just being let go of.
  Contact? _sender(ConversationId unknown, [RadioParts? by]) {
    Contact? nameless;
    for (final contacts in [
      for (final radio in {..._radios, ?by}) radio.contacts.contacts,
      if (_radios.length > 1) known,
    ]) {
      for (final contact in contacts) {
        if (!unknown.isPrefixOf(contact.publicKey)) continue;
        if (contact.name.isNotEmpty) return contact;
        nameless ??= contact;
      }
    }
    return nameless;
  }

  Future<void> _mergeKnown() async {
    for (final conversation in await store.conversations()) {
      if (!conversation.id.isUnknownSender) continue;
      final sender = _sender(conversation.id);
      if (sender == null) continue;
      await store.mergeConversation(conversation.id, ConversationId.contact(sender), title: _titleOf(ConversationId.contact(sender), sender.name));
    }
  }

  /// Keeps a conversation for each channel in use that has none, while [autoAddChannels] is on. A
  /// group deleted in Stafett is not one of them: the radio is still to lose it.
  Future<void> _keepChannels(RadioParts radio) async {
    if (!_autoChannels) return;
    final kept = {for (final conversation in await store.conversations()) conversation.id};
    for (final slot in radio.channels.inUse) {
      final id = ConversationId.channel(slot);
      if (!kept.contains(id) && !_deletedGroups.contains(id)) await store.keepConversation(id, title: slot.name);
    }
  }

  /// Makes the radios' channels in use [radioGroups], and keeps them when they changed.
  Future<void> _followGroups() async {
    final had = _radioGroups;
    final now = {
      for (final radio in _radios)
        for (final slot in radio.channels.inUse) ConversationId.channel(slot),
      if (_radios.any((radio) => radio.channels.readFrom == null)) ...?had,
    };
    if (had != null && had.length == now.length && had.containsAll(now)) return;
    _radioGroups = now;
    await store.putSetting(radioGroupsKey, [for (final id in now) id.value].join(' '));
  }

  Future<void> _retitle() async {
    for (final conversation in await store.conversations()) {
      final name = _nameOf(conversation.id);
      if (name != null && name.isNotEmpty && name != conversation.title) {
        await store.keepConversation(conversation.id, title: name);
      }
    }
  }

  /// The name the radio has now for a conversation's channel or contact. Null when it has none,
  /// as for an unknown sender: no contact's key is its id.
  String? _nameOf(ConversationId id) {
    if (id.isChannel) {
      for (final slot in channels.inUse) {
        if (ConversationId.channel(slot) == id) return slot.name;
      }
      return null;
    }
    return _contactOf(id, known)?.name;
  }

  /// The main radio's name for a chat, else [own].
  String _titleOf(ConversationId id, String own) {
    final name = _nameOf(id);
    return name == null || name.isEmpty ? own : name;
  }

  Future<void> _follow(RadioParts radio, OutgoingMessage message, String? key) async {
    final where = radio.sent[message.id];
    if (where == null) return;
    if (radio.stored.add(message.id)) {
      await store.addOutgoing(where.$1, message, title: where.$2, outbox: radio.name, radio: key, sentFrom: where.$3);
      if (!where.$1.isChannel) _share();
    } else {
      await store.updateOutgoing(message, outbox: radio.name, radio: key);
    }
  }
}
