import 'dart:async';

import '../radio/incoming_message.dart';
import '../radio/outbox.dart';
import 'chat_store.dart';

class _Kept {
  _Kept(this.title);

  String title;
  int? lastMessageAt;
  int unread = 0;
}

/// The store in memory, for tests of what stands on it. It follows the same rules as the SQLite
/// store (the same tests run against both) and forgets everything when it is let go.
class MemoryChatStore implements ChatStore {
  MemoryChatStore({DateTime Function() now = DateTime.now}) : _now = now;

  final DateTime Function() _now;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  final Map<ConversationId, _Kept> _conversations = {};
  final List<StoredMessage> _messages = [];
  final Map<int, int> _byOutboxId = {};
  final Map<String, String> _settings = {};

  @override
  Stream<void> get changes => _changes.stream;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  _Kept _keep(ConversationId id, String title) => (_conversations[id] ??= _Kept(title))..title = title;

  Conversation _conversation(ConversationId id, _Kept kept) => Conversation(
    id: id,
    title: kept.title,
    lastMessageAt: kept.lastMessageAt == null ? null : DateTime.fromMillisecondsSinceEpoch(kept.lastMessageAt!),
    unread: kept.unread,
  );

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
      for (final message in _messages)
        if (message.conversation == id && (before == null || message.id < before)) message,
    ];
    return found.sublist(found.length > limit ? found.length - limit : 0);
  }

  @override
  Future<bool> addIncoming(ConversationId id, IncomingMessage message, {required String title}) async {
    checkKind(id, channelMessage: message is ChannelMessage);
    final kept = _keep(id, title);
    final name = senderNameOf(message);
    final again = _messages.any(
      (m) =>
          !m.outgoing &&
          m.conversation == id &&
          m.senderName == name &&
          m.senderTime == message.senderTime &&
          m.text == message.text,
    );
    if (again) return false;
    final at = _now();
    _messages.add(
      StoredMessage(
        id: _messages.length + 1,
        conversation: id,
        outgoing: false,
        text: message.text,
        senderName: name,
        senderTime: message.senderTime,
        localTime: at,
        state: null,
        attempts: 0,
      ),
    );
    kept.lastMessageAt = at.millisecondsSinceEpoch;
    kept.unread++;
    _changed();
    return true;
  }

  @override
  Future<int> addOutgoing(ConversationId id, OutgoingMessage message, {required String title}) async {
    checkKind(id, channelMessage: message.isChannel);
    final known = _byOutboxId[message.id];
    if (known != null) return known;
    final kept = _keep(id, title);
    final at = _now();
    final stored = StoredMessage(
      id: _messages.length + 1,
      conversation: id,
      outgoing: true,
      text: message.text,
      senderName: null,
      senderTime: message.senderTime,
      localTime: at,
      state: message.state,
      attempts: message.attempts,
    );
    _messages.add(stored);
    _byOutboxId[message.id] = stored.id;
    kept.lastMessageAt = at.millisecondsSinceEpoch;
    _changed();
    return stored.id;
  }

  void _restate(int id, DeliveryState state, int attempts) {
    final old = _messages[id - 1];
    _messages[id - 1] = StoredMessage(
      id: old.id,
      conversation: old.conversation,
      outgoing: true,
      text: old.text,
      senderName: null,
      senderTime: old.senderTime,
      localTime: old.localTime,
      state: state,
      attempts: attempts,
    );
  }

  @override
  Future<bool> updateOutgoing(OutgoingMessage message) async {
    final id = _byOutboxId[message.id];
    if (id == null) return false;
    _restate(id, message.state, message.attempts);
    _changed();
    return true;
  }

  @override
  Future<int> settleOutgoing() async {
    var settled = 0;
    for (final id in _byOutboxId.values) {
      final message = _messages[id - 1];
      if (!unsettledStates.contains(message.state)) continue;
      _restate(id, DeliveryState.notConfirmed, message.attempts);
      settled++;
    }
    _byOutboxId.clear();
    if (settled > 0) _changed();
    return settled;
  }

  @override
  Future<void> markRead(ConversationId id) async {
    final kept = _conversations[id];
    if (kept == null || kept.unread == 0) return;
    kept.unread = 0;
    _changed();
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
