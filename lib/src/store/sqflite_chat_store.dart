import 'dart:async';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../radio/incoming_message.dart';
import '../radio/outbox.dart';
import 'chat_store.dart';
import 'sql.dart';

/// The store in an SQLite file. The statements are in `sql.dart`.
class SqfliteChatStore implements ChatStore {
  SqfliteChatStore._(this._db, this._now);

  /// Opens the file at [path], making or migrating it as needed, and settles the messages the last
  /// run left unfinished: a new run has a new outbox. [factory] is sqflite's `databaseFactory` on a
  /// phone; [now] is the phone's clock.
  static Future<SqfliteChatStore> open(DatabaseFactory factory, String path, {DateTime Function() now = DateTime.now}) async {
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: false,
        onConfigure: (db) => db.execute(sqlForeignKeysOn),
        onCreate: (db, version) => _migrate(db, 0, version),
        onUpgrade: _migrate,
        onDowngrade: _migrate,
      ),
    );
    final store = SqfliteChatStore._(db, now);
    await store.settleOutgoing();
    return store;
  }

  static Future<void> _migrate(Database db, int from, int to) async {
    for (final statement in migration(from, to)) {
      await db.execute(statement);
    }
  }

  final Database _db;
  final DateTime Function() _now;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  Future<void> keepConversation(ConversationId id, {required String title}) async {
    await _db.execute(sqlUpsertConversation, [id.value, title]);
    _changed();
  }

  @override
  Future<List<Conversation>> conversations() async => [for (final row in await _db.rawQuery(sqlConversations)) _conversation(row, _now())];

  @override
  Future<Conversation?> conversation(ConversationId id) async {
    final rows = await _db.rawQuery(sqlConversation, [id.value]);
    return rows.isEmpty ? null : _conversation(rows.first, _now());
  }

  @override
  Future<List<StoredMessage>> messages(ConversationId id, {int limit = 100, int? before}) async {
    // SQLite's largest integer when there is no upper end.
    final rows = await _db.rawQuery(sqlMessages, [id.value, before ?? 0x7FFFFFFFFFFFFFFF, limit]);
    return [for (final row in rows.reversed) _message(row)];
  }

  @override
  Future<List<StoredMessage>> sentAt(ConversationId id, int senderTime) async =>
      [for (final row in await _db.rawQuery(sqlSentAt, [id.value, senderTime])) _message(row)];

  @override
  Future<bool> addIncoming(
    ConversationId id,
    IncomingMessage message, {
    required String title,
    Uint8List? hops,
    double? snr,
    int? rssi,
    String? radio,
  }) async {
    checkKind(id, channelMessage: message is ChannelMessage);
    checkRadio(radio);
    final name = senderNameOf(message) ?? '';
    final added = await _db.transaction((txn) async {
      await txn.execute(sqlUpsertConversation, [id.value, title]);
      final kept = await txn.rawQuery(sqlFindIncoming, [id.value, name, message.senderTime, message.text]);
      if (kept.isNotEmpty) return false;
      final at = _now().millisecondsSinceEpoch;
      await txn.rawInsert(sqlInsertIncoming, [
        id.value,
        message.text,
        name,
        message.senderTime,
        at,
        message.pathLength,
        hops,
        snr,
        rssi,
        radio,
      ]);
      await txn.rawUpdate(sqlTouchConversation, [at, id.value]);
      await txn.rawUpdate(sqlAddUnread, [id.value]);
      return true;
    });
    if (added) _changed();
    return added;
  }

  @override
  Future<int> addOutgoing(ConversationId id, OutgoingMessage message, {required String title, String outbox = '', String? radio, String? sentFrom}) async {
    checkKind(id, channelMessage: message.isChannel);
    checkRadio(radio);
    return _db.transaction((txn) async {
      final kept = await txn.rawQuery(sqlFindOutgoing, [outbox, message.id]);
      if (kept.isNotEmpty) return kept.first['id']! as int;
      await txn.execute(sqlUpsertConversation, [id.value, title]);
      final at = _now().millisecondsSinceEpoch;
      final row = await txn.rawInsert(sqlInsertOutgoing, [
        id.value,
        message.text,
        message.senderTime,
        at,
        message.state.name,
        message.attempts,
        outbox,
        message.id,
        radio,
        sentFrom,
      ]);
      await txn.rawUpdate(sqlTouchConversation, [at, id.value]);
      _changed();
      return row;
    });
  }

  @override
  Future<bool> updateOutgoing(OutgoingMessage message, {String outbox = '', String? radio}) async {
    checkRadio(radio);
    final rows = await _db.rawUpdate(sqlUpdateOutgoing, [message.state.name, message.attempts, radio, outbox, message.id]);
    if (rows > 0) _changed();
    return rows > 0;
  }

  @override
  Future<int> settleOutgoing({String? outbox}) async {
    final settled = await _db.transaction((txn) async {
      final rows = await txn.rawUpdate(sqlSettleOutgoing, [
        DeliveryState.notConfirmed.name,
        outbox,
        for (final state in unsettledStates) state.name,
      ]);
      await txn.rawUpdate(sqlForgetOutboxIds, [outbox]);
      return rows;
    });
    if (settled > 0) _changed();
    return settled;
  }

  @override
  Future<bool> mergeConversation(ConversationId from, ConversationId into, {required String title}) async {
    checkMerge(from, into);
    final merged = await _db.transaction((txn) async {
      final old = await txn.rawQuery(sqlConversation, [from.value]);
      if (old.isEmpty) return false;
      await txn.execute(sqlUpsertConversation, [into.value, title]);
      final kept = (await txn.rawQuery(sqlConversation, [into.value])).first;
      await txn.rawUpdate(sqlMoveMessages, [into.value, from.value]);
      await txn.rawDelete(sqlDeleteMessages, [from.value]);
      final a = old.first['last_message_at'] as int?, b = kept['last_message_at'] as int?;
      final (muted, until) = mergedMute(
        (old.first['muted'] != 0, old.first['muted_until'] as int?),
        (kept['muted'] != 0, kept['muted_until'] as int?),
        _now(),
      );
      await txn.rawUpdate(sqlSetCounts, [
        (old.first['unread']! as int) + (kept['unread']! as int),
        a == null || (b != null && b > a) ? b : a,
        muted ? 1 : 0,
        until,
        into.value,
      ]);
      await txn.rawDelete(sqlDeleteConversation, [from.value]);
      return true;
    });
    if (merged) _changed();
    return merged;
  }

  @override
  Future<void> markRead(ConversationId id) async {
    if (await _db.rawUpdate(sqlClearUnread, [id.value]) > 0) _changed();
  }

  @override
  Future<void> setMuted(ConversationId id, {required bool muted, DateTime? until}) async {
    final to = muted ? 1 : 0;
    final end = until?.millisecondsSinceEpoch;
    if (await _db.rawUpdate(sqlSetMuted, [to, end, id.value, to, end]) > 0) _changed();
  }

  @override
  Future<void> setArchived(ConversationId id, {required bool archived}) async {
    final to = archived ? 1 : 0;
    if (await _db.rawUpdate(sqlSetArchived, [to, id.value, to]) > 0) _changed();
  }

  @override
  Future<bool> deleteConversation(ConversationId id) async {
    final deleted = await _db.transaction((txn) async {
      await txn.rawDelete(sqlDeleteMessages, [id.value]);
      return await txn.rawDelete(sqlDeleteConversation, [id.value]) > 0;
    });
    if (deleted) _changed();
    return deleted;
  }

  @override
  Future<List<KeptName>> keptNames() async => [
    for (final row in await _db.rawQuery(sqlNames))
      KeptName(
        key: row['contact_key']! as String,
        name: row['name']! as String,
        firstSeen: DateTime.fromMillisecondsSinceEpoch(row['first_seen']! as int),
        lastSeen: DateTime.fromMillisecondsSinceEpoch(row['last_seen']! as int),
      ),
  ];

  @override
  Future<bool> keepName(String key, String name, DateTime at) async {
    checkNameKey(key);
    final ms = at.millisecondsSinceEpoch;
    final added = await _db.transaction((txn) async {
      if ((await txn.rawQuery(sqlFindName, [key, name])).isNotEmpty) {
        await txn.rawUpdate(sqlTouchName, [ms, key, name]);
        return false;
      }
      await txn.rawInsert(sqlInsertName, [key, name, ms, ms]);
      return true;
    });
    _changed();
    return added;
  }

  @override
  Future<List<KeptContact>> keptContacts() async {
    final all = <String, KeptContact>{};
    for (final row in await _db.rawQuery(sqlContacts)) {
      final key = row['contact_key']! as String, radio = row['radio'] as String?;
      final kept = all[key] ??= KeptContact(
        key: key,
        name: row['name']! as String,
        typeCode: row['type']! as int,
        latitude: (row['latitude']! as num).toDouble(),
        longitude: (row['longitude']! as num).toDouble(),
        lastAdvert: row['last_advert']! as int,
        lastModified: row['last_modified']! as int,
        radios: {},
      );
      if (radio != null) kept.radios.add(radio);
    }
    return all.values.toList();
  }

  @override
  Future<void> keepContacts(String radio, {required List<KeptContact> put, required List<String> gone}) async {
    checkNameKey(radio);
    for (final contact in put) {
      checkNameKey(contact.key);
    }
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final c in put) {
        batch
          ..rawInsert(sqlUpsertContact, [c.key, c.name, c.typeCode, c.latitude, c.longitude, c.lastAdvert, c.lastModified])
          ..rawInsert(sqlHoldContact, [c.key, radio]);
      }
      for (final key in gone) {
        batch.rawDelete(sqlLetContactGo, [key, radio]);
      }
      if (gone.isNotEmpty) batch.rawDelete(sqlSweepContacts);
      await batch.commit(noResult: true);
    });
  }

  @override
  Future<String?> setting(String key) async {
    final rows = await _db.rawQuery(sqlSetting, [key]);
    return rows.isEmpty ? null : rows.first['value']! as String;
  }

  @override
  Future<void> putSetting(String key, String? value) async {
    if (value == null) {
      await _db.rawDelete(sqlDeleteSetting, [key]);
    } else {
      await _db.execute(sqlPutSetting, [key, value]);
    }
    _changed();
  }

  @override
  Future<void> close() async {
    await _changes.close();
    await _db.close();
  }

  static Conversation _conversation(Map<String, Object?> row, DateTime now) {
    final at = row['last_message_at'] as int?;
    final until = row['muted_until'] as int?;
    final muted = muteHolds(row['muted'] != 0, until, now);
    return Conversation(
      id: ConversationId.parse(row['id']! as String),
      title: row['title']! as String,
      lastMessageAt: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at),
      unread: row['unread']! as int,
      muted: muted,
      mutedUntil: muted && until != null ? DateTime.fromMillisecondsSinceEpoch(until) : null,
      archived: row['archived'] != 0,
    );
  }

  static StoredMessage _message(Map<String, Object?> row) {
    final name = row['sender_name']! as String;
    final outgoing = row['outgoing'] != 0;
    return StoredMessage(
      id: row['id']! as int,
      conversation: ConversationId.parse(row['conversation']! as String),
      outgoing: outgoing,
      text: row['text']! as String,
      senderName: name.isEmpty ? null : name,
      senderTime: row['sender_time']! as int,
      localTime: DateTime.fromMillisecondsSinceEpoch(row['local_time']! as int),
      // A state this version does not know is shown as the one that promises nothing.
      state: outgoing ? DeliveryState.values.asNameMap()[row['state']] ?? DeliveryState.notConfirmed : null,
      attempts: row['attempts']! as int,
      pathLength: row['path'] as int?,
      hops: row['hops'] as Uint8List?,
      snr: (row['snr'] as num?)?.toDouble(),
      rssi: row['rssi'] as int?,
      radio: row['radio'] as String?,
      sentFrom: row['sent_from'] as String?,
    );
  }
}
