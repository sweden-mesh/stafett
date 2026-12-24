import 'dart:convert';

import '../scope/scope_controller.dart';
import 'chat_store.dart';

/// Keeps what each radio is owed across a restart (backlog NEWCOMER-APP-82): Android may end the app in the
/// seconds while the radio is lent the country's region for an advert, and the radio then gets its own back
/// the next time it connects.
///
/// Attach before the session's start. Written before the radio is lent a scope, and again when it has its own
/// back. One that was not written the second time does no harm: a radio that holds anything but the scope it
/// was lent is owed nothing.
class KeptScopeDebts {
  const KeptScopeDebts._();

  static const String settingKey = 'scope_debts';

  static Future<void> attach(ChatStore store, ScopeController controller) async {
    controller.restoreDebts(read(await store.setting(settingKey)));
    Future<void> saving = Future<void>.value();
    controller.keepDebts = () {
      final written = write(controller.debts);
      return saving = saving.catchError((Object _) {}).then((_) => store.putSetting(settingKey, written));
    };
  }

  /// Null for none, which takes the setting away.
  static String? write(Map<String, ScopeDebt> debts) => debts.isEmpty
      ? null
      : jsonEncode({
          for (final MapEntry(:key, value: owed) in debts.entries)
            key: {'scope': owed.scope, 'command': base64.encode(owed.command), 'lent': owed.lent, 'learns': owed.learns},
        });

  /// The debts in what [written] holds; an entry that is not one is left out.
  static Map<String, ScopeDebt> read(String? written) {
    final Object? all;
    try {
      all = jsonDecode(written ?? '{}');
    } on FormatException {
      return const {};
    }
    if (all is! Map<String, Object?>) return const {};
    return {
      for (final MapEntry(:key, :value) in all.entries) key: ?_debt(value),
    };
  }

  static ScopeDebt? _debt(Object? value) {
    if (value case {'scope': String? scope, 'command': String command, 'lent': String? lent, 'learns': bool learns}) {
      try {
        return (scope: scope, command: base64.decode(command), lent: lent, learns: learns);
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}
