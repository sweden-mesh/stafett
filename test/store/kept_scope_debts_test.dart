import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/link/no_link.dart';
import 'package:stafett/src/scope/scope_controller.dart';
import 'package:stafett/src/store/kept_scope_debts.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

void main() {
  final ScopeDebt ost = (scope: 'ost', command: Uint8List.fromList([63, 1, 255]), lent: 'se', learns: true);
  final ScopeDebt none = (scope: null, command: Uint8List.fromList([63]), lent: null, learns: false);

  test('what is written is read back, with none as none', () {
    final back = KeptScopeDebts.read(KeptScopeDebts.write({'a': ost, 'b': none}));
    expect(back.keys, ['a', 'b']);
    expect((back['a']!.scope, back['a']!.lent, back['a']!.learns), ('ost', 'se', true));
    expect((back['b']!.scope, back['b']!.lent, back['b']!.learns), (null, null, false));
    expect([back['a']!.command, back['b']!.command], [ost.command, none.command]);
  });

  test('the app takes back what a radio is owed when it opens, and keeps what it owes after that', () async {
    final store = MemoryChatStore();
    await store.putSetting(KeptScopeDebts.settingKey, KeptScopeDebts.write({'a': ost}));
    final app = await AppState.open(NoLink(), store);
    addTearDown(app.dispose);
    expect(app.scope.debts.keys, ['a']);
    app.scope.restoreDebts({'b': none});
    await app.scope.keepDebts!();
    expect(KeptScopeDebts.read(await store.setting(KeptScopeDebts.settingKey)).keys, ['a', 'b']);
  });

  test('nothing owed takes the setting away', () => expect(KeptScopeDebts.write(const {}), isNull));

  for (final written in [null, '', 'no json', '[]', '3', '{"a":1}', '{"a":{"scope":"ost"}}',
      '{"a":{"scope":"ost","command":"%%%","lent":null,"learns":true}}', '{"a":{"scope":"ost","command":"PwE=","lent":null,"learns":1}}']) {
    test('nothing is owed for a setting that holds $written', () => expect(KeptScopeDebts.read(written), isEmpty));
  }

  test('an entry that can not be read does not take the others with it', () {
    expect(KeptScopeDebts.read('{"a":1,"b":{"scope":null,"command":"Pw==","lent":"se","learns":true}}').keys, ['b']);
  });
}
