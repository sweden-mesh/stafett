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

/// A store on a full phone, while [full].
class _FullStore extends MemoryChatStore {
  bool full = true;

  @override
  Future<void> putSetting(String key, String? value) async {
    if (full) throw StateError('the disk is full');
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

  test('with two radios each choice is on both, and none comes back from the other', () async {
    final store = CountingStore();
    final one = bench(), two = bench();
    final kept = await KeptOwnerScope.attach(store, one.controller);
    kept.follow(two.controller);
    one.controller.chooseScope('a');
    one.controller.chooseScope('b');
    await pumpEventQueue();
    expect((one.controller.choice.scope, two.controller.choice.scope), ('b', 'b'));
    two.controller.chooseScope('c');
    two.controller.letRadioDecide();
    await pumpEventQueue();
    expect((one.controller.radioDecides, two.controller.radioDecides), (true, true));
    await kept.saved;
    expect(store.puts, ['scope:b', 'radio'], reason: 'one already changed again is not worth a save');
  });

  test('a choice on one radio, and at once another on the other: the last one is what both have', () async {
    final store = CountingStore();
    final one = bench(), two = bench();
    final kept = await KeptOwnerScope.attach(store, one.controller);
    kept.follow(two.controller);
    one.controller.chooseScope('a');
    await Future<void>.value();
    one.controller.chooseScope('b');
    await pumpEventQueue();
    await kept.saved;
    expect((one.controller.choice.scope, two.controller.choice.scope), ('b', 'b'));
    expect(store.puts.last, 'scope:b');
    expect(store.puts.toSet(), hasLength(store.puts.length), reason: 'nothing goes back and forth');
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

  test('"the radio decides" is saved, and a new controller starts with it: the country\'s scope never goes out', () async {
    final store = CountingStore();
    final b = bench(country: 'SE');
    final kept = await KeptOwnerScope.attach(store, b.controller);
    b.onGet = [[28, ...'se'.codeUnits, ...List.filled(29 + 16, 0), 0]];
    await b.start();
    b.controller.letRadioDecide();
    await pumpEventQueue();
    await kept.saved;
    expect(store.puts, ['radio']);
    expect(kept.ownerScope, const OwnerScope.radioDecides());

    final next = bench(country: 'SE');
    final again = await KeptOwnerScope.attach(store, next.controller);
    expect(next.controller.radioDecides, isTrue);
    next.onGet = [[28, ...'ost'.codeUnits, ...List.filled(28 + 16, 0), 0]];
    await next.start();
    expect(next.sets.first, setScope('<auto>'));
    expect(next.sets, isNot(contains(setScope('se'))));
    await again.saved;
    expect(store.puts, ['radio'], reason: 'loading does not save');
  });

  test('saved "the radio decides" on a radio that cannot: automatic meanwhile, and the saved choice stays', () async {
    final store = CountingStore();
    await store.saveOwnerScope(const OwnerScope.radioDecides());
    store.puts.clear();
    final b = bench(country: 'SE');
    final kept = await KeptOwnerScope.attach(store, b.controller);
    await b.start();
    expect(b.sets, [setScope('se')]);
    await b.hear(announcement('jkp'));
    expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
    await kept.saved;
    expect(store.puts, isEmpty);
    expect(kept.ownerScope, const OwnerScope.radioDecides());
    // The owner chooses something else on this radio: that is saved.
    b.controller.chooseNoScope();
    await pumpEventQueue();
    await kept.saved;
    expect(store.puts, ['none']);
  });

  test('what the radio holds is not the owner\'s choice: it changes and nothing is saved', () async {
    final store = CountingStore();
    await store.saveOwnerScope(const OwnerScope.radioDecides());
    store.puts.clear();
    final b = bench();
    final kept = await KeptOwnerScope.attach(store, b.controller);
    b.onGet = [[28, ...'ost'.codeUnits, ...List.filled(28 + 16, 0), 1]];
    await b.start();
    expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.radio));
    await kept.saved;
    expect(store.puts, isEmpty);
    b.controller.chooseAutomatic();
    await pumpEventQueue();
    await kept.saved;
    expect(store.puts, ['automatic']);
  });

  test('the owner\'s choice as it is written and read', () {
    const radio = OwnerScope.radioDecides();
    expect(radio.written, 'radio');
    expect(OwnerScope.read('radio'), radio);
    expect(radio.isAutomatic, isFalse);
    expect(radio.noScope, isFalse);
    expect(radio.name, isNull);
    expect(radio, isNot(const OwnerScope.automatic()));
    expect(radio.hashCode, isNot(const OwnerScope.automatic().hashCode));
    expect(OwnerScope.of(const ScopeChoice('ost', ScopeSource.radio)), radio);
    expect(OwnerScope.of(const ScopeChoice(null, ScopeSource.radio)), radio);
    expect(OwnerScope.named('radio').written, 'scope:radio', reason: 'a region may be called "radio"');
    expect(OwnerScope.read('scope:radio'), OwnerScope.named('radio'));
    for (final other in [const OwnerScope.automatic(), const OwnerScope.noScope(), OwnerScope.named('se')]) {
      expect(other.radioDecides, isFalse);
      expect(OwnerScope.read(other.written), other);
    }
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

  test('a choice that could not be saved is saved the next time the scope changes, and closing goes on', () async {
    final store = _FullStore()..full = false;
    await store.saveOwnerScope(OwnerScope.named('se-jkp'));
    final b = bench(country: 'SE');
    final kept = await KeptOwnerScope.attach(store, b.controller);
    await b.start();
    store.full = true;
    b.controller.chooseAutomatic();
    await pumpEventQueue();
    await kept.saved;
    expect(kept.ownerScope, const OwnerScope.automatic(), reason: 'it is in use, saved or not');
    expect(await store.loadOwnerScope(), OwnerScope.named('se-jkp'), reason: 'the save failed, so the test means something');
    store.full = false;
    await b.hear(announcement('jkp'));
    await kept.dispose();
    expect(await store.loadOwnerScope(), const OwnerScope.automatic());
  });
}
