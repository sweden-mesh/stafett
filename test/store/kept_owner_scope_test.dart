import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/kept_owner_scope.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../scope/scope_controller_test.dart' show announcement, bench, cmdGetScope, cmdSetScope, setScope;

/// A store that counts its saves of settings.
class CountingStore extends MemoryChatStore {
  final List<String?> puts = [];

  @override
  Future<void> putSetting(String key, String? value) {
    puts.add(value);
    return super.putSetting(key, value);
  }
}

void main() {
  test('a saved name is in the controller before the start, so the first scope the radio gets is the owner\'s', () async {
    final store = CountingStore();
    await store.saveOwnerScope(OwnerScope.named('se-jkp'));
    store.puts.clear();
    final b = bench(country: 'SE');
    final kept = await KeptOwnerScope.attach(store, b.controller);
    expect(b.controller.choice, const ScopeChoice('se-jkp', ScopeSource.chosen));
    expect(kept.ownerScope, OwnerScope.named('se-jkp'));
    await b.start();
    expect(b.scopeCommands, [[cmdGetScope], setScope('se-jkp')], reason: 'never the country\'s first');
    await kept.saved;
    expect(store.puts, isEmpty, reason: 'loading does not save');
    await kept.dispose();
  });

  test('a saved "no scope" keeps the country\'s scope off the radio', () async {
    final store = MemoryChatStore();
    await store.saveOwnerScope(const OwnerScope.noScope());
    final b = bench(country: 'SE');
    await KeptOwnerScope.attach(store, b.controller);
    await b.start();
    expect(b.controller.choice, const ScopeChoice(null, ScopeSource.chosen));
    expect(b.sets, isEmpty);
  });

  test('with nothing saved the choice is automatic', () async {
    final store = CountingStore();
    final b = bench(country: 'SE');
    final kept = await KeptOwnerScope.attach(store, b.controller);
    await b.start();
    expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
    expect(kept.ownerScope, const OwnerScope.automatic());
    await kept.saved;
    expect(store.puts, isEmpty);
  });

  test('each choice of the owner is saved, and a new controller starts with it', () async {
    final store = CountingStore();
    final b = bench(country: 'SE');
    final kept = await KeptOwnerScope.attach(store, b.controller);
    await b.start();

    Future<void> settled() async {
      await pumpEventQueue();
      await kept.saved;
    }

    b.controller.chooseScope('#SE-JKP');
    await settled();
    expect(await store.loadOwnerScope(), OwnerScope.named('se-jkp'));
    expect(kept.ownerScope, OwnerScope.named('se-jkp'));
    b.controller.chooseNoScope();
    await settled();
    expect(await store.loadOwnerScope(), const OwnerScope.noScope());
    b.controller.chooseAutomatic();
    await settled();
    expect(await store.loadOwnerScope(), const OwnerScope.automatic());
    // The owner pins the scope that is in use already: the scope is the same, the choice is new.
    b.controller.chooseScope('se');
    await settled();
    expect(await store.loadOwnerScope(), OwnerScope.named('se'));
    expect(store.puts, ['scope:se-jkp', 'none', 'automatic', 'scope:se']);

    final next = bench(country: 'SE');
    await KeptOwnerScope.attach(store, next.controller);
    expect(next.controller.choice, const ScopeChoice('se', ScopeSource.chosen));
  });

  test('choices made quickly are saved in order: the last one is what is kept', () async {
    final store = CountingStore();
    final b = bench();
    final kept = await KeptOwnerScope.attach(store, b.controller);
    b.controller.chooseScope('a');
    b.controller.chooseScope('b');
    b.controller.chooseNoScope();
    b.controller.chooseScope('c');
    await pumpEventQueue();
    await kept.saved;
    expect(store.puts, ['scope:a', 'scope:b', 'none', 'scope:c']);
    expect(await store.loadOwnerScope(), OwnerScope.named('c'));
  });

  test('a change the app makes by itself saves nothing, and choosing the same again saves nothing', () async {
    final store = CountingStore();
    final b = bench(country: 'SE');
    final kept = await KeptOwnerScope.attach(store, b.controller);
    await b.start();
    await b.hear(announcement('jkp'));
    expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
    await kept.saved;
    expect(store.puts, isEmpty);
    b.controller.chooseScope('jkp');
    b.controller.chooseScope('jkp');
    await pumpEventQueue();
    await kept.saved;
    expect(store.puts, ['scope:jkp']);
  });

  test('put away, it saves nothing more', () async {
    final store = CountingStore();
    final b = bench();
    final kept = await KeptOwnerScope.attach(store, b.controller);
    await kept.dispose();
    b.controller.chooseScope('se');
    await pumpEventQueue();
    expect(store.puts, isEmpty);
    expect(b.sets, isEmpty);
    expect(cmdSetScope, 63);
  });
}
