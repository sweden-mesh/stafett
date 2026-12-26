import 'dart:async';
import 'dart:convert';

import '../scope/group_region.dart';
import 'chat_store.dart';

/// What the person chose for each group's region (backlog NEWCOMER-APP-15), kept across restarts.
///
/// - one setting holds them all, a map from the conversation's id to [GroupRegion.written]; a group
///   with nothing chosen (automatic) is not in it. No table and no new schema version: a group's
///   choice is a few bytes, and it outlives a deleted chat as the group outlives it on the radio;
/// - [load] reads it once, at the app's open, so that [of] answers at once at every send;
/// - [set] changes it in memory at once and saves it, one save at a time, in the order chosen.
class KeptGroupRegions {
  KeptGroupRegions._(this._store, this._chosen);

  static const String settingKey = 'scope.groups';

  static Future<KeptGroupRegions> load(ChatStore store) async => KeptGroupRegions._(store, read(await store.setting(settingKey)));

  /// The choices in what [written] holds; none for anything else.
  static Map<String, GroupRegion> read(String? written) {
    if (written == null) return {};
    try {
      final map = jsonDecode(written);
      if (map is! Map) return {};
      return {
        for (final e in map.entries)
          if (e.key is String && !GroupRegion.read(e.value).isAutomatic) e.key as String: GroupRegion.read(e.value),
      };
    } on FormatException {
      return {};
    }
  }

  static String? write(Map<String, GroupRegion> chosen) =>
      chosen.isEmpty ? null : jsonEncode({for (final e in chosen.entries) e.key: e.value.written});

  final ChatStore _store;
  final Map<String, GroupRegion> _chosen;
  final StreamController<ConversationId> _changes = StreamController<ConversationId>.broadcast();
  Future<void> _saving = Future<void>.value();

  /// The latest save failed.
  bool _lost = false;

  /// The group whose choice changed, at every change.
  Stream<ConversationId> get changes => _changes.stream;

  /// Ends when every save asked for so far is in the store.
  Future<void> get saved => _saving;

  /// What was chosen for [group]: automatic when nothing was.
  GroupRegion of(ConversationId group) => _chosen[group.value] ?? const GroupRegion.automatic();

  /// Keeps [region] as [group]'s choice. Nothing is saved when it is the choice already. A save that fails
  /// is made again at the next call, whichever group that is for.
  void set(ConversationId group, GroupRegion region) {
    if (of(group) == region && !_lost) return;
    _lost = false;
    if (region.isAutomatic) {
      _chosen.remove(group.value);
    } else {
      _chosen[group.value] = region;
    }
    final written = write(_chosen);
    _saving = _saving.then((_) => _store.putSetting(settingKey, written)).catchError((Object _) {
      _lost = true;
    });
    if (!_changes.isClosed) _changes.add(group);
  }

  Future<void> dispose() async {
    await _saving;
    await _changes.close();
  }
}
