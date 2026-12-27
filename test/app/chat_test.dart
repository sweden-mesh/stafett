import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/chat.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/store/chat_store.dart';

import '../radio/support.dart';
import 'app_state_test.dart';

/// [bytes] bytes of text.
String long(int bytes) => 'a' * bytes;

void main() {
  group('the length of a message', () {
    test('is counted in bytes of UTF-8, not in letters', () {
      expect(Chat.bytesOf('hej'), 3);
      expect(Chat.bytesOf('åäö'), 6);
      expect(Chat.bytesOf('€'), 3);
      expect(Chat.bytesOf('🙂'), 4);
      expect(Chat.bytesOf(''), 0);
    });

    test('a direct message may be 156 bytes: the outbox takes that many and not one more', () async {
      final b = await bench();
      final chat = Chat(b.app, adaId);
      expect(chat.limit, 156);
      expect(chat.limit, Outbox.mostDirectBytes);
      expect(chat.send(long(156)), isNull);
      expect(() => b.app.outbox.sendDirect(ada, long(157)), throwsArgumentError);
    });

    test('a channel message has what the radio\'s name leaves: 160, less the name, less 2', () async {
      final b = await bench();
      final chat = Chat(b.app, pratId);
      final most = 160 - utf8.encode('Räven').length - 2;
      expect(chat.limit, most);
      expect(chat.limit, b.app.outbox.mostChannelBytes);
      expect(chat.send(long(most)), isNull);
      expect(() => b.app.outbox.sendChannel(prat, long(most + 1)), throwsArgumentError);
    });

    test('what is left is the limit less the bytes, below zero when too long', () async {
      final b = await bench();
      final chat = Chat(b.app, adaId);
      expect(chat.remaining(''), 156);
      expect(chat.remaining('åäö'), 150);
      expect(chat.remaining(long(156)), 0);
      expect(chat.remaining(long(159)), -3);
    });

    test('what is left shows from 20 bytes down, and not before', () async {
      final b = await bench();
      final chat = Chat(b.app, adaId);
      expect(chat.remainingNearLimit(long(135)), isNull);
      expect(chat.remainingNearLimit(long(136)), 20);
      expect(chat.remainingNearLimit(long(156)), 0);
      expect(chat.remainingNearLimit(long(160)), -4);
      expect(chat.remainingNearLimit('${long(134)}å'), 20, reason: 'å is two');
    });
  });

  group('sending', () {
    test('a direct message goes to the conversation\'s contact and is stored there', () async {
      final b = await bench();
      expect(Chat(b.app, adaId).send('hej Ada'), isNull);
      await b.settle();
      expect(b.count(cmdSendDirect), 1);
      expect(await b.texts(adaId), ['hej Ada']);
    });

    test('a channel message goes out in the slot the radio has the channel in', () async {
      final b = await bench();
      expect(Chat(b.app, pratId).send('hej alla'), isNull);
      await b.settle();
      final sent = b.link.sent.where((f) => f[0] == cmdSendChannel).single;
      expect(sent[2], prat.index);
      expect(await b.texts(pratId), ['hej alla']);
    });

    test('the text goes out as it was written', () async {
      final b = await bench();
      Chat(b.app, adaId).send(' hej  då ');
      await b.settle();
      expect(await b.texts(adaId), [' hej  då ']);
    });

    test('nothing but spaces is not a message', () async {
      final b = await bench();
      final chat = Chat(b.app, adaId);
      expect(chat.send(''), SendRefusal.empty);
      expect(chat.send('  \n '), SendRefusal.empty);
      await b.settle();
      expect(b.count(cmdSendDirect), 0);
      expect(await b.texts(adaId), isEmpty);
    });

    test('too long is refused, and nothing goes out', () async {
      final b = await bench();
      expect(Chat(b.app, adaId).send(long(157)), SendRefusal.tooLong);
      expect(Chat(b.app, adaId).send('${long(155)}å'), SendRefusal.tooLong);
      await b.settle();
      expect(b.count(cmdSendDirect), 0);
      expect(await b.texts(adaId), isEmpty);
    });

    test('with no radio connected the message is refused, and it is not kept for later', () async {
      final b = await bench(connect: false);
      final chat = Chat(b.app, adaId);
      expect(chat.send('hej'), SendRefusal.noRadio);
      await b.settle();
      expect(await b.texts(adaId), isEmpty);
      expect(await b.app.connect(), isTrue);
      await b.settle();
      expect(b.count(cmdSendDirect), 0, reason: 'nothing was queued');
      expect(await b.texts(adaId), isEmpty);
      expect(chat.send('hej'), isNull);
    });

    test('a radio that went away refuses too', () async {
      final b = await bench();
      b.link.drop();
      await b.settle();
      expect(Chat(b.app, adaId).send('hej'), SendRefusal.noRadio);
      expect(Chat(b.app, pratId).send('hej'), SendRefusal.noRadio);
      await b.settle();
      expect(await b.texts(adaId), isEmpty);
    });

    test('a person the radio does not hold cannot be written to', () async {
      final b = await bench();
      expect(Chat(b.app, boId).send('hej Bo'), SendRefusal.personGone);
      expect(Chat(b.app, boUnknown).send('hej Bo'), SendRefusal.personGone);
      await b.settle();
      expect(b.count(cmdSendDirect), 0);
    });

    test('a channel the radio has in no slot cannot be written on', () async {
      final b = await bench(radio: Radio()..slots.remove(2));
      expect(Chat(b.app, pratId).send('hej'), SendRefusal.channelGone);
      await b.settle();
      expect(b.count(cmdSendChannel), 0);
    });

    test('while the radio\'s groups could not be read, the chat waits for them: they are read again by themselves', () async {
      final b = await bench(radio: Radio()..before = (f) => f[0] == cmdGetChannel ? [[1, 4]] : null);
      expect((b.app.session.isStarted, b.app.channels.isCurrent), (true, false));
      expect(Chat(b.app, pratId).send('hej'), SendRefusal.channelsUnread);
      expect(b.count(cmdSendChannel), 0);
      b.radio.before = null;
      await b.pass(ChannelList.readAgainAfter);
      expect(Chat(b.app, pratId).send('hej'), isNull);
      await b.settle();
      expect(b.count(cmdSendChannel), 1);
    });

    test('the reason given for a text is the one send gives', () async {
      final b = await bench();
      final chat = Chat(b.app, adaId);
      expect(chat.refusal('hej'), isNull);
      expect(chat.refusal(' '), SendRefusal.empty);
      expect(chat.refusal(long(157)), SendRefusal.tooLong);
      await b.settle();
      expect(b.count(cmdSendDirect), 0, reason: 'asking sends nothing');
    });
  });

  group('send again', () {
    test('sends a new message with the same text, and the old one stays as it is', () async {
      final b = await bench();
      final answer = b.link.onSend!;
      b.link.onSend = (f) => f[0] == cmdSendDirect ? [[1, 2]] : answer(f);
      final chat = Chat(b.app, adaId);
      chat.send('kommer du?');
      await b.settle();
      var kept = await b.store.messages(adaId);
      expect(kept.single.state, DeliveryState.failed);

      b.link.onSend = answer;
      expect(chat.sendAgain(kept.single), isNull);
      await b.settle();
      kept = await b.store.messages(adaId);
      expect([for (final m in kept) m.text], ['kommer du?', 'kommer du?']);
      expect(kept.first.state, DeliveryState.failed, reason: 'the old one is not touched');
      expect(kept.first.id, isNot(kept.last.id));
      expect(kept.last.state, DeliveryState.sent);
      expect(b.count(cmdSendDirect), 2, reason: 'the one the radio refused, and the new one');
    });

    test('is refused like any other message when the radio is away', () async {
      final b = await bench();
      Chat(b.app, pratId).send('hej');
      await b.settle();
      final old = (await b.store.messages(pratId)).single;
      b.link.drop();
      await b.settle();
      expect(Chat(b.app, pratId).sendAgain(old), SendRefusal.noRadio);
      await b.settle();
      expect(await b.texts(pratId), ['hej']);
    });
  });

  group('who a name in a channel is', () {
    test('the one person the radio knows by exactly that name', () async {
      final b = await bench(
        radio: Radio()..contacts = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 9, name: 'Bo')],
      );
      final found = Chat(b.app, pratId).peopleNamed('Bo');
      expect(found, hasLength(1));
      expect(ConversationId.contact(found.single), boId);
    });

    test('nobody, when no person has the name', () async {
      final b = await bench();
      final chat = Chat(b.app, pratId);
      expect(chat.peopleNamed('Bo'), isEmpty);
      expect(chat.peopleNamed('ada'), isEmpty, reason: 'another spelling is another name');
      expect(chat.peopleNamed('Ad'), isEmpty);
      expect(chat.peopleNamed(''), isEmpty);
    });

    test('every one of them, when several people share the name', () async {
      final b = await bench(
        radio: Radio()..contacts = [
          contactFrame(seed: 1, name: 'Ada'),
          contactFrame(seed: 9, name: 'Bo'),
          contactFrame(seed: 50, name: 'Ada'),
        ],
      );
      final found = Chat(b.app, pratId).peopleNamed('Ada');
      expect([for (final c in found) c.publicKey[0]], [1, 50]);
    });

    test('a repeater or a room with the name is not a person', () async {
      final b = await bench(
        radio: Radio()..contacts = [
          contactFrame(seed: 1, name: 'Ada', type: 2),
          contactFrame(seed: 9, name: 'Ada', type: 3),
          contactFrame(seed: 50, name: 'Ada'),
        ],
      );
      expect([for (final c in Chat(b.app, pratId).peopleNamed('Ada')) c.publicKey[0]], [50]);
    });
  });

  group('a name that differs slightly (NEWCOMER-APP-20)', () {
    // LouHome in the field, 2026-12-19: renamed from SE-JKG- to SE-JKP-, and a joiner after the picture.
    const louHome = 'SE-JKP-LouHome-AA04 \u{1F9D9}\u200D';

    test('the same name written with an invisible character, or a letter and its mark apart, is the name', () async {
      final b = await bench(
        radio: Radio()..contacts = [contactFrame(seed: 1, name: louHome), contactFrame(seed: 9, name: 'Gåsen')],
      );
      final chat = Chat(b.app, pratId);
      expect([for (final c in chat.peopleNamed('SE-JKP-LouHome-AA04 \u{1F9D9}')) c.publicKey[0]], [1]);
      expect([for (final c in chat.peopleNamed('Ga\u030Asen ')) c.publicKey[0]], [9]);
      expect(chat.personCloseTo('SE-JKP-LouHome-AA04 \u{1F9D9}'), isNull, reason: 'it is the name, not a close one');
    });

    test('an old name from before a rename suggests the person, and does not count as the name', () async {
      final b = await bench(radio: Radio()..contacts = [contactFrame(seed: 1, name: louHome), contactFrame(seed: 9, name: 'Bo')]);
      final chat = Chat(b.app, pratId);
      expect(chat.peopleNamed('SE-JKG-LouHome-AA04 \u{1F9D9}'), isEmpty);
      expect(chat.personCloseTo('SE-JKG-LouHome-AA04 \u{1F9D9}')!.publicKey[0], 1);
    });

    test('two people close to the name: no suggestion; a repeater close to it: none either', () async {
      final b = await bench(
        radio: Radio()..contacts = [
          contactFrame(seed: 1, name: 'SE-JKP-Bo-1A2B'),
          contactFrame(seed: 9, name: 'SE-SKA-Bo-1A2B'),
          contactFrame(seed: 50, name: 'SE-JKP-Mast-77AF', type: 2),
        ],
      );
      final chat = Chat(b.app, pratId);
      expect(chat.personCloseTo('SE-JKG-Bo-1A2B'), isNull);
      expect(chat.personCloseTo('SE-JKG-Mast-77AF'), isNull, reason: 'a repeater is not a person');
    });

    test('somebody with the very name: no other is suggested beside them', () async {
      final b = await bench(radio: Radio()..contacts = [contactFrame(seed: 1, name: 'Karin Lund'), contactFrame(seed: 9, name: 'Karin Lind')]);
      expect(Chat(b.app, pratId).personCloseTo('Karin Lund'), isNull);
    });
  });

  group('mute and delete', () {
    test('muting is kept in the store for this conversation, and sends nothing to the radio', () async {
      final b = await bench();
      await b.app.store.keepConversation(adaId, title: 'Ada');
      final chat = Chat(b.app, adaId);
      final sent = b.link.sent.length;
      await chat.setMuted(true);
      expect((await b.app.store.conversation(adaId))!.muted, isTrue);
      await chat.setMuted(false);
      expect((await b.app.store.conversation(adaId))!.muted, isFalse);
      expect(b.link.sent, hasLength(sent));
    });

    test('deleting takes the chat and its messages off the phone, and a group off the radio (NEWCOMER-APP-55)', () async {
      final b = await bench();
      final chat = Chat(b.app, pratId);
      await chat.open();
      expect(chat.send('hej alla'), isNull);
      await b.settle();
      expect(await b.texts(pratId), ['hej alla']);
      final sent = b.link.sent.length;
      expect(await chat.delete(), isTrue);
      await b.settle();
      expect(await b.app.store.conversation(pratId), isNull);
      expect(await b.texts(pratId), isEmpty);
      expect(b.link.sent.skip(sent).where((f) => f[0] == cmdSetChannel), hasLength(1), reason: 'its place on the radio is emptied');
      expect(b.app.channels.inUse.map((slot) => slot.name), isNot(contains('#prat')));
      expect(b.app.attention.onScreen, isNull, reason: 'it is no longer the chat on the screen');
      expect(await chat.delete(), isFalse, reason: 'gone already');
    });

    test('what the outbox says later about a deleted message brings nothing back', () async {
      final b = await bench(autoGroups: false);
      final chat = Chat(b.app, pratId);
      expect(chat.send('hej alla'), isNull);
      await b.settle();
      await chat.delete();
      await b.pass(const Duration(minutes: 1));
      await b.settle();
      expect(await b.app.store.conversations(), isEmpty);
      expect(b.errors, isEmpty);
    });
  });

  group('unread', () {
    Future<int> unread(Bench b, ConversationId id) async => (await b.store.conversation(id))!.unread;

    test('opening the conversation clears its count, and no other', () async {
      final b = await bench();
      await b.receive(directFrame(seed: 1, text: 'ett', time: 1));
      await b.receive(directFrame(seed: 1, text: 'två', time: 2));
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: hej', time: 3));
      expect(await unread(b, adaId), 2);
      await Chat(b.app, adaId).open();
      expect(await unread(b, adaId), 0);
      expect(await unread(b, pratId), 1);
    });

    test('what comes in while it is open does not count', () async {
      final b = await bench();
      final chat = Chat(b.app, adaId);
      await chat.open();
      await b.receive(directFrame(seed: 1, text: 'ett', time: 1));
      await b.receive(directFrame(seed: 1, text: 'två', time: 2));
      await b.settle();
      expect(await b.texts(adaId), ['ett', 'två']);
      expect(await unread(b, adaId), 0);
    });

    test('what comes in after it was closed counts again', () async {
      final b = await bench();
      final chat = Chat(b.app, adaId);
      await chat.open();
      await chat.close();
      await b.receive(directFrame(seed: 1, text: 'ett', time: 1));
      await b.settle();
      expect(await unread(b, adaId), 1);
    });

    test('opening twice listens once, and closing twice is no fault', () async {
      final b = await bench();
      final chat = Chat(b.app, adaId);
      await chat.open();
      await chat.open();
      await chat.close();
      await chat.close();
      await b.receive(directFrame(seed: 1, text: 'ett', time: 1));
      await b.settle();
      expect(await unread(b, adaId), 1);
    });
  });
}
