import 'dart:async';
import 'dart:typed_data';

import '../radio/incoming_message.dart';
import '../radio/outbox.dart';
import 'chat_store.dart';

class _Kept {
  _Kept(this.title);

  String title;
  int? lastMessageAt;
  int unread = 0;
  bool muted = false;
  int? mutedUntil;
  bool archived = false;
}

/// The store in memory, for tests of what stands on it. It follows the same rules as the SQLite
/// store (the same tests run against both) and forgets everything when it is let go.
class MemoryChatStore implements ChatStore {
  MemoryChatStore({DateTime Function() now = DateTime.now}) : _now = now;

  final DateTime Function() _now;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  final Map<ConversationId, _Kept> _conversations = {};
  /// By id, in the order stored.
  final Map<int, StoredMessage> _messages = {};
  int _lastId = 0;
  final Map<(String, int), int> _byOutboxId = {};
  final Map<String, String> _settings = {};

  /// By key and then name: the first and the last seen.
  final Map<(String, String), (DateTime, DateTime)> _names = {};

  /// By key.
  final Map<String, KeptContact> _contacts = {};

  @override
  Stream<void> get changes => _changes.stream;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  _Kept _keep(ConversationId id, String title) => (_conversations[id] ??= _Kept(title))..title = title;

  Conversation _conversation(ConversationId id, _Kept kept) {
    final muted = muteHolds(kept.muted, kept.mutedUntil, _now());
    return Conversation(
      id: id,
      title: kept.title,
      lastMessageAt: kept.lastMessageAt == null ? null : DateTime.fromMillisecondsSinceEpoch(kept.lastMessageAt!),
      unread: kept.unread,
      muted: muted,
      mutedUntil: muted && kept.mutedUntil != null ? DateTime.fromMillisecondsSinceEpoch(kept.mutedUntil!) : null,
      archived: kept.archived,
    );
  }

  @override
  Future<void> keepConversation(ConversationId id, {required String title}) async {
    _keep(id, title);
    _changed();
  }

  @override
  Future<List<Conversation>> conversations() async {
    final all = [for (final entry in _conversations.entries) _conversation(entry.key, entry.value)];
    all.sort((a, b) {
      final at = a.lastMessageAt, bt = b.lastMessageAt;
      if (at == null || bt == null) {
        if (at != null) return -1;
        if (bt != null) return 1;
      } else if (at != bt) {
        return bt.compareTo(at);
      }
      return a.id.value.compareTo(b.id.value);
    });
    return all;
  }

  @override
  Future<Conversation?> conversation(ConversationId id) async {
    final kept = _conversations[id];
    return kept == null ? null : _conversation(id, kept);
  }

  @override
  Future<List<StoredMessage>> messages(ConversationId id, {int limit = 100, int? before}) async {
    final found = [
      for (final message in _messages.values)
        if (message.conversation == id && (before == null || message.id < before)) message,
    ];
    return found.sublist(found.length > limit ? found.length - limit : 0);
  }

  @override
  Future<List<StoredMessage>> sentAt(ConversationId id, int senderTime) async => [
    for (final message in _messages.values)
      if (message.outgoing && message.conversation == id && message.senderTime == senderTime) message,
  ];

  @override
  Future<bool> addIncoming(
    ConversationId id,
    IncomingMessage message, {
    required String title,
    Uint8List? hops,
    double? snr,
    int? rssi,
    String? radio,
  }) async {
    checkKind(id, channelMessage: message is ChannelMessage);
    checkRadio(radio);
    final kept = _keep(id, title);
    final name = senderNameOf(message);
    final again = _messages.values.any(
      (m) =>
          !m.outgoing &&
          m.conversation == id &&
          m.senderName == name &&
          m.senderTime == message.senderTime &&
          m.text == message.text,
    );
    if (again) return false;
    final at = _now();
    final stored = ++_lastId;
    _messages[stored] = StoredMessage(
        id: stored,
        conversation: id,
        outgoing: false,
        text: message.text,
        senderName: name,
        senderTime: message.senderTime,
        localTime: at,
        state: null,
        attempts: 0,
        pathLength: message.pathLength,
        hops: hops,
        snr: snr,
        rssi: rssi,
        radio: radio,
    );
    kept.lastMessageAt = at.millisecondsSinceEpoch;
    kept.unread++;
    kept.archived = false;
    _changed();
    return true;
  }

  @override
  Future<int> addOutgoing(ConversationId id, OutgoingMessage message, {required String title, String outbox = '', String? radio, String? sentFrom}) async {
    checkKind(id, channelMessage: message.isChannel);
    checkRadio(radio);
    final known = _byOutboxId[(outbox, message.id)];
    if (known != null) return known;
    final kept = _keep(id, title);
    final at = _now();
    final stored = StoredMessage(
      id: ++_lastId,
      conversation: id,
      outgoing: true,
      text: message.text,
      senderName: null,
      senderTime: message.senderTime,
      localTime: at,
      state: message.state,
      attempts: message.attempts,
      radio: radio,
      sentFrom: sentFrom,
    );
    _messages[stored.id] = stored;
    _byOutboxId[(outbox, message.id)] = stored.id;
    kept.lastMessageAt = at.millisecondsSinceEpoch;
    _changed();
    return stored.id;
  }

  StoredMessage _copy(StoredMessage old, {ConversationId? conversation, DeliveryState? state, int? attempts, String? radio}) => StoredMessage(
    id: old.id,
    conversation: conversation ?? old.conversation,
    outgoing: old.outgoing,
    text: old.text,
    senderName: old.senderName,
    senderTime: old.senderTime,
    localTime: old.localTime,
    state: state ?? old.state,
    attempts: attempts ?? old.attempts,
    pathLength: old.pathLength,
    hops: old.hops,
    snr: old.snr,
    rssi: old.rssi,
    radio: old.radio ?? radio,
    sentFrom: old.sentFrom,
  );

  void _restate(int id, DeliveryState state, int attempts, {String? radio}) {
    _messages[id] = _copy(_messages[id]!, state: state, attempts: attempts, radio: radio);
  }

  @override
  Future<bool> updateOutgoing(OutgoingMessage message, {String outbox = '', String? radio}) async {
    checkRadio(radio);
    final id = _byOutboxId[(outbox, message.id)];
    if (id == null) return false;
    _restate(id, message.state, message.attempts, radio: radio);
    _changed();
    return true;
  }

  @override
  Future<int> settleOutgoing({String? outbox}) async {
    var settled = 0;
    final gone = [
      for (final key in _byOutboxId.keys)
        if (outbox == null || key.$1 == outbox) key,
    ];
    for (final key in gone) {
      final id = _byOutboxId.remove(key)!;
      final message = _messages[id]!;
      if (!unsettledStates.contains(message.state)) continue;
      _restate(id, DeliveryState.notConfirmed, message.attempts);
      settled++;
    }
    if (settled > 0) _changed();
    return settled;
  }

  @override
  Future<bool> mergeConversation(ConversationId from, ConversationId into, {required String title}) async {
    checkMerge(from, into);
    final old = _conversations[from];
    if (old == null) return false;
    final kept = _keep(into, title);
    bool same(StoredMessage a, StoredMessage b) => a.senderName == b.senderName && a.senderTime == b.senderTime && a.text == b.text;
    final there = [..._messages.values.where((m) => m.conversation == into && !m.outgoing)];
    for (final message in _messages.values.where((m) => m.conversation == from).toList()) {
      if (!message.outgoing && there.any((m) => same(m, message))) {
        _messages.remove(message.id);
      } else {
        _messages[message.id] = _copy(message, conversation: into);
      }
    }
    kept.unread += old.unread;
    final (muted, until) = mergedMute((old.muted, old.mutedUntil), (kept.muted, kept.mutedUntil), _now());
    kept
      ..muted = muted
      ..mutedUntil = until;
    final a = old.lastMessageAt, b = kept.lastMessageAt;
    kept.lastMessageAt = a == null || (b != null && b > a) ? b : a;
    _conversations.remove(from);
    _changed();
    return true;
  }

  @override
  Future<void> markRead(ConversationId id) async {
    final kept = _conversations[id];
    if (kept == null || kept.unread == 0) return;
    kept.unread = 0;
    _changed();
  }

  @override
  Future<void> setMuted(ConversationId id, {required bool muted, DateTime? until}) async {
    final kept = _conversations[id];
    final end = until?.millisecondsSinceEpoch;
    if (kept == null || (kept.muted == muted && kept.mutedUntil == end)) return;
    kept.muted = muted;
    kept.mutedUntil = end;
    _changed();
  }

  @override
  Future<void> setArchived(ConversationId id, {required bool archived}) async {
    final kept = _conversations[id];
    if (kept == null || kept.archived == archived) return;
    kept.archived = archived;
    _changed();
  }

  @override
  Future<bool> deleteConversation(ConversationId id) async {
    if (_conversations.remove(id) == null) return false;
    _messages.removeWhere((_, message) => message.conversation == id);
    // A later report of the outbox for a message that is gone finds nothing.
    _byOutboxId.removeWhere((_, stored) => !_messages.containsKey(stored));
    _changed();
    return true;
  }

  @override
  Future<List<KeptName>> keptNames() async {
    final all = [
      for (final MapEntry(key: (key, name), value: (first, last)) in _names.entries)
        KeptName(key: key, name: name, firstSeen: first, lastSeen: last),
    ];
    all.sort((a, b) {
      final byKey = a.key.compareTo(b.key);
      if (byKey != 0) return byKey;
      final byFirst = a.firstSeen.compareTo(b.firstSeen);
      return byFirst != 0 ? byFirst : a.name.compareTo(b.name);
    });
    return all;
  }

  @override
  Future<bool> keepName(String key, String name, DateTime at) async {
    checkNameKey(key);
    final kept = _names[(key, name)];
    _names[(key, name)] = (kept?.$1 ?? at, at);
    _changed();
    return kept == null;
  }

  @override
  Future<List<KeptContact>> keptContacts() async => [
    for (final key in _contacts.keys.toList()..sort()) _contacts[key]!.heldBy({..._contacts[key]!.radios}),
  ];

  @override
  Future<void> keepContacts(String radio, {required List<KeptContact> put, required List<String> gone}) async {
    checkNameKey(radio);
    for (final contact in put) {
      checkNameKey(contact.key);
    }
    for (final contact in put) {
      _contacts[contact.key] = contact.heldBy({...?_contacts[contact.key]?.radios, radio});
    }
    for (final key in gone) {
      _contacts[key]?.radios.remove(radio);
    }
    if (gone.isNotEmpty) {
      final chats = {for (final id in _conversations.keys) id.value};
      _contacts.removeWhere((key, contact) => contact.radios.isEmpty && !chats.contains('d:$key'));
    }
  }

  @override
  Future<String?> setting(String key) async => _settings[key];

  @override
  Future<void> putSetting(String key, String? value) async {
    if (value == null) {
      _settings.remove(key);
    } else {
      _settings[key] = value;
    }
    _changed();
  }

  @override
  Future<void> close() => _changes.close();
}
