import 'alarm_sender.dart';
import 'dart:async';

import '../../connector/meshcore_protocol.dart';
import '../background/app_lifecycle.dart';
import '../link/link.dart';
import '../radio/channel_list.dart';
import '../radio/contact.dart';
import '../radio/contact_book.dart';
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
import 'heard_ways.dart';
import 'name_history.dart';
import 'repeater_control.dart';
import 'repeaters_heard.dart';
import 'map_tiles.dart';
import 'national_guidelines.dart';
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
      other.groupsWithoutRoom.join('\n') == groupsWithoutRoom.join('\n');

  @override
  int get hashCode => Object.hash(link, fault, radioName, scope, repeatersHeard, heldByYou, Object.hashAll(groupsWithoutRoom));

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
///   radio at its next start, until the phone keeps it again (it is added again, or a message
///   brings it back); its freed slot takes a group that had no room. Until then auto-add does not
///   bring it back;
/// - a person is a favourite ([isFavourite]) when the radio's contact has the favourite bit, or when
///   the phone keeps them as one. [setFavourite] writes the bit on the radio when the person is among
///   its contacts, and keeps the favourite on the phone only when they are not or the radio fails.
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
    this.link,
    this.store,
    this.session,
    this.contacts,
    this.channels,
    this.inbox,
    this.outbox,
    this.scope,
    DateTime Function() now,
    this._newTimer,
    AppLifecycle lifecycle,
    this.secrets,
  ) : tidier = ContactTidier(contacts, store),
      attention = Attention(lifecycle),
      _repeaters = RepeatersHeard(now: now),
      _ways = HeardWays(now: now);

  /// Builds everything on [link], which may be off: [connect] opens it. [now] is the phone's clock
  /// and [newTimer] makes every timer, so a test waits for nothing. [countryCode] is the phone's
  /// country, for the scope. [lifecycle] says whether the app is in front; without one it always is.
  static Future<AppState> open(
    Link link,
    ChatStore store, {
    DateTime Function() now = DateTime.now,
    Timer Function(Duration, void Function()) newTimer = Timer.new,
    Duration timeout = RadioSession.defaultTimeout,
    String? countryCode,
    AppLifecycle lifecycle = const AlwaysInFront(),
    Secrets? secrets,
  }) async {
    final session = RadioSession(link, now: now, timeout: timeout, newTimer: newTimer);
    final contacts = ContactBook(session);
    final inbox = Inbox(session);
    final channels = ChannelList(session)..takeWaiting = inbox.drain;
    // A group's message says only its place on the radio: until the groups were read once, the radio keeps it.
    inbox.waitAtStart = () => channels.slots.isEmpty;
    final outbox = Outbox(session)..atSlot = channels.atSlot;
    final scope = ScopeController(session, outbox, engine: ScopeEngine(countryCode: countryCode));
    scope.inFront = lifecycle.inFront;
    final app = AppState._(
      link,
      store,
      session,
      contacts,
      channels,
      inbox,
      outbox,
      scope,
      now,
      newTimer,
      lifecycle,
      secrets ?? MemorySecrets(),
    );
    app.names = await NameHistory.load(store, now: now);
    app._held = await store.setting(heldKey) != null;
    app._autoChannels = await store.setting(autoChannelsKey) != 'off';
    final favourites = await store.setting(favouritesKey);
    app._favourites = {for (final id in (favourites ?? '').split(' ')) if (id.isNotEmpty) ConversationId.parse(id)};
    app._peopleView = await store.setting(peopleViewKey);
    app._repeatersTab = await store.setting(repeatersTabKey);
    final groups = await store.setting(radioGroupsKey);
    app._radioGroups = groups == null ? null : {for (final id in groups.split(' ')) if (id.isNotEmpty) ConversationId.parse(id)};
    final deleted = await store.setting(deletedGroupsKey);
    app._deletedGroups = {for (final id in (deleted ?? '').split(' ')) if (id.isNotEmpty) ConversationId.parse(id)};
    app._last = app.status;
    app._subscriptions = [
      session.starts.listen((_) => app._onStart()),
      app.inbox.messages.listen((message) {
        final seen = message is ChannelMessage ? channels.seen(message.channelIndex) : null;
        app._inTurn(() => app._place(message, seen));
      }),
      outbox.updates.listen((message) => app._inTurn(() => app._follow(message))),
      contacts.changed.listen((_) => app._inTurn(app._mergeKnown)),
      contacts.changed.listen((_) => app._inTurn(app._retitle)),
      contacts.changed.listen((_) => app._inTurn(() => app.names.follow(app.contacts.contacts))),
      contacts.changed.listen((_) => app._inTurn(app._firstRepeatersTab)),
      channels.changed.listen((_) => app._inTurn(app._retitle)),
      channels.changed.listen((_) => app._inTurn(app._keepChannels)),
      channels.changed.listen((_) => app._inTurn(app._followGroups)),
      scope.choices.listen((_) => app._tell()),
      lifecycle.changes.listen((inFront) => scope.inFront = inFront),
      session.pushes.listen((frame) {
        if (frame[0] == pushCodeContactsFull) app._tidy();
        app._ways.take(frame);
        if (app._repeaters.take(frame)) app._heardRepeater();
      }),
    ];
    await store.settleOutgoing();
    app._ownerScope = await KeptOwnerScope.attach(store, scope);
    app._region = await KeptRegion.attach(store, scope);
    app._votes = await KeptVotes.attach(store, scope);
    await KeptScopeDebts.attach(store, scope);
    app.groupRegions = await KeptGroupRegions.load(store);
    scope.regionsOfGroups((channel) => app.groupRegions.of(ConversationId.channel(channel)).inUse(channel.name));
    app._subscriptions.add(link.states.listen(app._onLink));
    app._tell();
    if (link.state == LinkState.connected) await app._startSession();
    return app;
  }

  final Link link;
  final ChatStore store;
  final RadioSession session;
  final ContactBook contacts;
  final ChannelList channels;
  final Inbox inbox;
  final Outbox outbox;
  final ScopeController scope;
  final ContactTidier tidier;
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

  /// Login, status and commands to a repeater over the mesh (NEWCOMER-APP-27).
  late final RepeaterControl remote = RepeaterControl(session, inbox, newTimer: _newTimer);
  final RepeatersHeard _repeaters;

  /// The paths of the text packets heard lately, for the messages they carried.
  final HeardWays _ways;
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
  late final KeptVotes _votes;
  late final KeptRegion _region;

  /// What the person chose for each group's region, in its menu.
  late final KeptGroupRegions groupRegions;

  /// The names each contact's key has had.
  late final NameHistory names;
  late AppStatus _last;

  /// The conversation and its title, by the outbox's id, of every message sent from here.
  final Map<int, (ConversationId, String)> _sent = {};
  final Set<int> _stored = {};
  Future<void> _work = Future<void>.value();
  Future<void> _lists = Future<void>.value();
  Future<bool>? _starting;
  int _unplaced = 0;

  AppStatus get status =>
      AppStatus(
        link: link.state,
        fault: link.fault,
        radioName: session.selfInfo?.name,
        scope: scope.choice,
        repeatersHeard: _repeaters.count,
        heldByYou: _held,
        groupsWithoutRoom: _withoutRoom,
      );

  /// Every change of [status].
  Stream<AppStatus> get statuses => _statuses.stream;

  /// Every incoming message that was stored, in the order they were.
  Stream<Arrival> get arrivals => _arrivals.stream;

  /// What the owner chose for the scope: a name, no scope, automatic, or that the radio decides.
  OwnerScope get ownerScope => _ownerScope.ownerScope;

  /// Channel messages that were not kept because their slot held no known channel.
  int get unplaced => _unplaced;

  /// What went wrong while storing, other than a radio that failed.
  Stream<Object> get errors => _errors.stream;

  /// Ends when everything that has come in so far is in the store.
  Future<void> get settled async {
    Future<void> work;
    do {
      work = _work;
      await work;
    } while (!identical(work, _work));
    await _ownerScope.saved;
    await _votes.saved;
    await _region.saved;
    await groupRegions.saved;
  }

  /// The setting that keeps [heldByYou] across a restart.
  static const String heldKey = 'link.held';
  bool _held = false;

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
    if (on) _inTurn(_keepChannels);
  }

  /// The setting that keeps [radioGroups] across a restart: their ids, a space between two.
  static const String radioGroupsKey = 'chats.radio-groups';
  Set<ConversationId>? _radioGroups;

  /// The groups of the radio whose channels were read last: the connected radio's once they are
  /// read, and while no radio is connected the last one's. Null until a radio's channels were read.
  Set<ConversationId>? get radioGroups => _radioGroups;

  /// Whether the lists show [id]: a group only when it is one of [radioGroups], or before any radio's
  /// channels were read. A group of another radio stays kept, with its messages, and is listed again
  /// when that radio is (NEWCOMER-APP-44).
  /// A group the phone copies to every radio ([copiesGroup]) is listed whatever radio is connected
  /// (NEWCOMER-APP-55). [title] is the conversation's.
  bool lists(ConversationId id, String title) => !id.isChannel || (_radioGroups?.contains(id) ?? true) || copiesGroup(id, title);

  /// Whether the group of [id], called [title], is one anyone can join by its name: its id is the one
  /// its name gives ([ChannelList.hashtagId]), so it can be put on any radio from its name alone.
  static bool copiesGroup(ConversationId id, String title) => id.isChannel && 'c:${ChannelList.hashtagId(title)}' == id.value;

  /// The setting that keeps the groups deleted in Stafett that radios still have to lose: their ids,
  /// a space between two.
  static const String deletedGroupsKey = 'chats.deleted-groups';
  Set<ConversationId> _deletedGroups = {};

  /// The names of the groups that found no free slot on the radio at the last copy, latest message
  /// first. Empty when all fitted.
  List<String> get groupsWithoutRoom => _withoutRoom;
  List<String> _withoutRoom = const [];
  Future<void> _copying = Future<void>.value();

  /// Puts the phone's groups on the radio connected, as at every start: after a group came back from
  /// the archive, was deleted, or was archived to make room. Nothing while no radio is started; a
  /// radio that fails is tried again at the next start.
  Future<void> copyGroups() => _inCopy(() async {});

  /// "Delete chat" for a group, after the store took it: the group leaves the radio connected and,
  /// at their next start, every other radio ([copyGroups]). Nothing for a person. The chat need not
  /// wait for it.
  Future<void> forgetGroup(ConversationId id) async {
    if (!id.isChannel) return;
    await _inCopy(() => _keepDeleted({..._deletedGroups, id}));
  }

  /// [first], then a copy to the radio when one is started: one at a time, in the order asked.
  Future<void> _inCopy(Future<void> Function() first) {
    final copy = _copying.then((_) async {
      await first();
      if (session.isStarted) await _quietly(_copyGroups);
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
  Future<void> _copyGroups() async {
    final kept = await store.conversations();
    final keptIds = {for (final conversation in kept) conversation.id};
    for (final slot in channels.inUse) {
      final id = ConversationId.channel(slot);
      if (_deletedGroups.contains(id) && !keptIds.contains(id)) await channels.leave(slot);
    }
    // A deleted group the phone keeps again was added again: radios keep it from now on.
    if (_deletedGroups.any(keptIds.contains)) await _keepDeleted(_deletedGroups.difference(keptIds));
    final withoutRoom = <String>[];
    for (final group in kept) {
      if (group.archived || !copiesGroup(group.id, group.title)) continue;
      // One the radio has already is given back as it is, and nothing is sent.
      try {
        await channels.joinHashtag(group.title);
      } on RadioNoRoom {
        withoutRoom.add(ChannelList.hashtagName(group.title)!);
      }
    }
    _withoutRoom = List.unmodifiable(withoutRoom);
    _tell();
  }

  /// The setting that keeps the favourites the radio does not hold: their ids, a space between two.
  static const String favouritesKey = 'people.favourites';
  Set<ConversationId> _favourites = {};

  /// Whether the person of [id] is a favourite: their contact on the radio has the favourite bit, or
  /// the phone keeps them as one.
  bool isFavourite(ConversationId id) => _favourites.contains(id) || (_contactOf(id)?.isFavourite ?? false);

  /// Makes the person of [id] a favourite, or no longer one. On the radio when they are among its
  /// contacts and it says OK; else on this phone, kept across restarts. Clearing clears both.
  Future<void> setFavourite(ConversationId id, {required bool on}) async {
    final contact = _contactOf(id);
    final onRadio = contact != null && await _quietly(() => contacts.setFavourite(contact, on: on));
    final keep = on && !onRadio;
    if (keep == _favourites.contains(id)) return;
    _favourites = keep ? {..._favourites, id} : ({..._favourites}..remove(id));
    await store.putSetting(favouritesKey, _favourites.isEmpty ? null : [for (final id in _favourites) id.value].join(' '));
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

  bool get _hasFavourite => _favourites.isNotEmpty || contacts.people.any((person) => person.isFavourite);

  Contact? _contactOf(ConversationId id) {
    for (final contact in contacts.contacts) {
      if (ConversationId.contact(contact) == id) return contact;
    }
    return null;
  }

  /// "Disconnect": closes the link on purpose, which ends a Bluetooth link's own tries, and
  /// remembers it, so that the next start of the app does not open it either. The tries from
  /// outside (`StartConnect`) end by [heldByYou]. The radio stays remembered, and it is let go also
  /// when the phone cannot save that it was.
  Future<void> disconnect() {
    _held = true;
    final before = _leaving;
    late final Future<void> mine;
    mine = _leaving = Future.wait([?before, _disconnect()]).whenComplete(() {
      if (identical(_leaving, mine)) _leaving = null;
    });
    return mine;
  }

  /// "Disconnect" on its way: it waits for a message that is just coming in.
  Future<void>? _leaving;
  bool get isLeaving => _leaving != null;

  Future<void> _disconnect() async {
    try {
      await store.putSetting(heldKey, 'on');
    } finally {
      await inbox.finish();
      await link.close();
      _tell();
    }
  }

  /// When no "Disconnect" is on its way: a link that is being let go of cannot be opened.
  Future<void> _left() async {
    while (_leaving != null) {
      try {
        await _leaving;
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
  Future<bool> connect() async {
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
    // Disconnected once more while this waited.
    if (_held) return false;
    await link.open();
    return _startSession();
  }

  /// Sends [text] on a channel and stores it. Gives the outbox's id of the message. Throws
  /// [ArgumentError] as [Outbox.sendChannel] does, and for an empty slot.
  int sendChannel(ChannelSlot channel, String text) {
    final conversation = ConversationId.channel(channel);
    final id = outbox.sendChannel(channel, text);
    _sent[id] = (conversation, channel.name);
    return id;
  }

  /// Sends [text] to one contact and stores it. Gives the outbox's id of the message. Throws
  /// [ArgumentError] as [Outbox.sendDirect] does.
  int sendDirect(Contact to, String text) {
    final id = outbox.sendDirect(to, text);
    _sent[id] = (ConversationId.contact(to), to.name);
    return id;
  }

  /// Gives the radio a new name, as [RadioSession.setName] does, and says the new status.
  Future<void> setRadioName(String name) async {
    await session.setName(name);
    _tell();
  }

  /// Stops everything and closes the store. The link stays as it is.
  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _repeaterLeaves?.cancel();
    _batteryCheck?.cancel();
    await _ownerScope.dispose();
    await _votes.dispose();
    await _region.dispose();
    await groupRegions.dispose();
    await scope.dispose();
    await outbox.dispose();
    await inbox.dispose();
    await channels.dispose();
    await contacts.dispose();
    await session.dispose();
    await attention.dispose();
    await alarm.dispose();
    await _louSettings?.dispose();
    await _louChanged.close();
    await _statuses.close();
    await _errors.close();
    await _arrivals.close();
    await store.close();
  }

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

  void _onLink(LinkState state) {
    _tell();
    if (state == LinkState.connected) _startSession();
  }

  /// One start at a time: who asks while one runs gets that one's end.
  Future<bool> _startSession() => _starting ??= _quietly(session.start).whenComplete(() => _starting = null);

  void _onStart() {
    final had = _louSettings != null;
    _batteryCheck?.cancel();
    _batteryCheck = null;
    _lou = null;
    _louSettings?.dispose();
    _louSettings = null;
    if (had && !_louChanged.isClosed) _louChanged.add(null);
    outbox.radioResends = false;
    _tell();
    _lists = () async {
      final read = await _quietly(contacts.refresh);
      // An answer can be lost on the way. Twice, and the messages wait no longer.
      if (!await _quietly(channels.read) && channels.slots.isEmpty) await _quietly(channels.read);
      inbox.release();
      await _quietly(_askLou);
      await copyGroups();
      if (read) _tidy();
    }();
  }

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
  Future<void> _askLou() async {
    final version = session.deviceInfo?.version ?? '';
    if (!isLouVersion(version)) return;
    final status = LouStatus.tryParse(await runConsole(session, 'lou'));
    if (status == null) return;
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
  Future<void> _tidy() async {
    // The start tidies when the messages are let go.
    if (inbox.isHeld || !await _quietly(inbox.drain)) return;
    _inTurn(tidier.pass);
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

  /// One piece of work with the store at a time, in the order it came.
  void _inTurn(Future<void> Function() work) {
    _work = _work.then((_) => work()).catchError((Object error) {
      if (!_errors.isClosed) _errors.add(error);
    });
  }

  /// [seen] is what was known of the message's slot when it came ([ChannelList.seen]), null for a direct one.
  Future<void> _place(IncomingMessage message, SlotSeen? seen) async {
    await _lists;
    switch (message) {
      case ChannelMessage():
        var slot = channels.channelOf(message.channelIndex, seen!);
        if (slot == null) {
          await _quietly(channels.read);
          slot = channels.channelOf(message.channelIndex, seen);
        }
        if (slot == null) {
          _unplaced++;
          return;
        }
        if (message.hops == 0) outbox.heardNearby(slot.index);
        await _keep(
          ConversationId.channel(slot),
          message,
          slot.name,
          _ways.claim(group: true, pathLength: message.pathLength, mark: slot.hash),
        );
      case DirectMessage():
        final way = _ways.claim(group: false, pathLength: message.pathLength, mark: message.senderKeyPrefix[0]);
        final unknown = ConversationId.unknownSender(message.senderKeyPrefix);
        var sender = _sender(unknown);
        if (sender == null) {
          await _quietly(contacts.refresh);
          sender = _sender(unknown);
        }
        if (sender == null) {
          await _keep(unknown, message, unknown.value.substring(2), way);
        } else {
          await _keep(ConversationId.contact(sender), message, sender.name, way);
        }
    }
  }

  Future<void> _keep(ConversationId id, IncomingMessage message, String title, HeardWay? way) async {
    // The matched packet's SNR, else the one the message frame itself carries (protocol 3); that
    // frame has no RSSI.
    if (!await store.addIncoming(id, message, title: title, hops: way?.path, snr: way?.snr ?? message.snr, rssi: way?.rssi)) return;
    if (!_arrivals.isClosed) _arrivals.add(Arrival(id, title, senderNameOf(message), message.text));
  }

  /// The contact an unknown sender's bytes belong to.
  Contact? _sender(ConversationId unknown) {
    for (final contact in contacts.contacts) {
      if (unknown.isPrefixOf(contact.publicKey)) return contact;
    }
    return null;
  }

  Future<void> _mergeKnown() async {
    for (final conversation in await store.conversations()) {
      if (!conversation.id.isUnknownSender) continue;
      final sender = _sender(conversation.id);
      if (sender != null) await store.mergeConversation(conversation.id, ConversationId.contact(sender), title: sender.name);
    }
  }

  /// Keeps a conversation for each channel in use that has none, while [autoAddChannels] is on. A
  /// group deleted in Stafett is not one of them: the radio is still to lose it.
  Future<void> _keepChannels() async {
    if (!_autoChannels) return;
    final kept = {for (final conversation in await store.conversations()) conversation.id};
    for (final slot in channels.inUse) {
      final id = ConversationId.channel(slot);
      if (!kept.contains(id) && !_deletedGroups.contains(id)) await store.keepConversation(id, title: slot.name);
    }
  }

  /// Makes the radio's channels in use [radioGroups], and keeps them when they changed.
  Future<void> _followGroups() async {
    final now = {for (final slot in channels.inUse) ConversationId.channel(slot)};
    final had = _radioGroups;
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
    for (final contact in contacts.contacts) {
      if (ConversationId.contact(contact) == id) return contact.name;
    }
    return null;
  }

  Future<void> _follow(OutgoingMessage message) async {
    final where = _sent[message.id];
    if (where == null) return;
    if (_stored.add(message.id)) {
      await store.addOutgoing(where.$1, message, title: where.$2);
    } else {
      await store.updateOutgoing(message);
    }
  }
}
