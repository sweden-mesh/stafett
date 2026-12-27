import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/store/chat_store.dart';

import '../radio/support.dart';

final secret = List<int>.generate(16, (i) => 0xC0 + i);
final otherSecret = List<int>.generate(16, (i) => 0x30 + i);
final prat = ChannelSlot.parse(Uint8List.fromList(channelFrame(2, '#prat', secret: secret)));
final hemlig = ChannelSlot.parse(Uint8List.fromList(channelFrame(3, 'Hemlig', secret: otherSecret)));
final ada = Contact.parse(Uint8List.fromList(contactFrame(seed: 1, name: 'Ada')));
final bo = Contact.parse(Uint8List.fromList(contactFrame(seed: 2, name: 'Bo')));

final pratId = ConversationId.channel(prat);
final hemligId = ConversationId.channel(hemlig);
final adaId = ConversationId.contact(ada);
final boId = ConversationId.contact(bo);

ChannelMessage onChannel(String text, {String? from = 'Ada', int time = 1000, int slot = 2, int pathLength = 1, double? snr = 5}) =>
    ChannelMessage(channelIndex: slot, senderName: from, pathLength: pathLength, textType: 0, senderTime: time, text: text, snr: snr);

DirectMessage direct(String text, {Contact? from, int time = 1000}) => DirectMessage(
  senderKeyPrefix: Uint8List.fromList((from ?? ada).publicKey.sublist(0, 6)),
  pathLength: 0xFF,
  textType: 0,
  senderTime: time,
  text: text,
  snr: 5,
);

OutgoingMessage out(int id, String text, {int? channel, DeliveryState state = DeliveryState.sending, int attempts = 0, int time = 2000}) =>
    OutgoingMessage(id: id, channelIndex: channel, text: text, senderTime: time, state: state, attempts: attempts);

/// The public keys of two radios of the owner, as the store keeps them.
final one = 'a1' * 32, two = 'b2' * 32;

/// A clock that the test moves.
class Clock {
  DateTime at = DateTime.fromMillisecondsSinceEpoch(1800000000000);

  DateTime call() => at;

  void tick([int ms = 1000]) => at = at.add(Duration(milliseconds: ms));
}

/// The rules of [ChatStore], for any store that [open] gives.
void storeRules(String name, Future<ChatStore> Function(DateTime Function() now) open) {
  group(name, () {
    late Clock clock;
    late ChatStore store;

    setUp(() async {
      clock = Clock();
      store = await open(clock.call);
    });
    tearDown(() => store.close());

    test('starts with nothing', () async {
      expect(await store.conversations(), isEmpty);
      expect(await store.conversation(adaId), isNull);
      expect(await store.messages(adaId), isEmpty);
      expect(await store.setting('x'), isNull);
    });

    test('a kept conversation is there with its title, no message time and nothing unread', () async {
      await store.keepConversation(adaId, title: 'Ada');
      final kept = (await store.conversation(adaId))!;
      expect(kept.id, adaId);
      expect(kept.title, 'Ada');
      expect(kept.lastMessageAt, isNull);
      expect(kept.unread, 0);
      expect((await store.conversations()).map((c) => c.id), [adaId]);
    });

    test('the title kept is the latest given, and the conversation stays one', () async {
      await store.keepConversation(adaId, title: 'Ada');
      await store.addIncoming(adaId, direct('hej'), title: 'Ada L');
      expect((await store.conversation(adaId))!.title, 'Ada L');
      await store.addOutgoing(adaId, out(1, 'hej själv'), title: 'Ada Lovelace');
      expect((await store.conversation(adaId))!.title, 'Ada Lovelace');
      await store.keepConversation(adaId, title: 'A');
      final all = await store.conversations();
      expect(all, hasLength(1));
      expect(all.single.title, 'A');
      expect(all.single.unread, 1);
      expect(await store.messages(adaId), hasLength(2));
    });

    test('an incoming channel message is kept with its sender, both times and no state', () async {
      expect(await store.addIncoming(pratId, onChannel('hallå', from: 'Bo', time: 1234), title: '#prat'), isTrue);
      final message = (await store.messages(pratId)).single;
      expect(message.conversation, pratId);
      expect(message.outgoing, isFalse);
      expect(message.text, 'hallå');
      expect(message.senderName, 'Bo');
      expect(message.senderTime, 1234);
      expect(message.localTime, clock.at);
      expect(message.state, isNull);
      expect(message.attempts, 0);
      expect((await store.conversation(pratId))!.title, '#prat');
    });

    test('an incoming direct message is kept without a sender name', () async {
      await store.addIncoming(adaId, direct('hej', time: 77), title: 'Ada');
      final message = (await store.messages(adaId)).single;
      expect(message.senderName, isNull);
      expect(message.senderTime, 77);
      expect(message.text, 'hej');
      expect(message.outgoing, isFalse);
    });

    test('a channel message without a name is kept without one', () async {
      await store.addIncoming(pratId, onChannel('bara text', from: null), title: '#prat');
      expect((await store.messages(pratId)).single.senderName, isNull);
    });

    test('the radios an incoming message passed are kept when they are known, and read back with its other things', () async {
      await store.addIncoming(pratId, onChannel('känd väg', pathLength: 2), title: '#prat', hops: Uint8List.fromList([0x4C, 0x5A]));
      await store.addIncoming(pratId, onChannel('okänd väg', time: 1001, pathLength: 2), title: '#prat');
      await store.addIncoming(pratId, onChannel('två byte', time: 1002, pathLength: 0x41), title: '#prat', hops: Uint8List.fromList([1, 2]));
      final kept = await store.messages(pratId);
      expect(kept[0].hops, [0x4C, 0x5A]);
      expect(kept[0].bytesPerHop, 1);
      expect(kept[1].hops, isNull);
      expect(kept[2].hops, [1, 2]);
      expect(kept[2].bytesPerHop, 2);
    });

    test('how the radio heard an incoming message is kept with it when known, and read back as it was given', () async {
      await store.addIncoming(pratId, onChannel('stark', pathLength: 1), title: '#prat', hops: Uint8List.fromList([7]), snr: 6.25, rssi: -90);
      await store.addIncoming(pratId, onChannel('svag', time: 1001, pathLength: 1), title: '#prat', hops: Uint8List.fromList([7]), snr: -3.5, rssi: -116);
      await store.addIncoming(pratId, onChannel('okänd', time: 1002, pathLength: 1), title: '#prat');
      final kept = await store.messages(pratId);
      expect((kept[0].snr, kept[0].rssi), (6.25, -90));
      expect((kept[1].snr, kept[1].rssi), (-3.5, -116));
      expect((kept[2].snr, kept[2].rssi), (null, null), reason: 'not known is kept as not known, not as 0');
    });

    test('how an incoming message came is kept: the radios that passed it on, or a learned route; an outgoing one has none', () async {
      await store.addIncoming(pratId, onChannel('rakt', pathLength: 0), title: '#prat');
      await store.addIncoming(pratId, onChannel('via tre', time: 1001, pathLength: 3), title: '#prat');
      // Two bytes for each hop: the count is in the low six bits.
      await store.addIncoming(pratId, onChannel('via två', time: 1002, pathLength: 0x42), title: '#prat');
      await store.addIncoming(adaId, direct('känd väg'), title: 'Ada');
      await store.addOutgoing(adaId, out(1, 'ut'), title: 'Ada');
      expect((await store.messages(pratId)).map((m) => m.route), [0, 3, 2]);
      expect((await store.messages(adaId)).map((m) => m.route), [-1, null]);
      await store.updateOutgoing(out(1, 'ut', state: DeliveryState.sent, attempts: 1));
      expect((await store.messages(adaId)).last.route, isNull);
    });

    test('an incoming message that comes again is stored once and counted once', () async {
      expect(await store.addIncoming(pratId, onChannel('hallå'), title: '#prat'), isTrue);
      clock.tick();
      // The radio hands it over again: another slot index, path and signal do not make it new.
      expect(await store.addIncoming(pratId, onChannel('hallå', slot: 5, pathLength: 3, snr: -2), title: '#prat'), isFalse);
      expect(await store.messages(pratId), hasLength(1));
      final kept = (await store.conversation(pratId))!;
      expect(kept.unread, 1);
      expect(kept.lastMessageAt, clock.at.subtract(const Duration(seconds: 1)));

      expect(await store.addIncoming(adaId, direct('hej'), title: 'Ada'), isTrue);
      expect(await store.addIncoming(adaId, direct('hej'), title: 'Ada'), isFalse);
      expect(await store.messages(adaId), hasLength(1));
      expect((await store.conversation(adaId))!.unread, 1);
    });

    test('another text, time, sender or conversation makes another message', () async {
      await store.addIncoming(pratId, onChannel('hallå'), title: '#prat');
      expect(await store.addIncoming(pratId, onChannel('hallå!'), title: '#prat'), isTrue);
      expect(await store.addIncoming(pratId, onChannel('hallå', time: 1001), title: '#prat'), isTrue);
      expect(await store.addIncoming(pratId, onChannel('hallå', from: 'Bo'), title: '#prat'), isTrue);
      expect(await store.addIncoming(pratId, onChannel('hallå', from: null), title: '#prat'), isTrue);
      expect(await store.addIncoming(hemligId, onChannel('hallå'), title: 'Hemlig'), isTrue);
      expect(await store.messages(pratId), hasLength(5));
      expect(await store.messages(hemligId), hasLength(1));

      await store.addIncoming(adaId, direct('hej'), title: 'Ada');
      expect(await store.addIncoming(boId, direct('hej'), title: 'Bo'), isTrue);
    });

    test('what was sent in a conversation at a time is found, and nothing else', () async {
      await store.addOutgoing(pratId, out(1, 'ett', channel: 2, time: 7), title: prat.name, radio: one);
      await store.addOutgoing(pratId, out(2, 'två', channel: 2, time: 7), title: prat.name);
      await store.addOutgoing(pratId, out(3, 'senare', channel: 2, time: 8), title: prat.name);
      await store.addOutgoing(hemligId, out(4, 'annan grupp', channel: 3, time: 7), title: hemlig.name);
      await store.addIncoming(pratId, onChannel('hört', time: 7), title: prat.name);
      final found = await store.sentAt(pratId, 7);
      expect([for (final m in found) (m.text, m.radio)], [('ett', one), ('två', null)]);
      expect(await store.sentAt(pratId, 9), isEmpty);
    });

    test('an outgoing message with the words of an incoming one is not a duplicate of it', () async {
      await store.addIncoming(adaId, direct('hej', time: 2000), title: 'Ada');
      await store.addOutgoing(adaId, out(1, 'hej', time: 2000), title: 'Ada');
      await store.addOutgoing(adaId, out(2, 'ok', time: 2000), title: 'Ada');
      expect(await store.addIncoming(adaId, direct('ok', time: 2000), title: 'Ada'), isTrue);
      await store.addOutgoing(adaId, out(3, 'ok', time: 2000), title: 'Ada');
      expect((await store.messages(adaId)).map((m) => m.outgoing), [false, true, true, false, true]);
    });

    test('unread counts incoming messages per conversation, and opening clears only that one', () async {
      await store.addIncoming(pratId, onChannel('ett'), title: '#prat');
      await store.addIncoming(pratId, onChannel('två'), title: '#prat');
      await store.addIncoming(adaId, direct('hej'), title: 'Ada');
      expect((await store.conversation(pratId))!.unread, 2);
      expect((await store.conversation(adaId))!.unread, 1);
      await store.markRead(pratId);
      expect((await store.conversation(pratId))!.unread, 0);
      expect((await store.conversation(adaId))!.unread, 1);
      await store.addIncoming(pratId, onChannel('tre'), title: '#prat');
      expect((await store.conversation(pratId))!.unread, 1);
      expect(await store.messages(pratId), hasLength(3));
    });

    test('an outgoing message and its states do not count as unread', () async {
      await store.addOutgoing(adaId, out(1, 'hej'), title: 'Ada');
      await store.updateOutgoing(out(1, 'hej', state: DeliveryState.delivered, attempts: 1));
      expect((await store.conversation(adaId))!.unread, 0);
    });

    test('opening a conversation that is not there makes none', () async {
      await store.markRead(adaId);
      expect(await store.conversations(), isEmpty);
    });

    test('an outgoing message is kept with its state, attempts and times', () async {
      final id = await store.addOutgoing(pratId, out(1, 'hallå', channel: 2, time: 4321), title: '#prat');
      final message = (await store.messages(pratId)).single;
      expect(message.id, id);
      expect(message.outgoing, isTrue);
      expect(message.text, 'hallå');
      expect(message.senderName, isNull);
      expect(message.senderTime, 4321);
      expect(message.localTime, clock.at);
      expect(message.state, DeliveryState.sending);
      expect(message.attempts, 0);
    });

    test('every state the outbox has is kept and read back', () async {
      await store.addOutgoing(adaId, out(1, 'hej'), title: 'Ada');
      for (final state in DeliveryState.values) {
        expect(await store.updateOutgoing(out(1, 'hej', state: state, attempts: 2)), isTrue);
        final message = (await store.messages(adaId)).single;
        expect(message.state, state);
        expect(message.attempts, 2);
      }
    });

    test('a report changes only its own message', () async {
      await store.addOutgoing(adaId, out(1, 'ett'), title: 'Ada');
      await store.addOutgoing(adaId, out(2, 'två'), title: 'Ada');
      await store.addIncoming(adaId, direct('svar'), title: 'Ada');
      await store.updateOutgoing(out(2, 'två', state: DeliveryState.delivered, attempts: 1));
      final messages = await store.messages(adaId);
      expect(messages.map((m) => m.state), [DeliveryState.sending, DeliveryState.delivered, null]);
      expect(messages.map((m) => m.attempts), [0, 1, 0]);
      expect(messages.map((m) => m.text), ['ett', 'två', 'svar']);
    });

    test('a report for a message that is not kept stores nothing', () async {
      expect(await store.updateOutgoing(out(9, 'vilse', state: DeliveryState.sent, attempts: 1)), isFalse);
      expect(await store.conversations(), isEmpty);
    });

    test('adding the same outbox message again leaves the kept one as it is', () async {
      final first = await store.addOutgoing(adaId, out(1, 'hej'), title: 'Ada');
      await store.updateOutgoing(out(1, 'hej', state: DeliveryState.sent, attempts: 1));
      expect(await store.addOutgoing(adaId, out(1, 'hej'), title: 'Ada'), first);
      final message = (await store.messages(adaId)).single;
      expect(message.state, DeliveryState.sent);
      expect(message.attempts, 1);
    });

    test('settling ends what was sending or sent, and only that', () async {
      var id = 0;
      for (final state in DeliveryState.values) {
        await store.addOutgoing(adaId, out(++id, state.name, state: state, attempts: 1), title: 'Ada');
      }
      await store.addIncoming(adaId, direct('svar'), title: 'Ada');
      expect(await store.settleOutgoing(), 2);
      final after = {for (final m in await store.messages(adaId)) m.text: m.state};
      expect(after, {
        'sending': DeliveryState.notConfirmed,
        'sent': DeliveryState.notConfirmed,
        'delivered': DeliveryState.delivered,
        'repeated': DeliveryState.repeated,
        'heardNearby': DeliveryState.heardNearby,
        'notConfirmed': DeliveryState.notConfirmed,
        'failed': DeliveryState.failed,
        'svar': null,
      });
      expect((await store.messages(adaId)).map((m) => m.attempts), [1, 1, 1, 1, 1, 1, 1, 0]);
      expect(await store.settleOutgoing(), 0);
    });

    test('after settling, the old outbox ids are let go: the next outbox counts from 1 again', () async {
      await store.addOutgoing(adaId, out(1, 'gammal', state: DeliveryState.delivered, attempts: 1), title: 'Ada');
      await store.settleOutgoing();
      expect(await store.updateOutgoing(out(1, 'gammal', state: DeliveryState.failed)), isFalse);
      final fresh = await store.addOutgoing(adaId, out(1, 'ny'), title: 'Ada');
      await store.updateOutgoing(out(1, 'ny', state: DeliveryState.sent, attempts: 1));
      final messages = await store.messages(adaId);
      expect(messages.map((m) => m.text), ['gammal', 'ny']);
      expect(messages.map((m) => m.state), [DeliveryState.delivered, DeliveryState.sent]);
      expect(messages.last.id, fresh);
    });

    test('two outboxes that both count from 1 keep their messages apart', () async {
      final a = await store.addOutgoing(adaId, out(1, 'från en'), title: 'Ada', outbox: 'one');
      final b = await store.addOutgoing(adaId, out(1, 'från två'), title: 'Ada', outbox: 'two');
      expect(b, isNot(a));
      expect(await store.addOutgoing(adaId, out(1, 'från en'), title: 'Ada', outbox: 'one'), a, reason: 'the same outbox and id: the same message');
      expect(await store.updateOutgoing(out(1, 'från två', state: DeliveryState.delivered, attempts: 2), outbox: 'two'), isTrue);
      expect((await store.messages(adaId)).map((m) => (m.text, m.state, m.attempts)), [
        ('från en', DeliveryState.sending, 0),
        ('från två', DeliveryState.delivered, 2),
      ]);
      expect(await store.updateOutgoing(out(1, 'från en', state: DeliveryState.failed)), isFalse, reason: 'the outbox without a name is a third one');
    });

    test('settling one outbox leaves the other radio\'s messages on their way', () async {
      await store.addOutgoing(adaId, out(1, 'en'), title: 'Ada', outbox: 'one');
      await store.addOutgoing(adaId, out(1, 'två', state: DeliveryState.sent, attempts: 1), title: 'Ada', outbox: 'two');
      expect(await store.settleOutgoing(outbox: 'one'), 1);
      expect((await store.messages(adaId)).map((m) => m.state), [DeliveryState.notConfirmed, DeliveryState.sent]);
      expect(await store.updateOutgoing(out(1, 'en', state: DeliveryState.delivered), outbox: 'one'), isFalse, reason: 'its ids are let go');
      expect(await store.updateOutgoing(out(1, 'två', state: DeliveryState.delivered, attempts: 1), outbox: 'two'), isTrue);
      await store.addOutgoing(adaId, out(1, 'en igen'), title: 'Ada', outbox: 'one');
      expect((await store.messages(adaId)).map((m) => m.text), ['en', 'två', 'en igen']);
      expect(await store.settleOutgoing(outbox: 'three'), 0, reason: 'no such outbox');
    });

    test('settling without a name ends every outbox, and the same id in two of them is no clash', () async {
      await store.addOutgoing(adaId, out(1, 'en'), title: 'Ada', outbox: 'one');
      await store.addOutgoing(adaId, out(1, 'två'), title: 'Ada', outbox: 'two');
      await store.addOutgoing(adaId, out(1, 'tre'), title: 'Ada');
      expect(await store.settleOutgoing(), 3);
      expect((await store.messages(adaId)).map((m) => m.state).toSet(), {DeliveryState.notConfirmed});
      for (final outbox in ['one', 'two', '']) {
        expect(await store.updateOutgoing(out(1, 'x'), outbox: outbox), isFalse);
      }
    });

    test('a message keeps the radio it went through, and one without is known to have none', () async {
      await store.addIncoming(pratId, onChannel('hej'), title: '#prat', radio: one);
      expect(await store.addIncoming(pratId, onChannel('hej'), title: '#prat', radio: two), isFalse, reason: 'both radios heard it');
      await store.addIncoming(pratId, onChannel('utan', time: 1001), title: '#prat');
      await store.addOutgoing(pratId, out(1, 'svar', channel: 2), title: '#prat', radio: two);
      expect((await store.messages(pratId)).map((m) => m.radio), [one, null, two]);
    });

    test('a message keeps the name of the radio it was sent from when that is said, through every later report', () async {
      await store.addOutgoing(adaId, out(1, 'från första'), title: 'Ada', radio: one);
      await store.addOutgoing(adaId, out(2, 'från andra'), title: 'Ada', radio: two, sentFrom: 'Reserv');
      await store.updateOutgoing(out(2, 'från andra', state: DeliveryState.delivered, attempts: 1), radio: two);
      await store.settleOutgoing();
      expect((await store.messages(adaId)).map((m) => (m.sentFrom, m.radio)), [(null, one), ('Reserv', two)]);
    });

    test('a message written before a radio was there gets the one that is told of it first, and keeps it', () async {
      await store.addOutgoing(adaId, out(1, 'hej'), title: 'Ada');
      await store.updateOutgoing(out(1, 'hej'));
      expect((await store.messages(adaId)).single.radio, isNull);
      await store.updateOutgoing(out(1, 'hej', state: DeliveryState.sent, attempts: 1), radio: one);
      await store.updateOutgoing(out(1, 'hej', state: DeliveryState.delivered, attempts: 1), radio: two);
      expect((await store.messages(adaId)).single.radio, one);
      await store.updateOutgoing(out(1, 'hej', state: DeliveryState.delivered, attempts: 1));
      expect((await store.messages(adaId)).single.radio, one);
    });

    test('what is not a public key is refused as a radio, and nothing is kept', () async {
      await store.addOutgoing(adaId, out(1, 'hej'), title: 'Ada');
      for (final wrong in ['', 'a1', 'A1' * 32, 'g1' * 32, '${'a1' * 32}a']) {
        await expectLater(() => store.addIncoming(adaId, direct('x'), title: 'Ada', radio: wrong), throwsArgumentError);
        await expectLater(() => store.addOutgoing(adaId, out(2, 'x'), title: 'Ada', radio: wrong), throwsArgumentError);
        await expectLater(() => store.updateOutgoing(out(1, 'x', state: DeliveryState.failed), radio: wrong), throwsArgumentError);
      }
      final kept = (await store.messages(adaId)).single;
      expect((kept.text, kept.state, kept.radio), ('hej', DeliveryState.sending, null));
    });

    test('a message of the other kind is refused and nothing is kept', () async {
      expect(() => store.addIncoming(adaId, onChannel('hallå'), title: 'Ada'), throwsArgumentError);
      expect(() => store.addIncoming(pratId, direct('hej'), title: '#prat'), throwsArgumentError);
      expect(() => store.addOutgoing(adaId, out(1, 'hallå', channel: 2), title: 'Ada'), throwsArgumentError);
      expect(() => store.addOutgoing(pratId, out(2, 'hej'), title: '#prat'), throwsArgumentError);
      expect(await store.conversations(), isEmpty);
    });

    test('conversations come latest message first, the empty ones last', () async {
      await store.keepConversation(boId, title: 'Bo');
      await store.addIncoming(pratId, onChannel('ett'), title: '#prat');
      clock.tick();
      await store.addIncoming(adaId, direct('hej'), title: 'Ada');
      clock.tick();
      await store.keepConversation(hemligId, title: 'Hemlig');
      expect((await store.conversations()).map((c) => c.title), ['Ada', '#prat', 'Hemlig', 'Bo']);
      expect((await store.conversation(adaId))!.lastMessageAt, clock.at.subtract(const Duration(seconds: 1)));

      await store.addOutgoing(pratId, out(1, 'två', channel: 2), title: '#prat');
      expect((await store.conversations()).map((c) => c.title), ['#prat', 'Ada', 'Hemlig', 'Bo']);
      expect((await store.conversation(pratId))!.lastMessageAt, clock.at);
    });

    test('a change of state and an opening do not move a conversation', () async {
      await store.addOutgoing(adaId, out(1, 'hej'), title: 'Ada');
      final at = clock.at;
      clock.tick();
      await store.addIncoming(pratId, onChannel('ett'), title: '#prat');
      clock.tick();
      await store.updateOutgoing(out(1, 'hej', state: DeliveryState.delivered, attempts: 1));
      await store.settleOutgoing();
      await store.markRead(adaId);
      expect((await store.conversation(adaId))!.lastMessageAt, at);
      expect((await store.conversations()).map((c) => c.title), ['#prat', 'Ada']);
    });

    test('messages come oldest first, the latest ones when there are more than asked for', () async {
      for (var i = 1; i <= 5; i++) {
        await store.addIncoming(adaId, direct('nr $i', time: i), title: 'Ada');
        await store.addIncoming(boId, direct('annan $i', time: i), title: 'Bo');
      }
      expect((await store.messages(adaId)).map((m) => m.text), ['nr 1', 'nr 2', 'nr 3', 'nr 4', 'nr 5']);
      final latest = await store.messages(adaId, limit: 2);
      expect(latest.map((m) => m.text), ['nr 4', 'nr 5']);
      final above = await store.messages(adaId, limit: 2, before: latest.first.id);
      expect(above.map((m) => m.text), ['nr 2', 'nr 3']);
      final first = await store.messages(adaId, limit: 2, before: above.first.id);
      expect(first.map((m) => m.text), ['nr 1']);
      expect(await store.messages(adaId, before: first.single.id), isEmpty);
      final ids = (await store.messages(adaId)).map((m) => m.id).toList();
      expect(ids, [...ids]..sort());
    });

    group('merging', () {
      final unknown = ConversationId.unknownSender(ada.publicKey.sublist(0, 6));

      test('moves the messages in the order they were stored, and the old conversation is gone', () async {
        await store.addIncoming(unknown, direct('ett', time: 1), title: '?');
        await store.addIncoming(adaId, direct('två', time: 2), title: 'Ada');
        await store.addOutgoing(adaId, out(1, 'tre'), title: 'Ada');
        await store.addIncoming(unknown, direct('fyra', time: 4), title: '?');
        await store.addIncoming(boId, direct('annan'), title: 'Bo');
        expect(await store.mergeConversation(unknown, adaId, title: 'Ada L'), isTrue);
        expect(await store.conversation(unknown), isNull);
        expect(await store.messages(unknown), isEmpty);
        final messages = await store.messages(adaId);
        expect(messages.map((m) => m.text), ['ett', 'två', 'tre', 'fyra']);
        expect(messages.every((m) => m.conversation == adaId), isTrue);
        expect(messages.map((m) => m.outgoing), [false, false, true, false]);
        expect((await store.conversation(adaId))!.title, 'Ada L');
        expect((await store.conversations()).map((c) => c.id), unorderedEquals([adaId, boId]));
        expect((await store.messages(boId)).single.text, 'annan');
      });

      test('adds the unread counts and keeps the later of the latest times', () async {
        await store.addIncoming(adaId, direct('ett', time: 1), title: 'Ada');
        clock.tick();
        await store.addIncoming(unknown, direct('två', time: 2), title: '?');
        await store.addIncoming(unknown, direct('tre', time: 3), title: '?');
        final late = clock.at;
        await store.mergeConversation(unknown, adaId, title: 'Ada');
        var kept = (await store.conversation(adaId))!;
        expect(kept.unread, 3);
        expect(kept.lastMessageAt, late);

        // The other way round: the one moved is the older.
        await store.addIncoming(unknown, direct('gammal', time: 4), title: '?');
        clock.tick();
        await store.addIncoming(adaId, direct('ny', time: 5), title: 'Ada');
        await store.mergeConversation(unknown, adaId, title: 'Ada');
        kept = (await store.conversation(adaId))!;
        expect(kept.unread, 5);
        expect(kept.lastMessageAt, clock.at);
      });

      test('into a conversation that is not there yet makes it, with everything', () async {
        await store.addIncoming(unknown, direct('ett'), title: '?');
        final at = clock.at;
        clock.tick();
        expect(await store.mergeConversation(unknown, adaId, title: 'Ada'), isTrue);
        final kept = (await store.conversations()).single;
        expect(kept.id, adaId);
        expect(kept.title, 'Ada');
        expect(kept.unread, 1);
        expect(kept.lastMessageAt, at);
        // An empty one into an empty one: still no time.
        await store.keepConversation(unknown, title: '?');
        await store.mergeConversation(unknown, boId, title: 'Bo');
        expect((await store.conversation(boId))!.lastMessageAt, isNull);
      });

      test('drops an incoming message the other conversation holds already, and keeps outgoing ones', () async {
        await store.addIncoming(adaId, direct('hej', time: 7), title: 'Ada');
        await store.addOutgoing(adaId, out(1, 'svar', time: 7), title: 'Ada');
        await store.addIncoming(unknown, direct('hej', time: 7), title: '?');
        await store.addIncoming(unknown, direct('svar', time: 7), title: '?');
        await store.addIncoming(unknown, direct('mer', time: 8), title: '?');
        await store.addOutgoing(unknown, out(2, 'hej', time: 7), title: '?');
        // The same words at another time are another message.
        await store.addIncoming(unknown, direct('hej', time: 9), title: '?');
        await store.mergeConversation(unknown, adaId, title: 'Ada');
        expect((await store.messages(adaId)).map((m) => '${m.outgoing ? 'ut' : 'in'} ${m.text}'), [
          'in hej',
          'ut svar',
          'in svar',
          'in mer',
          'ut hej',
          'in hej',
        ]);
        // The moved messages are known there now: the radio handing one over again adds nothing.
        expect(await store.addIncoming(adaId, direct('mer', time: 8), title: 'Ada'), isFalse);
      });

      test('a moved message keeps its radio', () async {
        await store.addIncoming(adaId, direct('hej'), title: 'Ada', radio: one);
        await store.mergeConversation(adaId, boId, title: 'Bo');
        expect((await store.messages(boId)).single.radio, one);
      });

      test('a report still finds an outgoing message that was moved', () async {
        await store.addOutgoing(boId, out(1, 'hej'), title: 'Bo');
        await store.mergeConversation(boId, adaId, title: 'Ada');
        expect(await store.updateOutgoing(out(1, 'hej', state: DeliveryState.delivered, attempts: 1)), isTrue);
        expect((await store.messages(adaId)).single.state, DeliveryState.delivered);
      });

      test('nothing to move changes nothing; channels and a conversation into itself are refused', () async {
        await store.addIncoming(adaId, direct('hej'), title: 'Ada');
        await store.addIncoming(pratId, onChannel('hallå'), title: '#prat');
        var events = 0;
        final listening = store.changes.listen((_) => events++);
        expect(await store.mergeConversation(unknown, adaId, title: 'Annan'), isFalse);
        expect(() => store.mergeConversation(pratId, adaId, title: 'x'), throwsArgumentError);
        expect(() => store.mergeConversation(adaId, pratId, title: 'x'), throwsArgumentError);
        expect(() => store.mergeConversation(adaId, adaId, title: 'x'), throwsArgumentError);
        await pumpEventQueue();
        expect(events, 0);
        expect((await store.conversation(adaId))!.title, 'Ada');
        expect(await store.messages(adaId), hasLength(1));
        expect(await store.messages(pratId), hasLength(1));
        await store.mergeConversation(adaId, boId, title: 'Bo');
        await pumpEventQueue();
        expect(events, 1);
        await listening.cancel();
      });
    });

    group('muting', () {
      test('a conversation is not muted until it is set so, and can be set back', () async {
        await store.keepConversation(adaId, title: 'Ada');
        await store.keepConversation(boId, title: 'Bo');
        expect((await store.conversation(adaId))!.muted, isFalse);
        await store.setMuted(adaId, muted: true);
        expect((await store.conversation(adaId))!.muted, isTrue);
        expect((await store.conversation(boId))!.muted, isFalse, reason: 'only the one that was named');
        expect({for (final c in await store.conversations()) c.id: c.muted}, {adaId: true, boId: false});
        await store.setMuted(adaId, muted: false);
        expect((await store.conversation(adaId))!.muted, isFalse);
      });

      test('it stays through messages, a new title and an opening, and its messages are kept and counted', () async {
        await store.keepConversation(adaId, title: 'Ada');
        await store.setMuted(adaId, muted: true);
        await store.addIncoming(adaId, direct('hej'), title: 'Ada L');
        await store.addOutgoing(adaId, out(1, 'svar'), title: 'Ada L');
        expect((await store.conversation(adaId))!.unread, 1);
        await store.markRead(adaId);
        await store.keepConversation(adaId, title: 'Ada');
        final kept = (await store.conversation(adaId))!;
        expect(kept.muted, isTrue);
        expect(await store.messages(adaId), hasLength(2));
      });

      test('muting a conversation that is not there makes none', () async {
        await store.setMuted(adaId, muted: true);
        expect(await store.conversation(adaId), isNull);
        expect(await store.conversations(), isEmpty);
      });

      test('a mute with an end is over by itself once the clock reaches it, and one with no end is not', () async {
        await store.keepConversation(adaId, title: 'Ada');
        await store.keepConversation(boId, title: 'Bo');
        final end = clock.at.add(const Duration(hours: 1));
        await store.setMuted(adaId, muted: true, until: end);
        await store.setMuted(boId, muted: true);
        var ada = (await store.conversation(adaId))!;
        expect(ada.muted, isTrue);
        expect(ada.mutedUntil, end);
        expect((await store.conversation(boId))!.mutedUntil, isNull, reason: 'no end');
        clock.tick(const Duration(minutes: 59, seconds: 59).inMilliseconds);
        expect((await store.conversation(adaId))!.muted, isTrue, reason: 'a second before the end');
        clock.tick();
        ada = (await store.conversation(adaId))!;
        expect(ada.muted, isFalse, reason: 'at the end');
        expect(ada.mutedUntil, isNull);
        expect({for (final c in await store.conversations()) c.id: c.muted}, {adaId: false, boId: true});
        clock.tick(const Duration(days: 400).inMilliseconds);
        expect((await store.conversation(boId))!.muted, isTrue);
      });

      test('muting again changes the end, and unmuting takes it away', () async {
        await store.keepConversation(adaId, title: 'Ada');
        await store.setMuted(adaId, muted: true, until: clock.at.add(const Duration(hours: 1)));
        await store.setMuted(adaId, muted: true, until: clock.at.add(const Duration(hours: 8)));
        expect((await store.conversation(adaId))!.mutedUntil, clock.at.add(const Duration(hours: 8)));
        await store.setMuted(adaId, muted: true);
        expect((await store.conversation(adaId))!.mutedUntil, isNull);
        expect((await store.conversation(adaId))!.muted, isTrue);
        await store.setMuted(adaId, muted: false, until: clock.at.add(const Duration(hours: 1)));
        expect((await store.conversation(adaId))!.muted, isFalse);
        clock.tick(10);
        expect((await store.conversation(adaId))!.muted, isFalse, reason: 'an end means nothing without a mute');
      });

      test('a merge is muted until the later end, or with no end when either had none', () async {
        final unknown = ConversationId.unknownSender(ada.publicKey.sublist(0, 6));
        final soon = clock.at.add(const Duration(hours: 1)), later = clock.at.add(const Duration(hours: 4));
        for (final (from, into, until) in [(soon, later, later), (later, soon, later), (soon, null, null), (null, soon, null)]) {
          await store.keepConversation(unknown, title: 'x');
          await store.keepConversation(adaId, title: 'Ada');
          await store.setMuted(unknown, muted: true, until: from);
          await store.setMuted(adaId, muted: true, until: into);
          await store.mergeConversation(unknown, adaId, title: 'Ada');
          expect((await store.conversation(adaId))!.mutedUntil, until, reason: '$from into $into');
        }
        await store.keepConversation(unknown, title: 'x');
        await store.setMuted(unknown, muted: true, until: clock.at.subtract(const Duration(minutes: 1)));
        await store.setMuted(adaId, muted: true, until: soon);
        await store.mergeConversation(unknown, adaId, title: 'Ada');
        expect((await store.conversation(adaId))!.mutedUntil, soon, reason: 'a mute that is over counts for nothing');
        await store.keepConversation(unknown, title: 'x');
        await store.setMuted(unknown, muted: true, until: clock.at.subtract(const Duration(minutes: 1)));
        await store.setMuted(adaId, muted: false);
        await store.mergeConversation(unknown, adaId, title: 'Ada');
        expect((await store.conversation(adaId))!.muted, isFalse);
      });

      test('a merge is muted when either conversation was', () async {
        final unknown = ConversationId.unknownSender(ada.publicKey.sublist(0, 6));
        for (final (from, into, muted) in [(true, false, true), (false, true, true), (false, false, false), (true, true, true)]) {
          await store.keepConversation(unknown, title: 'x');
          await store.keepConversation(adaId, title: 'Ada');
          await store.setMuted(unknown, muted: from);
          await store.setMuted(adaId, muted: into);
          await store.mergeConversation(unknown, adaId, title: 'Ada');
          expect((await store.conversation(adaId))!.muted, muted, reason: '$from into $into');
        }
      });
    });

    group('archiving', () {
      test('a conversation is not archived until it is set so, and can be set back', () async {
        await store.addIncoming(pratId, onChannel('alla'), title: '#prat');
        await store.keepConversation(adaId, title: 'Ada');
        expect((await store.conversation(pratId))!.archived, isFalse);
        await store.setArchived(pratId, archived: true);
        expect((await store.conversation(pratId))!.archived, isTrue);
        expect({for (final c in await store.conversations()) c.id: c.archived}, {pratId: true, adaId: false});
        expect((await store.messages(pratId)).single.text, 'alla', reason: 'its messages stay');
        await store.setArchived(pratId, archived: false);
        expect((await store.conversation(pratId))!.archived, isFalse);
      });

      test('a new incoming message brings it back; an outgoing one, a title and an opening do not', () async {
        await store.addIncoming(pratId, onChannel('alla', time: 1), title: '#prat');
        await store.setArchived(pratId, archived: true);
        await store.addOutgoing(pratId, out(1, 'jag med', channel: 2), title: '#prat');
        await store.keepConversation(pratId, title: '#prat');
        await store.markRead(pratId);
        expect((await store.conversation(pratId))!.archived, isTrue);
        expect(await store.addIncoming(pratId, onChannel('alla', time: 1), title: '#prat'), isFalse);
        expect((await store.conversation(pratId))!.archived, isTrue, reason: 'a message kept already is no new one');
        await store.addIncoming(pratId, onChannel('nytt', time: 2), title: '#prat');
        expect((await store.conversation(pratId))!.archived, isFalse);
      });

      test('archiving what is not there makes nothing, and archiving twice says one change', () async {
        await store.setArchived(pratId, archived: true);
        expect(await store.conversation(pratId), isNull);
        await store.keepConversation(pratId, title: '#prat');
        var events = 0;
        final listening = store.changes.listen((_) => events++);
        await store.setArchived(pratId, archived: true);
        await store.setArchived(pratId, archived: true);
        await pumpEventQueue();
        expect(events, 1);
        await listening.cancel();
      });
    });

    group('deleting', () {
      test('takes the conversation and all its messages away, and no other', () async {
        await store.addIncoming(adaId, direct('hej'), title: 'Ada');
        await store.addOutgoing(adaId, out(1, 'svar'), title: 'Ada');
        await store.addIncoming(boId, direct('hallå', from: bo), title: 'Bo');
        await store.addIncoming(pratId, onChannel('alla'), title: '#prat');
        expect(await store.deleteConversation(adaId), isTrue);
        expect(await store.conversation(adaId), isNull);
        expect(await store.messages(adaId), isEmpty);
        expect((await store.conversations()).map((c) => c.id).toSet(), {boId, pratId});
        expect((await store.messages(boId)).single.text, 'hallå');
        expect((await store.messages(pratId)).single.text, 'alla');
      });

      test('a group is deleted like a chat with one person', () async {
        await store.addIncoming(pratId, onChannel('alla'), title: '#prat');
        await store.addOutgoing(pratId, out(1, 'jag med', channel: 2), title: '#prat');
        expect(await store.deleteConversation(pratId), isTrue);
        expect(await store.conversations(), isEmpty);
        expect(await store.messages(pratId), isEmpty);
      });

      test('deleting what is not there changes nothing and says so', () async {
        await store.addIncoming(boId, direct('hallå', from: bo), title: 'Bo');
        expect(await store.deleteConversation(adaId), isFalse);
        expect(await store.conversations(), hasLength(1));
      });

      test('a new message makes the conversation again: unmuted, with that message alone', () async {
        await store.addIncoming(pratId, onChannel('gammalt', time: 1), title: '#prat');
        await store.setMuted(pratId, muted: true);
        await store.deleteConversation(pratId);
        clock.tick();
        expect(await store.addIncoming(pratId, onChannel('nytt', time: 2), title: '#prat'), isTrue);
        final back = (await store.conversation(pratId))!;
        expect(back.unread, 1);
        expect(back.muted, isFalse);
        expect(back.lastMessageAt, clock.at);
        expect((await store.messages(pratId)).map((m) => m.text), ['nytt']);
      });

      test('a message that was kept before the delete is stored again when the radio hands it over again', () async {
        await store.addIncoming(adaId, direct('hej'), title: 'Ada');
        await store.deleteConversation(adaId);
        expect(await store.addIncoming(adaId, direct('hej'), title: 'Ada'), isTrue);
        expect(await store.addIncoming(adaId, direct('hej'), title: 'Ada'), isFalse);
      });

      test('a report of the outbox for a deleted message stores nothing, and its id can be used again', () async {
        await store.addOutgoing(adaId, out(1, 'på väg'), title: 'Ada');
        await store.deleteConversation(adaId);
        expect(await store.updateOutgoing(out(1, 'på väg', state: DeliveryState.sent, attempts: 1)), isFalse);
        expect(await store.conversations(), isEmpty);
        expect(await store.settleOutgoing(), 0);
        await store.addOutgoing(adaId, out(1, 'ny'), title: 'Ada');
        expect((await store.messages(adaId)).single.text, 'ny');
      });

      test('the settings stay', () async {
        await store.addIncoming(adaId, direct('hej'), title: 'Ada');
        await store.putSetting('a', 'b');
        await store.deleteConversation(adaId);
        expect(await store.setting('a'), 'b');
      });
    });

    group('names of a key', () {
      final adaKey = adaId.value.substring(2), boKey = boId.value.substring(2);

      test('a new pair is kept with its first and last seen; a kept one moves only its last seen', () async {
        final first = clock.at;
        expect(await store.keepName(adaKey, 'Ada', clock.at), isTrue);
        clock.tick();
        expect(await store.keepName(adaKey, 'Ada-2', clock.at), isTrue);
        clock.tick();
        expect(await store.keepName(adaKey, 'Ada', clock.at), isFalse);
        expect(await store.keptNames(), [
          KeptName(key: adaKey, name: 'Ada', firstSeen: first, lastSeen: clock.at),
          KeptName(key: adaKey, name: 'Ada-2', firstSeen: first.add(const Duration(seconds: 1)), lastSeen: first.add(const Duration(seconds: 1))),
        ]);
      });

      test('one name under two keys is two pairs, by key', () async {
        await store.keepName(boKey, 'Ada', clock.at);
        await store.keepName(adaKey, 'Ada', clock.at);
        expect((await store.keptNames()).map((n) => n.key), [adaKey, boKey]..sort());
      });

      test('a key that is not 64 hex digits is refused', () async {
        expect(() => store.keepName(adaKey.substring(2), 'Ada', clock.at), throwsArgumentError);
        expect(() => store.keepName(adaKey.toUpperCase(), 'Ada', clock.at), throwsArgumentError);
        expect(await store.keptNames(), isEmpty);
      });

      test('a deleted chat leaves its names', () async {
        await store.addIncoming(adaId, direct('hej'), title: 'Ada');
        await store.keepName(adaKey, 'Ada', clock.at);
        await store.deleteConversation(adaId);
        expect(await store.keptNames(), hasLength(1));
      });
    });

    group('the radios\' contacts', () {
      KeptContact of(Contact contact, {Set<String> radios = const {}}) =>
          KeptContact.of(contact, key: ConversationId.contact(contact).value.substring(2), radios: radios);
      final adaKey = of(ada).key, boKey = of(bo).key;
      final placed = KeptContact(
        key: boKey, name: 'Bo 🏡', typeCode: 2, latitude: 57.782614, longitude: -14.161788, lastAdvert: 4294967295, lastModified: 7, radios: const {},
      );

      test('are kept as given, by key, each with the radios that hold it', () async {
        expect(await store.keptContacts(), isEmpty);
        await store.keepContacts(one, put: [placed, of(ada)], gone: const []);
        await store.keepContacts(two, put: [of(ada)], gone: const []);
        expect(await store.keptContacts(), [of(ada, radios: {one, two}), placed.heldBy({one})]);
      });

      test('given again it has the new words, and is still held by both', () async {
        await store.keepContacts(one, put: [of(ada)], gone: const []);
        final renamed = Contact.parse(Uint8List.fromList(contactFrame(seed: 1, name: 'Ada-2', lastAdvert: 1700000900, lat: 57000000)));
        await store.keepContacts(two, put: [of(renamed)], gone: const []);
        await store.keepContacts(two, put: [of(renamed)], gone: const []);
        expect(await store.keptContacts(), [of(renamed, radios: {one, two})]);
      });

      test('a radio lets go of its own only; the last one takes the contact away, unless there is a conversation', () async {
        await store.keepContacts(one, put: [of(ada), of(bo)], gone: const []);
        await store.keepContacts(two, put: [of(ada)], gone: const []);
        await store.addIncoming(boId, direct('hej', from: bo), title: 'Bo');
        await store.keepContacts(one, put: const [], gone: [adaKey, boKey, 'c3' * 32]);
        expect(await store.keptContacts(), [of(ada, radios: {two}), of(bo)]);
        await store.deleteConversation(boId);
        await store.keepContacts(two, put: const [], gone: [adaKey]);
        expect(await store.keptContacts(), isEmpty);
      });

      test('a key that is not 64 hex digits is refused, and nothing is kept', () async {
        final wrong = KeptContact(key: 'ab', name: '', typeCode: 1, latitude: 0, longitude: 0, lastAdvert: 0, lastModified: 0, radios: const {});
        await expectLater(store.keepContacts('radio-1', put: [of(ada)], gone: const []), throwsArgumentError);
        await expectLater(store.keepContacts(one, put: [of(ada), wrong], gone: const []), throwsArgumentError);
        expect(await store.keptContacts(), isEmpty);
      });

      test('are not said among the changes: a radio hears its contacts all the time', () async {
        var events = 0;
        final listening = store.changes.listen((_) => events++);
        await store.keepContacts(one, put: [of(ada)], gone: const []);
        await store.keepContacts(one, put: const [], gone: [adaKey]);
        await pumpEventQueue();
        expect(events, 0);
        await listening.cancel();
      });
    });

    test('a setting is kept, replaced and taken away', () async {
      await store.putSetting('a', 'ett');
      await store.putSetting('b', 'två');
      expect(await store.setting('a'), 'ett');
      await store.putSetting('a', 'nytt');
      expect(await store.setting('a'), 'nytt');
      expect(await store.setting('b'), 'två');
      await store.putSetting('a', null);
      expect(await store.setting('a'), isNull);
      expect(await store.setting('b'), 'två');
    });

    test("the owner's scope is automatic until saved, and each kind comes back", () async {
      expect(await store.loadOwnerScope(), const OwnerScope.automatic());
      for (final scope in [OwnerScope.named('se-jkp'), const OwnerScope.noScope(), OwnerScope.named('none'), const OwnerScope.automatic()]) {
        await store.saveOwnerScope(scope);
        expect(await store.loadOwnerScope(), scope);
      }
      await store.saveOwnerScope(OwnerScope.named('se'));
      // The name it is kept under is in every owner's file: it does not change.
      expect(await store.setting('scope.owner'), 'scope:se');
    });

    test('changes says one event for each call that changed something, none for the others', () async {
      var events = 0;
      final listening = store.changes.listen((_) => events++);
      Future<int> after(Future<Object?> Function() call) async {
        events = 0;
        await call();
        await pumpEventQueue();
        return events;
      }

      expect(await after(() => store.keepConversation(boId, title: 'Bo')), 1);
      expect(await after(() => store.addIncoming(adaId, direct('hej'), title: 'Ada')), 1);
      expect(await after(() => store.addIncoming(adaId, direct('hej'), title: 'Ada')), 0);
      expect(await after(() => store.markRead(adaId)), 1);
      expect(await after(() => store.markRead(adaId)), 0);
      expect(await after(() => store.addOutgoing(adaId, out(1, 'svar'), title: 'Ada')), 1);
      expect(await after(() => store.updateOutgoing(out(1, 'svar', state: DeliveryState.sent, attempts: 1))), 1);
      expect(await after(() => store.updateOutgoing(out(5, 'vilse'))), 0);
      expect(await after(() => store.settleOutgoing()), 1);
      expect(await after(() => store.settleOutgoing()), 0);
      expect(await after(() => store.putSetting('a', 'b')), 1);
      expect(await after(() => store.keepName(adaId.value.substring(2), 'Ada', clock.at)), 1);
      expect(await after(() => store.keptNames()), 0);
      expect(await after(() => store.setMuted(adaId, muted: true)), 1);
      expect(await after(() => store.setMuted(adaId, muted: true)), 0);
      expect(await after(() => store.setMuted(pratId, muted: true)), 0, reason: 'no such conversation');
      expect(await after(() => store.deleteConversation(boId)), 1);
      expect(await after(() => store.deleteConversation(boId)), 0);
      expect(await after(() => store.conversations()), 0);
      expect(await after(() => store.messages(adaId)), 0);
      await listening.cancel();
    });
  });
}
