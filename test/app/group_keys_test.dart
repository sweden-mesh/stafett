import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/group_keys.dart';
import 'package:stafett/src/app/secrets.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/group_link.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';
import 'app_state_test.dart' show Radio, bench, second;

/// Invented keys: no real group's.
List<int> keyOf(int seed) => List.generate(16, (i) => (seed * 31 + i * 7) & 0xFF);
String hexOf(int seed) => [for (final b in keyOf(seed)) b.toRadixString(16).padLeft(2, '0')].join();
ChannelSlot slotOf(int seed, String name, [int index = 1]) =>
    ChannelSlot.parse(Uint8List.fromList(channelFrame(index, name, secret: keyOf(seed))));
ConversationId idOf(int seed) => ConversationId.channel(slotOf(seed, 'x'));

/// A phone whose keystore fails: nothing is kept, or nothing can be deleted.
class BadSecrets extends MemorySecrets {
  BadSecrets({this.writes = true, this.deletes = true});
  bool writes, deletes;
  int asked = 0;

  @override
  Future<void> write(String name, String value) async {
    asked++;
    if (writes) await super.write(name, value);
  }

  @override
  Future<bool> delete(String name) async => deletes && await super.delete(name);
}

/// A phone whose keystore does not open what it holds.
class ShutSecrets extends MemorySecrets {
  bool shut = true;

  @override
  Future<String?> read(String name) async => shut ? null : super.read(name);
}

/// A store that is cut off when a chat is to go: what comes after never happens.
class CutStore extends MemoryChatStore {
  Future<void>? cut;

  @override
  Future<bool> deleteConversation(ConversationId id) async {
    final gone = await super.deleteConversation(id);
    if (cut != null) await cut;
    return gone;
  }
}

/// A store that waits for [gate] before a chat goes.
class SlowDelete extends MemoryChatStore {
  Completer<void>? gate;

  /// Who asks for the chats meanwhile gets them as they were, when this ends.
  Completer<void>? answer;

  @override
  Future<List<Conversation>> conversations() async {
    final chats = await super.conversations();
    await answer?.future;
    return chats;
  }

  @override
  Future<bool> deleteConversation(ConversationId id) async {
    await gate?.future;
    return super.deleteConversation(id);
  }
}

void main() {
  late MemoryChatStore store;
  late MemorySecrets secrets;
  late GroupKeys keys;

  setUp(() async {
    store = MemoryChatStore();
    secrets = MemorySecrets();
    keys = await GroupKeys.load(store, secrets);
    await store.keepConversation(idOf(1), title: 'Family');
  });

  test('a private group with a chat has its key kept, and given back after a restart', () async {
    await keys.keep([slotOf(1, 'Family')]);
    final again = await GroupKeys.load(store, secrets);
    expect(again.has(idOf(1)), isTrue);
    final group = await again.read(idOf(1));
    expect((group!.name, base64.encode(group.secret)), ('Family', base64.encode(keyOf(1))));
  });

  test('the key is in the keystore only: the database has the group\'s id and no more', () async {
    await keys.keep([slotOf(1, 'Family')]);
    expect(await store.setting(GroupKeys.keptKey), idOf(1).value);
    expect(secrets.kept.values.single, contains(hexOf(1)));
    expect(secrets.kept.keys.single, isNot(contains(hexOf(1))));
  });

  test('none is kept for a group by name, the public one, or one with no chat', () async {
    final tagged = ChannelSlot.parse(Uint8List.fromList(channelFrame(1, '#ett', secret: List.filled(16, 9))));
    final public = ChannelSlot.parse(Uint8List.fromList(channelFrame(0, 'Public', secret: ChannelSlot.publicGroupSecret)));
    for (final slot in [tagged, public]) {
      await store.keepConversation(ConversationId.channel(slot), title: slot.name);
    }
    await keys.keep([tagged, public, slotOf(2, 'No chat')]);
    expect(secrets.kept, isEmpty);
    expect(await store.setting(GroupKeys.keptKey), isNull);
  });

  test('a new name is kept, and the same one is not written again', () async {
    await keys.keep([slotOf(1, 'Family')]);
    secrets.kept.clear();
    await keys.keep([slotOf(1, 'Family')]);
    expect(secrets.kept, isEmpty);
    await keys.keep([slotOf(1, 'The family')]);
    expect((await keys.read(idOf(1)))!.name, 'The family');
  });

  test('forgotten while it is being written, it is gone', () async {
    final keeping = keys.keep([slotOf(1, 'Family')]);
    final forgetting = keys.forget(idOf(1));
    await keeping;
    await forgetting;
    expect((keys.has(idOf(1)), secrets.kept.length), (false, 0));
    expect(await store.setting(GroupKeys.keptKey), isNull);
  });

  test('joined again after it was forgotten, it is kept again', () async {
    await keys.keep([slotOf(1, 'Family')]);
    await keys.forget(idOf(1));
    await keys.keep([slotOf(1, 'Family')]);
    expect(await keys.read(idOf(1)), isNotNull);
  });

  test('a key whose chat went while the app was cut off is taken away, others are not', () async {
    await store.keepConversation(idOf(2), title: 'Club');
    await store.setArchived(idOf(2), archived: true);
    await keys.keep([slotOf(1, 'Family'), slotOf(2, 'Club')]);
    await store.deleteConversation(idOf(1));
    final again = await GroupKeys.load(store, secrets);
    await again.tidy();
    expect((again.has(idOf(1)), again.has(idOf(2))), (false, true));
    expect(secrets.kept.values.single, contains(hexOf(2)));
  });

  test('a key that could not be deleted stays noted, and goes at the next try', () async {
    final bad = BadSecrets(deletes: false);
    keys = await GroupKeys.load(store, bad);
    await keys.keep([slotOf(1, 'Family')]);
    await store.deleteConversation(idOf(1));
    await keys.forget(idOf(1));
    expect(await store.setting(GroupKeys.keptKey), idOf(1).value);
    bad.deletes = true;
    await keys.tidy();
    expect((bad.kept.length, await store.setting(GroupKeys.keptKey)), (0, null));
  });

  test('a phone that keeps nothing is not said to have the key', () async {
    keys = await GroupKeys.load(store, BadSecrets(writes: false));
    await keys.keep([slotOf(1, 'Family')]);
    expect((keys.has(idOf(1)), await keys.read(idOf(1))), (false, null));
    expect(await store.setting(GroupKeys.keptKey), isNull);
  });

  test('a key the phone cannot open now is left as it is, and is not counted as had', () async {
    await keys.keep([slotOf(1, 'Family')]);
    final whole = {...secrets.kept};
    final shut = ShutSecrets()..kept.addAll(whole);
    keys = await GroupKeys.load(store, shut);
    expect(keys.has(idOf(1)), isTrue, reason: 'not asked for yet');
    expect(await keys.read(idOf(1)), isNull);
    expect(keys.has(idOf(1)), isFalse);
    await keys.keep([slotOf(1, 'Family')]);
    expect(shut.kept, whole);
    shut.shut = false;
    await keys.keep([slotOf(1, 'Family')]);
    expect(keys.has(idOf(1)), isTrue);
  });

  test('after a restart a key that is there is not written again', () async {
    await keys.keep([slotOf(1, 'Family')]);
    final counting = BadSecrets(writes: false)..kept.addAll(secrets.kept);
    await (await GroupKeys.load(store, counting)).keep([slotOf(1, 'Family')]);
    expect(counting.asked, 0);
  });

  test('what is kept under the group\'s name but is not its key is not given', () async {
    await keys.keep([slotOf(1, 'Family')]);
    for (final other in [slotOf(2, 'Family').invitation!.link, 'nonsense', '']) {
      secrets.kept[secrets.kept.keys.single] = other;
      expect(await keys.read(idOf(1)), isNull);
    }
  });

  test('neither the group nor its slot says its key as text', () {
    final slot = slotOf(1, 'Family');
    for (final text in ['$slot', '${slot.invitation}', '${idOf(1)}', '$keys']) {
      expect(text, isNot(contains(hexOf(1))));
      expect(text, isNot(contains(base64.encode(keyOf(1)))));
    }
  });

  group('in the app', () {
    final public = channelFrame(0, 'Public', secret: ChannelSlot.publicGroupSecret);
    Radio empty() => Radio()..slots = {0: public};
    Radio withFamily() => empty()..slots[1] = channelFrame(1, 'Family', secret: keyOf(1));
    List<String> names(Radio radio) => [
      for (final index in radio.slots.keys.toList()..sort())
        if (ChannelSlot.parse(Uint8List.fromList(radio.slots[index]!)) case final slot when !slot.isEmpty) slot.name,
    ];

    test('a radio that was reset gets its private groups back, with the right key', () async {
      final b = await bench(radio: withFamily(), store: store, secrets: secrets);
      await b.settle();
      b.link.drop();
      await b.settle();
      b.radio.slots = {0: public};
      await b.link.open();
      await b.settle();
      await b.settle();
      expect(names(b.radio), ['Public', 'Family']);
      expect(b.radio.slots[1]!.sublist(34, 50), keyOf(1));
    });

    test('so does another radio, after the app was started again', () async {
      final b = await bench(radio: withFamily(), store: store, secrets: secrets);
      await b.settle();
      final radio = empty();
      final again = await bench(radio: radio, store: store, secrets: secrets);
      await again.settle();
      expect(names(radio), ['Public', 'Family']);
      expect(again.app.lists(idOf(1), 'Family'), isTrue);
    });

    test('a private group on one of two radios reaches the other', () async {
      final b = await bench(radio: withFamily(), secrets: secrets);
      final (_, radio) = await second(b, slots: empty().slots, like: empty());
      await b.settle();
      await b.settle();
      expect(names(radio), ['Public', 'Family']);
    });

    test('one that is joined with groups not added by themselves has its key kept', () async {
      final b = await bench(radio: empty(), autoGroups: false, secrets: secrets);
      final slot = await b.app.channels.joinPrivate(GroupLink.fromParts('Club', hexOf(2))!);
      await b.settle();
      expect(secrets.kept, isEmpty, reason: 'it has no chat yet');
      await b.app.store.keepConversation(ConversationId.channel(slot), title: slot.name);
      b.app.shareGroups();
      await b.settle();
      expect(secrets.kept.values.single, contains(hexOf(2)));
    });

    test('one that is deleted leaves the keystore at once, with no radio connected, and no radio brings it back', () async {
      final b = await bench(radio: withFamily(), store: store, secrets: secrets);
      final (link, radio) = await second(b, slots: empty().slots, like: empty());
      await b.settle();
      await b.settle();
      expect(secrets.kept, hasLength(1));
      b.link.drop();
      link.drop();
      await b.settle();
      await store.deleteConversation(idOf(1));
      await b.app.forgetGroup(idOf(1));
      expect(secrets.kept, isEmpty);
      await link.open();
      await b.link.open();
      await b.settle();
      await b.settle();
      expect((names(b.radio).join(), names(radio).join(), secrets.kept.length), ('Public', 'Public', 0));
      expect([for (final chat in await store.conversations()) chat.id], isNot(contains(idOf(1))));
    });

    test('cut off right after the chat went, the group does not come back, and its key goes', () async {
      final cut = CutStore();
      final b = await bench(radio: withFamily(), store: cut, secrets: secrets);
      await b.settle();
      expect(secrets.kept, hasLength(1));
      cut.cut = Completer<void>().future;
      unawaited(b.app.deleteChat(idOf(1)));
      await b.settle();
      cut.cut = null;
      final again = await bench(radio: b.radio, store: cut, secrets: secrets, connect: false);
      await b.settle();
      expect(secrets.kept, isEmpty, reason: 'with no radio');
      await again.app.connect();
      await again.settle();
      await again.settle();
      expect((names(b.radio).join(), secrets.kept.length), ('Public', 0));
      expect([for (final chat in await cut.conversations()) chat.id], isNot(contains(idOf(1))));
    });

    test('a message that comes while the chat is being deleted does not bring the group back', () async {
      final slow = SlowDelete();
      final b = await bench(radio: withFamily(), store: slow, secrets: secrets);
      await b.settle();
      slow.gate = Completer<void>();
      final deleting = b.app.deleteChat(idOf(1));
      await pumpEventQueue();
      final late = slow.answer = Completer<void>();
      await b.receive(channelMessageFrame(channel: 1, text: 'ada: hej'));
      slow.answer = null;
      slow.gate!.complete();
      await deleting;
      late.complete();
      await b.settle();
      expect((names(b.radio).join(), secrets.kept.length), ('Public', 0));
      expect([for (final chat in await slow.conversations()) chat.id], isNot(contains(idOf(1))));
    });

    test('a copy that runs while the chat is being deleted does not take the note away', () async {
      final cut = SlowDelete();
      final b = await bench(radio: withFamily(), store: cut, secrets: secrets);
      await b.settle();
      cut.gate = Completer<void>();
      final deleting = b.app.deleteChat(idOf(1));
      await b.app.copyGroups();
      expect(await cut.setting(AppState.deletedGroupsKey), idOf(1).value);
      cut.gate!.complete();
      expect(await deleting, isTrue);
      await b.settle();
      expect((names(b.radio).join(), secrets.kept.length), ('Public', 0));
    });

    test('one that is joined again after it was deleted has its key kept at once', () async {
      final b = await bench(radio: withFamily(), store: store, secrets: secrets);
      await b.settle();
      await b.app.deleteChat(idOf(1));
      await b.settle();
      expect((names(b.radio).join(), secrets.kept.length), ('Public', 0));
      final slot = await b.app.channels.joinPrivate(GroupLink.fromParts('Family', hexOf(1))!);
      await store.keepConversation(ConversationId.channel(slot), title: slot.name);
      b.app.shareGroups();
      await b.settle();
      expect(secrets.kept, hasLength(1));
      expect(await store.setting(AppState.deletedGroupsKey), isNull);
    });

    test('one that is archived keeps its key, and is on no new radio until it comes back', () async {
      final b = await bench(radio: withFamily(), store: store, secrets: secrets);
      await b.settle();
      await store.setArchived(idOf(1), archived: true);
      b.link.drop();
      await b.settle();
      b.radio.slots = {0: public};
      await b.link.open();
      await b.settle();
      expect(names(b.radio), ['Public']);
      expect(b.app.lists(idOf(1), 'Family'), isTrue);
      await store.setArchived(idOf(1), archived: false);
      await b.app.copyGroups();
      await b.settle();
      expect(names(b.radio), ['Public', 'Family']);
    });

    test('a full radio keeps what it has, and the group is named', () async {
      final b = await bench(radio: withFamily(), store: store, secrets: secrets);
      await b.settle();
      b.link.drop();
      await b.settle();
      b.radio.slots = {for (var at = 0; at < 4; at++) at: channelFrame(at, 'Mine $at', secret: keyOf(10 + at))};
      await b.link.open();
      await b.settle();
      expect(names(b.radio), ['Mine 0', 'Mine 1', 'Mine 2', 'Mine 3']);
      expect(b.app.groupsWithoutRoom, ['Family']);
    });

    test('a key that could not be kept, or not be deleted, is tried again when the radio is back', () async {
      final bad = BadSecrets(writes: false);
      final b = await bench(radio: withFamily(), store: store, secrets: bad);
      Future<void> back() async {
        b.link.drop();
        await b.settle();
        await b.link.open();
        await b.settle();
        await b.settle();
      }

      await b.settle();
      expect(bad.kept, isEmpty);
      bad.writes = true;
      await back();
      expect(bad.kept, hasLength(1));
      bad.deletes = false;
      await store.deleteConversation(idOf(1));
      await b.app.forgetGroup(idOf(1));
      expect(bad.kept, hasLength(1));
      bad.deletes = true;
      await back();
      expect((bad.kept.length, names(b.radio).join()), (0, 'Public'));
    });

    test('a radio that has the group is sent nothing', () async {
      final b = await bench(radio: withFamily(), store: store, secrets: secrets);
      await b.settle();
      await b.app.copyGroups();
      await b.settle();
      expect(b.link.sent.where((frame) => frame[0] == cmdSetChannel), isEmpty);
      expect(b.errors, isEmpty);
    });

    test('no key is among the settings, the chats or the errors', () async {
      final b = await bench(radio: withFamily(), store: store, secrets: secrets);
      await b.settle();
      b.radio.before = (f) => f[0] == cmdSetChannel ? [[1, 3]] : null;
      b.link.drop();
      b.radio.slots = {0: public};
      await b.link.open();
      await b.settle();
      final said = [
        for (final key in [GroupKeys.keptKey, AppState.radioGroupsKey, AppState.deletedGroupsKey, AppState.markedFromKey]) await store.setting(key),
        for (final chat in await store.conversations()) '${chat.id} ${chat.title}',
        ...b.errors,
      ].join(' ');
      expect(said, isNot(contains(hexOf(1))));
      expect(said, isNot(contains(base64.encode(keyOf(1)))));
    });
  });
}
