import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/store/person_notes.dart';
import 'package:stafett/src/store/sqflite_chat_store.dart';

void main() {
  sqfliteFfiInit();
  final ada = List<int>.generate(32, (i) => i);
  final bo = List<int>.generate(32, (i) => 0xA0 + i);

  for (final (kind, open) in [
    ('in memory', () async => MemoryChatStore() as ChatStore),
    ('SQLite', () async => await SqfliteChatStore.open(databaseFactoryFfi, inMemoryDatabasePath) as ChatStore),
  ]) {
    test('$kind: a note is read back as it was written, lines and all, and only for its person', () async {
      final store = await open();
      expect(await PersonNotes.read(store, ada), '');
      await PersonNotes.write(store, ada, 'Lives by the lake.\nHas a solar radio on the roof.  ');
      expect(await PersonNotes.read(store, ada), 'Lives by the lake.\nHas a solar radio on the roof.  ');
      expect(await PersonNotes.read(store, bo), '');
      await PersonNotes.write(store, ada, 'Moved.');
      expect(await PersonNotes.read(store, ada), 'Moved.');
      await store.close();
    });
  }

  test('a note of nothing but spaces is no note: the setting goes', () async {
    final store = MemoryChatStore();
    await PersonNotes.write(store, ada, 'Something');
    await PersonNotes.write(store, ada, ' \n ');
    expect(await store.setting(PersonNotes.settingKey(ada)), isNull);
    expect(await PersonNotes.read(store, ada), '');
  });

  test('the setting is named by the whole key, in hex', () {
    expect(PersonNotes.settingKey(ada), 'notes.${List.generate(32, (i) => i.toRadixString(16).padLeft(2, '0')).join()}');
    expect(PersonNotes.settingKey(ada) == PersonNotes.settingKey(bo), isFalse);
  });
}
