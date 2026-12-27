import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/scope/scope_controller.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/store/sql.dart';
import 'package:stafett/src/store/sqflite_chat_store.dart';

import '../radio/support.dart';
import 'rules.dart';

String hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  sqfliteFfiInit();

  storeRules('in memory', (now) async => MemoryChatStore(now: now));
  storeRules('SQLite', (now) => SqfliteChatStore.open(databaseFactoryFfi, inMemoryDatabasePath, now: now));

  group('conversation ids', () {
    test("a channel's id is 8 bytes of the SHA-256 of its secret, the hash byte first", () {
      expect(prat.id, sha256.convert(secret).toString().substring(0, 16));
      expect(prat.id, hasLength(16));
      expect(int.parse(prat.id.substring(0, 2), radix: 16), prat.hash);
      expect(pratId.value, 'c:${prat.id}');
      expect(pratId.isChannel, isTrue);
    });

    test('a channel is the same conversation in another slot and under another name', () {
      final moved = ChannelSlot.parse(Uint8List.fromList(channelFrame(7, 'Snack', secret: secret)));
      expect(ConversationId.channel(moved), pratId);
      expect(ConversationId.channel(moved).hashCode, pratId.hashCode);
      // The same slot and name with another secret is another channel.
      final replaced = ChannelSlot.parse(Uint8List.fromList(channelFrame(2, '#prat', secret: otherSecret)));
      expect(ConversationId.channel(replaced), isNot(pratId));
      expect(ConversationId.channel(replaced), hemligId);
    });

    test('an empty slot is no conversation', () {
      final empty = ChannelSlot.parse(Uint8List.fromList(channelFrame(4, '')));
      expect(() => ConversationId.channel(empty), throwsArgumentError);
    });

    test("a contact's id is its whole public key, whatever its name", () {
      expect(adaId.value, 'd:${hex(ada.publicKey)}');
      expect(adaId.isChannel, isFalse);
      expect(ConversationId.contactKey(ada.publicKey), adaId);
      expect(adaId, isNot(boId));
      expect(adaId.toString(), adaId.value);
      expect(() => ConversationId.contactKey(ada.publicKey.sublist(0, 6)), throwsArgumentError);
      expect(() => ConversationId.contactKey([...ada.publicKey, 0]), throwsArgumentError);
    });

    test('a sender that is not a contact is known by the 6 bytes its message carries', () {
      final unknown = ConversationId.unknownSender(ada.publicKey.sublist(0, 6));
      expect(unknown.value, 'p:${hex(ada.publicKey.sublist(0, 6))}');
      expect(unknown.isUnknownSender, isTrue);
      expect(unknown.isChannel, isFalse);
      expect(adaId.isUnknownSender, isFalse);
      expect(pratId.isUnknownSender, isFalse);
      expect(ConversationId.parse(unknown.value), unknown);
      expect(unknown.isPrefixOf(ada.publicKey), isTrue);
      expect(unknown.isPrefixOf(bo.publicKey), isFalse);
      expect(unknown.isPrefixOf([0, ...ada.publicKey.sublist(0, 31)]), isFalse);
      expect(adaId.isPrefixOf(ada.publicKey), isFalse, reason: 'only an unknown sender is a prefix');
      expect(() => ConversationId.unknownSender(ada.publicKey.sublist(0, 5)), throwsArgumentError);
      expect(() => ConversationId.unknownSender(ada.publicKey.sublist(0, 7)), throwsArgumentError);
      for (final bad in ['p:', 'p:${prat.id}', 'p:ABCDEF012345', 'p:${unknown.value.substring(2)}00', 'x${unknown.value}']) {
        expect(() => ConversationId.parse(bad), throwsArgumentError, reason: bad);
      }
    });

    test('only the two written forms are read', () {
      expect(ConversationId.parse(adaId.value), adaId);
      expect(ConversationId.parse(pratId.value), pratId);
      for (final bad in ['', 'c:', 'x:${prat.id}', 'c:${prat.id}0', 'd:${prat.id}', 'c:${hex(ada.publicKey)}', 'c:${prat.id.toUpperCase()}', ' ${pratId.value}']) {
        expect(() => ConversationId.parse(bad), throwsArgumentError, reason: bad);
      }
    });
  });

  group("the owner's scope", () {
    test('is written as automatic, none, or scope: and the name', () {
      expect(const OwnerScope.automatic().written, 'automatic');
      expect(const OwnerScope.noScope().written, 'none');
      expect(OwnerScope.named('se').written, 'scope:se');
      expect(const OwnerScope.automatic().isAutomatic, isTrue);
      expect(const OwnerScope.noScope().isAutomatic, isFalse);
      expect(OwnerScope.named('se').isAutomatic, isFalse);
    });

    test('is read back; anything else is automatic', () {
      expect(OwnerScope.read('none'), const OwnerScope.noScope());
      expect(OwnerScope.read('scope:se-jkp'), OwnerScope.named('se-jkp'));
      expect(OwnerScope.read('scope:se-jkp').name, 'se-jkp');
      for (final other in [null, '', 'automatic', 'se', 'scope:', 'scope:Not A Name', 'scope:#se', 'None']) {
        expect(OwnerScope.read(other), const OwnerScope.automatic(), reason: '$other');
      }
    });

    test('a name that is no region name is refused', () {
      expect(() => OwnerScope.named('Not A Name'), throwsArgumentError);
      expect(() => OwnerScope.named(''), throwsArgumentError);
    });

    test('equal when the same choice', () {
      expect(OwnerScope.named('se'), OwnerScope.named('se'));
      expect(OwnerScope.named('se').hashCode, OwnerScope.named('se').hashCode);
      expect(OwnerScope.named('se'), isNot(OwnerScope.named('no')));
      expect(const OwnerScope.noScope(), isNot(const OwnerScope.automatic()));
    });

    test('is taken from the scope in use: only a chosen one is the owner\'s', () {
      expect(OwnerScope.of(const ScopeChoice('se', ScopeSource.chosen)), OwnerScope.named('se'));
      expect(OwnerScope.of(const ScopeChoice(null, ScopeSource.chosen)), const OwnerScope.noScope());
      expect(OwnerScope.of(const ScopeChoice('se', ScopeSource.learned)), const OwnerScope.automatic());
      expect(OwnerScope.of(const ScopeChoice('se', ScopeSource.country)), const OwnerScope.automatic());
      expect(OwnerScope.of(const ScopeChoice(null, ScopeSource.none)), const OwnerScope.automatic());
    });

    test('saved, loaded and given to the scope controller, the controller holds it again', () async {
      final store = MemoryChatStore();
      final (_, session) = await started();
      final outbox = Outbox(session);
      for (final scope in [OwnerScope.named('se-jkp'), const OwnerScope.noScope(), const OwnerScope.automatic()]) {
        final first = ScopeController(session, outbox);
        scope.applyTo(first);
        await store.saveOwnerScope(OwnerScope.of(first.choice));
        await first.dispose();

        final second = ScopeController(session, outbox);
        (await store.loadOwnerScope()).applyTo(second);
        expect(OwnerScope.of(second.choice), scope);
        expect(second.choice, first.choice);
        await second.dispose();
      }
      final controller = ScopeController(session, outbox);
      OwnerScope.named('se-jkp').applyTo(controller);
      expect(controller.choice, const ScopeChoice('se-jkp', ScopeSource.chosen));
      const OwnerScope.noScope().applyTo(controller);
      expect(controller.choice, const ScopeChoice(null, ScopeSource.chosen));
      const OwnerScope.automatic().applyTo(controller);
      expect(controller.choice.source, isNot(ScopeSource.chosen));
      await controller.dispose();
      await outbox.dispose();
      await store.close();
    });
  });

  group('the schema', () {
    test('is version 8, and a new database gets exactly its tables and indexes', () async {
      expect(schemaVersion, 8);
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(singleInstance: false));
      for (final statement in migration(0, schemaVersion)) {
        await db.execute(statement);
      }
      final made = await db.rawQuery("SELECT type, name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name");
      expect(made.map((row) => '${row['type']} ${row['name']}'), [
        'index messages_by_conversation',
        'index messages_by_outbox_id',
        'index messages_incoming_once',
        'table contact_radios',
        'table contacts',
        'table conversations',
        'table messages',
        'table names',
        'table settings',
      ]);
      await db.close();
    });

    test('a migration is the steps between the versions, in order', () {
      expect(migration(0, 1), schemaSteps[0]);
      expect(migration(1, 2), schemaSteps[1]);
      expect(migration(0, 2), [...schemaSteps[0]!, ...schemaSteps[1]!]);
      expect(migration(1, 1), isEmpty);
      expect(migration(2, 3), schemaSteps[2]);
      expect(migration(2, 2), isEmpty);
      expect(migration(0, 0), isEmpty);
    });

    test('a step that is not written, and a database newer than the app, are errors', () {
      expect(() => migration(8, 9), throwsStateError);
      expect(() => migration(0, 9), throwsStateError);
      expect(() => migration(2, 1), throwsStateError);
    });

    test('version 1, the first that was built into an app, is as it was: its step is not edited', () {
      final first = schemaSteps[0]!.join('\n');
      expect(first, isNot(contains('muted')));
      expect(first, contains('unread INTEGER NOT NULL DEFAULT 0\n)'));
      expect(schemaSteps[1], ['ALTER TABLE conversations ADD COLUMN muted INTEGER NOT NULL DEFAULT 0']);
      expect(schemaSteps[2], ['ALTER TABLE messages ADD COLUMN path INTEGER'], reason: 'a column that may be empty: old messages keep none');
    });

    test('version 7 adds the end of a mute and the archived flag, and leaves the released steps as they were', () {
      expect(schemaSteps[6], [
        'ALTER TABLE conversations ADD COLUMN muted_until INTEGER',
        'ALTER TABLE conversations ADD COLUMN archived INTEGER NOT NULL DEFAULT 0',
      ]);
      expect(schemaSteps[5], ['ALTER TABLE messages ADD COLUMN snr REAL', 'ALTER TABLE messages ADD COLUMN rssi INTEGER']);
    });

    test('the database itself refuses a second copy of an incoming message, and a message without its conversation', () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(singleInstance: false));
      await db.execute(sqlForeignKeysOn);
      for (final statement in migration(0, schemaVersion)) {
        await db.execute(statement);
      }
      await expectLater(db.rawInsert(sqlInsertIncoming, [adaId.value, 'hej', '', 1, 2, 0, null, null, null, null]), throwsA(isA<DatabaseException>()));
      await db.execute(sqlUpsertConversation, [adaId.value, 'Ada']);
      await db.rawInsert(sqlInsertIncoming, [adaId.value, 'hej', '', 1, 2, 0, null, null, null, null]);
      await expectLater(db.rawInsert(sqlInsertIncoming, [adaId.value, 'hej', '', 1, 3, 0, null, null, null, null]), throwsA(isA<DatabaseException>()));
      await db.rawInsert(sqlInsertOutgoing, [adaId.value, 'hej', 1, 2, 'sent', 1, '', 1, null, null]);
      await db.rawInsert(sqlInsertOutgoing, [adaId.value, 'hej', 1, 2, 'sent', 1, '', 2, null, null]);
      await expectLater(db.rawInsert(sqlInsertOutgoing, [adaId.value, 'hej', 1, 2, 'sent', 1, '', 2, null, null]), throwsA(isA<DatabaseException>()));
      await db.close();
    });

    test('no column is for a secret, and the only key is a primary one', () {
      final sql = migration(0, schemaVersion).join('\n').toLowerCase();
      expect(sql, isNot(contains('secret')));
      expect(sql, isNot(contains('private')));
      expect(sql.replaceAll('primary key', '').replaceAll('foreign_keys', ''), isNot(contains(' key ')));
    });
  });

  group('the SQLite file', () {
    late Directory directory;
    late String path;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('stafett-store-test');
      path = '${directory.path}/stafett.db';
    });
    tearDown(() => directory.deleteSync(recursive: true));

    Future<SqfliteChatStore> open() => SqfliteChatStore.open(databaseFactoryFfi, path, now: Clock().call);

    test('everything is there again after a restart', () async {
      var store = await open();
      await store.addIncoming(pratId, onChannel('hallå', from: 'Bo'), title: '#prat');
      await store.addIncoming(pratId, onChannel('igen', from: 'Bo'), title: '#prat');
      await store.addIncoming(adaId, direct('hej'), title: 'Ada');
      await store.markRead(adaId);
      await store.addOutgoing(adaId, out(1, 'svar', state: DeliveryState.delivered, attempts: 1), title: 'Ada');
      await store.saveOwnerScope(OwnerScope.named('se-jkp'));
      await store.close();

      store = await open();
      final all = await store.conversations();
      expect(all.map((c) => c.title), unorderedEquals(['#prat', 'Ada']));
      expect((await store.conversation(pratId))!.unread, 2);
      expect((await store.conversation(adaId))!.unread, 0);
      expect((await store.conversation(adaId))!.lastMessageAt, Clock().at);
      expect((await store.messages(pratId)).map((m) => '${m.senderName}: ${m.text}'), ['Bo: hallå', 'Bo: igen']);
      final mine = (await store.messages(adaId)).last;
      expect(mine.text, 'svar');
      expect(mine.state, DeliveryState.delivered);
      expect(mine.attempts, 1);
      expect(await store.loadOwnerScope(), OwnerScope.named('se-jkp'));
      // The radio hands a message over again after the restart: still stored once.
      expect(await store.addIncoming(pratId, onChannel('hallå', from: 'Bo'), title: '#prat'), isFalse);
      await store.close();
    });

    test('a restart settles what the last run left unfinished, and its outbox ids are free again', () async {
      var store = await open();
      await store.addOutgoing(adaId, out(1, 'på väg'), title: 'Ada');
      await store.addOutgoing(adaId, out(2, 'sänt', state: DeliveryState.sent, attempts: 1), title: 'Ada');
      await store.addOutgoing(adaId, out(3, 'framme', state: DeliveryState.delivered, attempts: 1), title: 'Ada');
      await store.close();

      store = await open();
      expect((await store.messages(adaId)).map((m) => m.state), [
        DeliveryState.notConfirmed,
        DeliveryState.notConfirmed,
        DeliveryState.delivered,
      ]);
      expect(await store.updateOutgoing(out(3, 'framme', state: DeliveryState.failed)), isFalse);
      await store.addOutgoing(adaId, out(1, 'ny'), title: 'Ada');
      expect((await store.messages(adaId)).map((m) => m.text), ['på väg', 'sänt', 'framme', 'ny']);
      await store.close();
    });

    test('a file from version 1 is taken to this version with everything in it, nothing muted, and no route known', () async {
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          singleInstance: false,
          onCreate: (db, _) async {
            for (final statement in migration(0, 1)) {
              await db.execute(statement);
            }
          },
        ),
      );
      await old.execute('INSERT INTO conversations (id, title, last_message_at, unread) VALUES (?, ?, ?, ?)', [adaId.value, 'Ada', 5000, 2]);
      await old.execute(
        'INSERT INTO messages (conversation, outgoing, text, sender_name, sender_time, local_time) VALUES (?, 0, ?, ?, ?, ?)',
        [adaId.value, 'hej', '', 1, 5000],
      );
      await old.execute(sqlPutSetting, ['a', 'b']);
      await old.close();

      final store = await open();
      final kept = (await store.conversation(adaId))!;
      expect(kept.title, 'Ada');
      expect(kept.unread, 2);
      expect(kept.lastMessageAt, DateTime.fromMillisecondsSinceEpoch(5000));
      expect(kept.muted, isFalse);
      expect((await store.messages(adaId)).single.text, 'hej');
      expect((await store.messages(adaId)).single.route, isNull, reason: 'kept before the route was');
      expect(await store.setting('a'), 'b');
      await store.setMuted(adaId, muted: true);
      await store.close();
      final db = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(singleInstance: false));
      expect(await db.getVersion(), schemaVersion);
      await db.close();
      final again = await open();
      expect((await again.conversation(adaId))!.muted, isTrue, reason: 'kept across a restart');
      await again.close();
    });

    test('a file from version 4 is taken to this version: its chats kept, no names yet, and names kept from then on', () async {
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 4,
          singleInstance: false,
          onCreate: (db, _) async {
            for (final statement in migration(0, 4)) {
              await db.execute(statement);
            }
          },
        ),
      );
      await old.execute('INSERT INTO conversations (id, title, last_message_at, unread) VALUES (?, ?, ?, ?)', [adaId.value, 'Ada', 5000, 1]);
      await old.close();

      final store = await open();
      expect((await store.conversation(adaId))!.title, 'Ada');
      expect(await store.keptNames(), isEmpty);
      final at = DateTime.fromMillisecondsSinceEpoch(7000);
      expect(await store.keepName(hex(ada.publicKey), 'Ada', at), isTrue);
      await store.close();
      final again = await open();
      expect(await again.keptNames(), [KeptName(key: hex(ada.publicKey), name: 'Ada', firstSeen: at, lastSeen: at)]);
      await again.close();
    });

    test('a file from version 6 is taken to this version: a muted chat stays muted with no end, and nothing is archived', () async {
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 6,
          singleInstance: false,
          onCreate: (db, _) async {
            for (final statement in migration(0, 6)) {
              await db.execute(statement);
            }
          },
        ),
      );
      await old.execute('INSERT INTO conversations (id, title, last_message_at, unread, muted) VALUES (?, ?, ?, ?, 1)', [pratId.value, '#prat', 5000, 1]);
      await old.close();

      final store = await open();
      final kept = (await store.conversation(pratId))!;
      expect(kept.muted, isTrue);
      expect(kept.mutedUntil, isNull);
      expect(kept.archived, isFalse);
      await store.setArchived(pratId, archived: true);
      await store.close();
      final again = await open();
      expect((await again.conversation(pratId))!.archived, isTrue, reason: 'kept across a restart');
      await again.close();
    });

    test('a file from version 5 is taken to this version: its messages kept with no signal known, and the signal kept from then on', () async {
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 5,
          singleInstance: false,
          onCreate: (db, _) async {
            for (final statement in migration(0, 5)) {
              await db.execute(statement);
            }
          },
        ),
      );
      await old.execute('INSERT INTO conversations (id, title, last_message_at, unread) VALUES (?, ?, ?, ?)', [pratId.value, '#prat', 5000, 1]);
      await old.execute(
        'INSERT INTO messages (conversation, outgoing, text, sender_name, sender_time, local_time, path, hops) VALUES (?, 0, ?, ?, ?, ?, ?, ?)',
        [pratId.value, 'förr', 'Bo', 1, 5000, 1, Uint8List.fromList([7])],
      );
      await old.close();

      final store = await open();
      final before = (await store.messages(pratId)).single;
      expect(before.text, 'förr');
      expect(before.hops, [7], reason: 'what it had is kept');
      expect((before.snr, before.rssi), (null, null), reason: 'kept before the signal was');
      await store.addIncoming(pratId, onChannel('nu', from: 'Bo', time: 2, pathLength: 1), title: '#prat', hops: Uint8List.fromList([7]), snr: -3.5, rssi: -116);
      await store.close();
      final again = await open();
      final after = (await again.messages(pratId)).last;
      expect((after.snr, after.rssi), (-3.5, -116), reason: 'kept across a restart');
      await again.close();
    });

    test('a file from version 7 is taken to this version: every message kept with no radio known, the unfinished ones settled', () async {
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 7,
          singleInstance: false,
          onCreate: (db, _) async {
            for (final statement in migration(0, 7)) {
              await db.execute(statement);
            }
          },
        ),
      );
      await old.execute('INSERT INTO conversations (id, title, last_message_at, unread) VALUES (?, ?, ?, ?)', [adaId.value, 'Ada', 5000, 1]);
      await old.execute("INSERT INTO messages (conversation, outgoing, text, sender_time, local_time) VALUES (?, 0, 'in', 1, 5000)", [adaId.value]);
      for (final (id, state) in [(1, 'delivered'), (2, 'sending')]) {
        await old.execute(
          'INSERT INTO messages (conversation, outgoing, text, sender_time, local_time, state, attempts, outbox_id) VALUES (?, 1, ?, 2, 5000, ?, 1, ?)',
          [adaId.value, 'ut $id', state, id],
        );
      }
      await old.close();

      final store = await open();
      expect((await store.messages(adaId)).map((m) => (m.text, m.state, m.radio)), [
        ('in', null, null),
        ('ut 1', DeliveryState.delivered, null),
        ('ut 2', DeliveryState.notConfirmed, null),
      ]);
      final radio = hex(bo.publicKey);
      await store.addOutgoing(adaId, out(1, 'en'), title: 'Ada', outbox: 'one', radio: radio, sentFrom: 'Reserv');
      await store.addOutgoing(adaId, out(1, 'två'), title: 'Ada', outbox: 'two');
      await store.close();
      final again = await open();
      expect((await again.messages(adaId)).skip(3).map((m) => (m.text, m.radio, m.sentFrom)), [('en', radio, 'Reserv'), ('två', null, null)], reason: 'kept across a restart');
      await again.close();
    });

    test('the file is marked with the schema version, and one from a newer app is not opened', () async {
      await (await open()).close();
      var db = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(singleInstance: false));
      expect(await db.getVersion(), schemaVersion);
      await db.setVersion(schemaVersion + 1);
      await db.close();
      await expectLater(open(), throwsStateError);
      db = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(singleInstance: false));
      expect(await db.rawQuery('SELECT * FROM settings'), isEmpty);
      await db.close();
    });

    test('a state this version does not know is read as not confirmed', () async {
      var store = await open();
      await store.addOutgoing(adaId, out(1, 'hej'), title: 'Ada');
      await store.close();
      final db = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(singleInstance: false));
      await db.rawUpdate("UPDATE messages SET state = 'teleported'");
      await db.close();
      store = await open();
      expect((await store.messages(adaId)).single.state, DeliveryState.notConfirmed);
      await store.close();
    });

    test('no secret and no key but the contact\'s public key is in the file', () async {
      final store = await open();
      await store.addIncoming(pratId, onChannel('hallå'), title: prat.name);
      await store.addOutgoing(pratId, out(1, 'svar', channel: prat.index), title: prat.name);
      await store.addIncoming(adaId, direct('hej'), title: ada.name);
      await store.saveOwnerScope(OwnerScope.named('se'));
      await store.close();

      final db = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(singleInstance: false));
      final values = <String>[];
      for (final table in ['conversations', 'messages', 'settings']) {
        for (final row in await db.rawQuery('SELECT * FROM $table')) {
          values.addAll(row.values.map((v) => '$v'));
        }
      }
      await db.close();
      final everything = values.join('\n').toLowerCase();
      expect(everything, contains(hex(ada.publicKey)));
      expect(everything, contains(prat.id));
      expect(everything, isNot(contains(hex(secret))));
      expect(everything, isNot(contains(hex(secret.sublist(0, 4)))));
      // The scope's key is worked out from its name by the radio layer; it is not kept either.
      expect(everything, isNot(contains(hex(sha256.convert(utf8.encode('#se')).bytes.sublist(0, 16)))));
      final raw = hex(File(path).readAsBytesSync());
      expect(raw, isNot(contains(hex(secret))));
      expect(raw, contains(hex(utf8.encode(hex(ada.publicKey)))));
    });
  });
}
