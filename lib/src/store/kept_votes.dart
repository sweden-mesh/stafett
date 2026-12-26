import 'dart:async';
import 'dart:convert';

import '../scope/scope_controller.dart';
import '../scope/scope_engine.dart';
import 'chat_store.dart';

/// Keeps the region announcements the app heard across a restart (operator 2026-12-19, backlog
/// NEWCOMER-APP-11): before, a restart emptied the vote and the app fell back to the country's
/// region until the repeaters announced again, up to ten minutes later.
///
/// - [attach] gives the controller the kept votes; those younger than the vote window (30 minutes)
///   count, at the times they were heard. Attach before the session's start, like the owner's
///   choice, so the radio is first given the region the votes elect;
/// - every announcement taken in saves the votes that still count, one save at a time. A few hundred
///   bytes in the settings; nothing is sent to the radio or the air.
class KeptVotes {
  KeptVotes._(this._store, this._controller, this._saves);

  static const String settingKey = 'heard_votes';

  static Future<KeptVotes> attach(ChatStore store, ScopeController controller, {bool Function() saves = _always}) async {
    final kept = KeptVotes._(store, controller, saves);
    controller.restoreVotes(read(await store.setting(settingKey)));
    kept._subscription = controller.heard.listen((_) => kept._save());
    return kept;
  }

  /// The votes in what [written] holds; nothing for anything else.
  static List<HeardVote> read(String? written) {
    if (written == null) return const [];
    try {
      final list = jsonDecode(written);
      if (list is! List) return const [];
      return [for (final v in list.map(HeardVote.fromJson)) ?v];
    } on FormatException {
      return const [];
    }
  }

  static String write(List<HeardVote> votes) => jsonEncode([for (final v in votes) v.toJson()]);

  final ChatStore _store;
  final ScopeController _controller;

  /// Whether this radio's is the one to keep now: with several radios only the one in use saves.
  final bool Function() _saves;
  static bool _always() => true;
  late final StreamSubscription<void> _subscription;
  Future<void> _saving = Future<void>.value();

  /// Ends when every save asked for so far is in the store.
  Future<void> get saved => _saving;

  Future<void> dispose() async {
    await _subscription.cancel();
    await _saving;
  }

  /// One that fails is left: the next has everything again.
  void _save() {
    if (!_saves()) return;
    final written = write(_controller.heardVotes());
    _saving = _saving.then((_) => _store.putSetting(settingKey, written)).catchError((Object _) {});
  }
}
