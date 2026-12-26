import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/own_messages.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../store/rules.dart' show hemligId, onChannel, one, out, prat, pratId, two;

/// A store that can't read what was sent.
class UnreadableStore extends MemoryChatStore {
  @override
  Future<List<StoredMessage>> sentAt(ConversationId id, int senderTime) => throw StateError('the disk is gone');
}

void main() {
  /// Radio one, called Louie, sent "hej" to #prat at 1000.
  Future<OwnMessages> louie(ChatStore store) async {
    final own = await OwnMessages.load(store);
    if (own.sent(pratId, 1000, 'hej', radio: one, name: 'Louie')) await own.keepNames();
    return own;
  }

  final mine = onChannel('hej', from: 'Louie', time: 1000);

  test('heard by another radio, it is the owner\'s own', () async {
    expect(await (await louie(MemoryChatStore())).isOwn(pratId, mine, by: two), isTrue);
  });

  test('handed over by the radio that sent it, it is a namesake\'s: a radio does not hear itself', () async {
    final own = await louie(MemoryChatStore());
    expect(await own.isOwn(pratId, mine, by: one), isFalse);
    own.sent(pratId, 5, 'annat', radio: two, name: 'Ficka');
    expect(await own.isOwn(pratId, mine, by: one), isFalse, reason: 'also with two radios');
  });

  test('from a radio nobody knows the key of, it is shown', () async {
    expect(await (await louie(MemoryChatStore())).isOwn(pratId, mine, by: null), isFalse);
  });

  test('another name, other words, another second or another group is somebody else\'s', () async {
    final own = await louie(MemoryChatStore());
    expect(await own.isOwn(pratId, onChannel('hej', from: 'Bo', time: 1000), by: two), isFalse);
    expect(await own.isOwn(pratId, onChannel('hejsan', from: 'Louie', time: 1000), by: two), isFalse);
    expect(await own.isOwn(pratId, onChannel('hej', from: 'Louie', time: 1001), by: two), isFalse);
    expect(await own.isOwn(hemligId, mine, by: two), isFalse);
  });

  test('the name must be one of the radio that sent, not of another of the owner\'s', () async {
    final own = await louie(MemoryChatStore());
    own.sent(pratId, 5, 'annat', radio: two, name: 'Ficka');
    expect(await own.isOwn(pratId, onChannel('hej', from: 'Ficka', time: 1000), by: 'c3' * 32), isFalse);
  });

  test('a new name is said to be new once, and the old one still counts', () async {
    final own = await louie(MemoryChatStore());
    expect(own.sent(pratId, 1001, 'hej', radio: one, name: 'Louie'), isFalse);
    expect(own.sent(pratId, 1002, 'hej', radio: one, name: 'Louie 2'), isTrue);
    expect(await own.isOwn(pratId, mine, by: two), isTrue);
  });

  group('after a restart', () {
    Future<MemoryChatStore> used() async {
      final store = MemoryChatStore();
      await louie(store);
      await store.addOutgoing(pratId, out(1, 'hej', channel: 2, time: 1000), title: prat.name, radio: one);
      return store;
    }

    test('it is known by the store and the kept names, though its radio has not been on', () async {
      expect(await (await OwnMessages.load(await used())).isOwn(pratId, mine, by: two), isTrue);
    });

    test('an incoming message with the same words in the store is not one that was sent', () async {
      final store = MemoryChatStore();
      await (await louie(store)).keepNames();
      await store.addIncoming(pratId, onChannel('hej', from: 'Bo', time: 1000), title: prat.name, radio: one);
      expect(await (await OwnMessages.load(store)).isOwn(pratId, mine, by: two), isFalse);
    });

    test('a store that can\'t be read hides nothing', () async {
      final store = UnreadableStore();
      await louie(store);
      expect(await (await OwnMessages.load(store)).isOwn(pratId, mine, by: two), isFalse);
    });

    for (final broken in ['', 'x', '[]', '{"a": 1}', '{"a": [1]}', 'null']) {
      test('kept names that are not readable ("$broken") are as none', () async {
        final store = await used();
        await store.putSetting(OwnMessages.settingKey, broken);
        final own = await OwnMessages.load(store);
        expect(await own.isOwn(pratId, mine, by: two), isFalse);
        expect(own.sent(pratId, 1, 'ny', radio: one, name: 'Louie'), isTrue, reason: 'and come again');
      });
    }
  });
}
