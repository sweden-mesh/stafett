import '../radio/channel_list.dart';
import '../radio/group_link.dart';
import '../store/chat_store.dart';
import 'secrets.dart';

/// The keys of the owner's private groups, so that a new radio, or one that was reset, gets them back
/// (NEWCOMER-APP-9r). The keys are in [Secrets] only: encrypted, on this phone, in no backup. The app's
/// database has only which groups there are keys for ([keptKey]), and an id tells nothing of its key.
/// A key goes nowhere but to a radio, and is in no error and no text this class gives.
///
/// The rules:
/// - a key is kept while the phone keeps the group's chat, archived or not, and goes with it ([forget]);
/// - the id is noted before its key is written, and struck only when the phone says that the key is gone. So whenever the
///   app is cut off, [tidy] finds every key whose chat is gone;
/// - one thing at a time, in the order asked: a key that is being written is gone after a [forget].
class GroupKeys {
  GroupKeys._(this._store, this._secrets, this._ids);

  /// The setting with the ids of the groups that have a key here, a space between two.
  static const String keptKey = 'chats.group-keys';

  static Future<GroupKeys> load(ChatStore store, Secrets secrets) async {
    final kept = await store.setting(keptKey);
    return GroupKeys._(store, secrets, {
      for (final id in (kept ?? '').split(' '))
        if (id.isNotEmpty) ConversationId.parse(id),
    });
  }

  final ChatStore _store;
  final Secrets _secrets;
  Set<ConversationId> _ids;

  /// The names under which this run wrote or found the keys: the same one is not written again.
  final Map<ConversationId, String> _names = {};
  Future<void> _turn = Future<void>.value();

  /// The groups whose key could not be opened when it was last asked for.
  final Set<ConversationId> _shut = {};

  /// Whether the phone has the key of the group of [id], and could open it if it was asked for.
  bool has(ConversationId id) => _ids.contains(id) && !_shut.contains(id);

  static String _secretName(ConversationId id) => 'group.${id.value}';

  /// The name and key of the group of [id]. Null when the phone has none, or cannot open it.
  Future<GroupLink?> read(ConversationId id) async {
    if (!_ids.contains(id)) return null;
    final text = await _secrets.read(_secretName(id));
    final group = text == null ? null : GroupLink.tryParse(text);
    if (group != null && 'c:${ChannelList.idOf(group.secret)}' == id.value) {
      _shut.remove(id);
      return group;
    }
    _shut.add(id);
    return null;
  }

  /// Keeps the keys of the private groups among [slots] whose chats the phone keeps.
  Future<void> keep(Iterable<ChannelSlot> slots) => _inTurn(() async {
    final groups = {
      for (final slot in slots) ConversationId.channel(slot): ?slot.invitation,
    }..removeWhere((id, group) => _names[id] == group.name);
    if (groups.isEmpty) return;
    final chats = {for (final chat in await _store.conversations()) chat.id};
    for (final MapEntry(key: id, value: group) in groups.entries) {
      if (!chats.contains(id)) continue;
      final had = _ids.contains(id);
      if ((await read(id))?.name != group.name) {
        if (!had) await _note({..._ids, id});
        await _secrets.write(_secretName(id), group.link);
        // A phone that cannot keep it says nothing. One that had it may open it another time.
        if ((await read(id))?.name != group.name) {
          if (!had) await _drop(id);
          continue;
        }
      }
      _names[id] = group.name;
    }
  });

  /// The key of the group of [id] leaves the phone.
  Future<void> forget(ConversationId id) => _inTurn(() => _drop(id));

  /// Takes away the keys whose chats are gone: a deletion that was cut off, or that failed.
  Future<void> tidy() => _inTurn(() async {
    if (_ids.isEmpty) return;
    final chats = {for (final chat in await _store.conversations()) chat.id};
    for (final id in _ids.difference(chats)) {
      await _drop(id);
    }
  });

  Future<void> _drop(ConversationId id) async {
    _names.remove(id);
    if (await _secrets.delete(_secretName(id)) && _ids.contains(id)) await _note({..._ids}..remove(id));
  }

  Future<void> _note(Set<ConversationId> ids) async {
    await _store.putSetting(keptKey, ids.isEmpty ? null : [for (final id in ids) id.value].join(' '));
    _ids = ids;
  }

  Future<void> _inTurn(Future<void> Function() job) {
    final done = _turn.then((_) => job());
    _turn = done.catchError((_) {});
    return done;
  }
}
