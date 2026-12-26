import 'dart:async';
import 'dart:convert';

import '../scope/scope_controller.dart';
import 'chat_store.dart';

/// Keeps the region learned across a restart, with the time it was last confirmed (operator
/// 2026-12-19): the region the repeaters' majority chose, or one the radio learned that the app
/// believed. Before, a restart more than 30 minutes after the last announcement fell back to the
/// country's region, which the operator found not intuitive.
///
/// - [attach] gives it to the controller before the session's start, with no time limit, so the
///   radio is first given that region;
/// - every change of the choice and every announcement taken in saves it when it, or the time it was
///   confirmed, is not what was saved last. A region dropped (two sends no repeater passed on) is
///   saved as none. A few bytes in the settings; nothing is sent to the radio or the air.
class KeptRegion {
  KeptRegion._(this._store, this._controller, this._saves);

  static const String settingKey = 'learned_region';

  static Future<KeptRegion> attach(ChatStore store, ScopeController controller, {bool Function() saves = _always}) async {
    final kept = KeptRegion._(store, controller, saves);
    final written = await store.setting(settingKey);
    final region = read(written);
    if (region != null) controller.restoreLearned(region.$1, region.$2);
    kept._last = written;
    kept._subscriptions = [
      controller.choices.listen((_) => kept._save()),
      controller.heard.listen((_) => kept._save()),
    ];
    return kept;
  }

  /// The region and the time in what [written] holds; null for anything else.
  static (String, int)? read(String? written) {
    if (written == null) return null;
    try {
      final json = jsonDecode(written);
      if (json is! Map) return null;
      final g = json['g'], t = json['t'];
      return g is String && t is int ? (g, t) : null;
    } on FormatException {
      return null;
    }
  }

  static String? write(String? region, int? at) => region == null || at == null ? null : jsonEncode({'g': region, 't': at});

  final ChatStore _store;
  final ScopeController _controller;

  /// Whether this radio's is the one to keep now: with several radios only the one in use saves.
  final bool Function() _saves;
  static bool _always() => true;
  late final List<StreamSubscription<void>> _subscriptions;
  String? _last;

  /// The latest save failed.
  bool _lost = false;
  Future<void> _saving = Future<void>.value();

  /// Ends when every save asked for so far is in the store.
  Future<void> get saved => _saving;

  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _saving;
  }

  /// This radio became the one in use: its region is the one to keep, whatever another wrote meanwhile.
  void takeOver() => _save(always: true);

  void _save({bool always = false}) {
    if (!_saves()) return;
    final (region, at) = _controller.learnedRegion;
    final written = write(region, at);
    if (written == _last && !_lost && !always) return;
    _lost = false;
    _last = written;
    // One that fails is written at the next call, also when nothing has changed by then.
    _saving = _saving.then((_) => _store.putSetting(settingKey, written)).catchError((Object _) {
      _lost = true;
    });
  }
}
