import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stafett/src/scope/group_region.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/kept_group_regions.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/store/sqflite_chat_store.dart';

void main() {
  sqfliteFfiInit();
  final trail = ConversationId.parse('c:0123456789abcdef');
  final other = ConversationId.parse('c:fedcba9876543210');

  for (final (kind, open) in [
    ('in memory', () async => MemoryChatStore() as ChatStore),
    ('SQLite', () async => await SqfliteChatStore.open(databaseFactoryFfi, inMemoryDatabasePath) as ChatStore),
  ]) {
    test('$kind: each group\'s choice is the same after a restart, and other groups are automatic', () async {
      final store = await open();
      final first = await KeptGroupRegions.load(store);
      expect(first.of(trail), const GroupRegion.automatic());
      first.set(trail, GroupRegion.named('se-jkp'));
      first.set(other, const GroupRegion.none());
      await first.saved;

      final again = await KeptGroupRegions.load(store);
      expect(again.of(trail), GroupRegion.named('se-jkp'));
      expect(again.of(other), const GroupRegion.none());
      expect(again.of(ConversationId.parse('c:1111111111111111')), const GroupRegion.automatic());
      await store.close();
    });
  }

  test('the same as the app is kept: it is not the same as automatic', () async {
    final store = MemoryChatStore();
    final kept = await KeptGroupRegions.load(store);
    kept.set(trail, const GroupRegion.app());
    await kept.saved;
    expect((await KeptGroupRegions.load(store)).of(trail), const GroupRegion.app());
  });

  test('automatic again takes the group out; with no group left the setting goes', () async {
    final store = MemoryChatStore();
    final kept = await KeptGroupRegions.load(store);
    kept.set(trail, const GroupRegion.none());
    kept.set(trail, const GroupRegion.automatic());
    await kept.saved;
    expect(await store.setting(KeptGroupRegions.settingKey), isNull);
  });

  test('a choice that is the one held already saves nothing and says nothing', () async {
    final store = MemoryChatStore();
    final kept = await KeptGroupRegions.load(store);
    final said = <ConversationId>[];
    kept.changes.listen(said.add);
    kept.set(trail, const GroupRegion.automatic());
    kept.set(trail, const GroupRegion.none());
    kept.set(trail, const GroupRegion.none());
    await kept.saved;
    await pumpEventQueue();
    expect(said, [trail]);
  });

  test('anything in the setting that is not choices reads as none', () {
    expect(KeptGroupRegions.read(null), isEmpty);
    expect(KeptGroupRegions.read('not json'), isEmpty);
    expect(KeptGroupRegions.read('[1]'), isEmpty);
    expect(KeptGroupRegions.read('{"c:0123456789abcdef":"scope:Bad","c:fedcba9876543210":"none"}'), {
      'c:fedcba9876543210': const GroupRegion.none(),
    });
  });
}
