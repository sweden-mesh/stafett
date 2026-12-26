import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/chat.dart';
import 'package:stafett/src/background/app_lifecycle.dart';
import 'package:stafett/src/background/link_service.dart';
import 'package:stafett/src/background/message_notices.dart';
import 'package:stafett/src/background/notifier.dart';
import 'package:stafett/src/background/radio_gone.dart';
import 'package:stafett/src/link/ble_link.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/status_line.dart';

import 'package:stafett/src/app/alarm.dart';
import '../app/app_state_test.dart' show Radio, ada, adaId, bo, boId, pratId;
import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show announcement;
import 'support.dart';

AppStatus status(LinkState link, {LinkFault? fault, String? name, int repeaters = 0, int radios = 1}) => AppStatus(
  radiosHere: radios,
  link: link,
  fault: fault,
  radioName: name,
  scope: const ScopeChoice(null, ScopeSource.none),
  repeatersHeard: repeaters,
);

List<int> onPrat(String text, {int time = 1700000300}) => channelMessageFrame(channel: 2, text: text, time: time);
List<int> fromAda(String text, {int time = 1700000200}) => directFrame(seed: 1, text: text, time: time);

Future<int> unread(Back back, ConversationId id) async => (await back.app.store.conversation(id))?.unread ?? 0;

/// A store that no longer has the conversation when it is asked for it.
class GoneStore extends MemoryChatStore {
  GoneStore({super.now});

  @override
  Future<Conversation?> conversation(ConversationId id) async => null;
}

void main() {
  group('which conversation is on the screen', () {
    test('the top chat while the app is in front, none behind another app', () {
      expect(conversationOnScreen(topChat: adaId, appInFront: true), adaId);
      expect(conversationOnScreen(topChat: adaId, appInFront: false), isNull);
      expect(conversationOnScreen(topChat: null, appInFront: true), isNull);
      expect(conversationOnScreen(topChat: null, appInFront: false), isNull);
    });

    test('follows the chats shown and left, and the app going back and front, said once per change', () {
      final lifecycle = FakeLifecycle();
      final attention = Attention(lifecycle);
      final seen = <ConversationId?>[];
      attention.changes.listen(seen.add);
      expect(attention.onScreen, isNull);
      attention.show(adaId);
      attention.show(adaId);
      expect(attention.onScreen, adaId);
      lifecycle.toBack();
      expect(attention.onScreen, isNull);
      lifecycle.toFront();
      attention.leave(adaId);
      attention.leave(adaId);
      expect(seen, [adaId, null, adaId, null]);
    });

    test('a chat that leaves after another became the top one does not take that one away', () {
      final attention = Attention(const AlwaysInFront());
      attention.show(adaId);
      attention.show(pratId);
      attention.leave(adaId);
      expect(attention.onScreen, pratId);
      attention.leave(pratId);
      expect(attention.onScreen, isNull);
    });

    test('an app with nobody to ask is always in front', () async {
      expect(const AlwaysInFront().inFront, isTrue);
      expect(await const AlwaysInFront().changes.isEmpty, isTrue);
    });
  });

  group('unread and the screen', () {
    test('a chat on the screen stays read while messages come', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await chat.open();
      await back.receive(fromAda('one'));
      expect(await unread(back, adaId), 0);
      expect(back.app.attention.onScreen, adaId);
    });

    test('a chat does not count as open while the app is in the background, and is read when it is back', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await chat.open();
      back.lifecycle.toBack();
      await back.receive(fromAda('one'));
      await back.receive(fromAda('two', time: 1700000201));
      expect(await unread(back, adaId), 2);
      back.lifecycle.toFront();
      await back.settle();
      expect(await unread(back, adaId), 0);
      await back.receive(fromAda('three', time: 1700000202));
      expect(await unread(back, adaId), 0);
    });

    test('a chat covered by another screen does not count as open, and is read when it is uncovered', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await chat.open();
      await chat.cover(true);
      expect(back.app.attention.onScreen, isNull);
      await back.receive(fromAda('one'));
      expect(await unread(back, adaId), 1);
      await chat.cover(false);
      expect(await unread(back, adaId), 0);
      expect(back.app.attention.onScreen, adaId);
    });

    test('a chat that was covered before it was opened, or is closed, is not on the screen', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await chat.cover(false);
      expect(back.app.attention.onScreen, isNull, reason: 'not opened yet');
      await chat.open();
      await chat.close();
      expect(back.app.attention.onScreen, isNull);
      back.lifecycle.toBack();
      back.lifecycle.toFront();
      await back.receive(fromAda('one'));
      expect(await unread(back, adaId), 1, reason: 'a closed chat no longer follows the app');
    });

    test('a chat is marked as opened the first time it is on the screen, not before', () async {
      final back = await Back.open();
      back.lifecycle.toBack();
      final chat = Chat(back.app, pratId);
      await chat.open();
      expect(await back.app.store.chatOpened(pratId), isFalse);
      back.lifecycle.toFront();
      await back.settle();
      expect(await back.app.store.chatOpened(pratId), isTrue);
      expect(await back.app.store.chatOpened(adaId), isFalse);
    });
  });

  group('whether a message notifies', () {
    test('the rule: never on the screen, a direct message always, a channel once it was opened', () {
      expect(notifiesFor(channel: false, opened: false, onScreen: false, muted: false), isTrue);
      expect(notifiesFor(channel: false, opened: false, onScreen: true, muted: false), isFalse);
      expect(notifiesFor(channel: true, opened: false, onScreen: false, muted: false), isFalse);
      expect(notifiesFor(channel: true, opened: true, onScreen: false, muted: false), isTrue);
      expect(notifiesFor(channel: true, opened: true, onScreen: true, muted: false), isFalse);
    });

    test('the rule: a muted conversation never notifies, whatever else is true', () {
      for (final channel in [false, true]) {
        for (final opened in [false, true]) {
          for (final onScreen in [false, true]) {
            expect(notifiesFor(channel: channel, opened: opened, onScreen: onScreen, muted: true), isFalse);
          }
        }
      }
    });

    test('the sound: for the first message, and again from 10 seconds after the last sound', () {
      final at = DateTime(2026, 12, 3, 12);
      expect(staysQuiet(lastSound: null, now: at), isFalse);
      expect(staysQuiet(lastSound: at, now: at), isTrue);
      expect(staysQuiet(lastSound: at, now: at.add(const Duration(milliseconds: 9999))), isTrue);
      expect(staysQuiet(lastSound: at, now: at.add(const Duration(seconds: 10))), isFalse);
    });
  });

  group('message notifications', () {
    test('a direct message with no chat open: the person as title, the message as text, no count', () async {
      final back = await Back.open();
      await back.receive(fromAda('Kettle is on'));
      final notice = back.notifier.messages[adaId]!;
      expect(notice.title, 'Ada');
      expect(notice.text, 'Kettle is on');
      expect(notice.count, 1);
      expect(notice.countWords, isNull);
      expect(notice.quiet, isFalse);
      expect(back.notifier.messages, hasLength(1));
    });

    test('more messages in one conversation: still one notification, the newest text, and how many', () async {
      final back = await Back.open();
      await back.receive(fromAda('one'));
      await back.receive(fromAda('two', time: 1700000201));
      expect(back.notifier.messages[adaId]!.countWords, '2 new messages');
      await back.receive(fromAda('three', time: 1700000202));
      expect(back.notifier.messages, hasLength(1));
      final notice = back.notifier.messages[adaId]!;
      expect(notice.text, 'three');
      expect(notice.count, 3);
      expect(notice.countWords, '3 new messages');
      expect(back.notifier.said('message:'), hasLength(3));
    });

    test('a message the radio hands over twice is notified once', () async {
      final back = await Back.open();
      await back.receive(fromAda('one'));
      await back.receive(fromAda('one'));
      expect(back.notifier.messages[adaId]!.count, 1);
      expect(back.notifier.said('message:'), hasLength(1));
    });

    test('a channel nobody opened stays silent, and its messages count as unread', () async {
      final back = await Back.open();
      await back.receive(onPrat('Bo: anyone there'));
      expect(back.notifier.messages, isEmpty);
      expect(await unread(back, pratId), 1);
    });

    test('a channel that was opened once notifies, as "Name in Group" with the message as its text', () async {
      final back = await Back.open();
      final chat = Chat(back.app, pratId);
      await chat.open();
      await chat.close();
      await back.receive(onPrat('Bo: anyone there'));
      final notice = back.notifier.messages[pratId]!;
      expect(notice.title, 'Bo in #prat');
      expect(notice.text, 'anyone there');
      // A text that carried no name: the group alone is the title.
      await back.receive(onPrat('no name here', time: 1700000301));
      expect(back.notifier.messages[pratId]!.title, '#prat');
      expect(back.notifier.messages[pratId]!.text, 'no name here');
      expect(back.notifier.messages[pratId]!.countWords, '2 new messages');
    });

    group('an alarm', () {
      final sosSecret = sha256.convert(utf8.encode('#sos')).bytes.sublist(0, 16);
      List<int> onSos(String text, {int time = 1700000400}) => channelMessageFrame(channel: 1, text: text, time: time);

      Future<Back> withSos() => Back.open(answers: Radio()..slots[1] = channelFrame(1, '#sos', secret: sosSecret));
      ConversationId sosId(Back back) => ConversationId.channel(back.app.channels.inUse.firstWhere((c) => c.name == '#sos'));

      test('the rule: always, muted or never opened, except in the chat on the screen', () {
        for (final muted in [false, true]) {
          for (final opened in [false, true]) {
            expect(notifiesFor(channel: true, opened: opened, onScreen: false, muted: muted, alarm: true), isTrue);
            expect(notifiesFor(channel: true, opened: opened, onScreen: true, muted: muted, alarm: true), isFalse);
          }
        }
      });

      test('is "!SOS" in the group #sos, and only there', () {
        expect(isAlarm(group: '#sos', text: '!SOS 48.7758,9.1829 bat78%'), isTrue);
        expect(isAlarm(group: '#sos', text: 'help !SOS no GPS bat5%'), isTrue);
        expect(isAlarm(group: '#sos', text: 'testing sos'), isFalse);
        expect(isAlarm(group: '#sos', text: 'is SOS working'), isFalse, reason: 'the mark in front is part of it');
        expect(isAlarm(group: '#sos', text: '!ALLCLEAR bat78%'), isFalse);
        expect(isAlarm(group: '#prat', text: '!SOS no GPS bat78%'), isFalse);
        expect(isAlarm(group: '#sos-test', text: '!SOS no GPS bat78%'), isFalse);
      });

      test('in #sos notifies as "Alarm from Name" in plain words, though nobody ever opened that group', () async {
        final back = await withSos();
        await back.receive(onSos('Bo: !SOS 57.1235,14.6543 bat41%'));
        final notice = back.notifier.alarms[sosId(back)]!;
        expect(notice.title, 'Alarm from Bo');
        expect(notice.text, 'It says where they are. Tap, then choose Show on a map. Their radio has 41 % battery left.');
        expect(notice.quiet, isFalse);
        expect(notice.countWords, isNull);
        expect(back.notifier.messages, isEmpty, reason: 'it is an alarm\'s notification, not a message\'s');
      });

      test('says when it has no place, and keeps every word its writer added', () async {
        final back = await withSos();
        await back.receive(onSos('Bo: !SOS no GPS bat5%'));
        expect(back.notifier.alarms[sosId(back)]!.text, 'It does not say where they are, so ask them. Their radio has 5 % battery left.');
        await back.receive(onSos('Bo: !SOS no GPS at the old mill', time: 1700000401));
        expect(back.notifier.alarms[sosId(back)]!.text, '!SOS no GPS at the old mill\nIt does not say where they are, so ask them.');
      });

      test('notifies in a muted #sos too, sounds each time, and is counted', () async {
        final back = await withSos();
        await back.receive(onSos('Bo: hello'));
        await back.app.store.setMuted(sosId(back), muted: true);
        await back.receive(onSos('Bo: !SOS no GPS bat41%', time: 1700000401));
        expect(back.notifier.alarms[sosId(back)]!.title, 'Alarm from Bo');
        await back.receive(onSos('Ada: !SOS no GPS bat80%', time: 1700000402));
        final second = back.notifier.alarms[sosId(back)]!;
        expect(second.title, 'Alarm from Ada');
        expect(second.countWords, '2 alarms');
        expect(second.quiet, isFalse, reason: 'two alarms within ten seconds are two alarms');
      });

      test('with no name in front is an "Alarm"', () async {
        final back = await withSos();
        await back.receive(onSos('!SOS no GPS bat41%'));
        expect(back.notifier.alarms[sosId(back)]!.title, 'Alarm');
      });

      test('keeps its notification when other messages come, until the chat is opened', () async {
        final back = await withSos();
        final chat = Chat(back.app, sosId(back));
        await chat.open();
        await chat.close();
        await back.receive(onSos('Bo: !SOS no GPS bat41%'));
        await back.receive(onSos('Ada: what was that', time: 1700000401));
        expect(back.notifier.messages[sosId(back)]!.countWords, isNull, reason: 'an alarm is not counted among the messages');
        await back.receive(onSos('Ada: !ALLCLEAR bat80%', time: 1700000402));
        expect(back.notifier.alarms[sosId(back)]!.title, 'Alarm from Bo', reason: 'Ada\'s all-clear is not Bo\'s');
        expect(back.notifier.messages[sosId(back)]!.title, 'Ada: all is well again');
        expect(back.notifier.messages[sosId(back)]!.quiet, isTrue, reason: 'the ordinary rule for sounds');
        await chat.open();
        await back.settle();
        expect(back.notifier.alarms, isEmpty);
        expect(back.notifier.messages, isEmpty);
        await chat.close();
        await back.receive(onSos('Bo: !SOS no GPS bat40%', time: 1700000403));
        expect(back.notifier.alarms[sosId(back)]!.countWords, isNull, reason: 'the count began again');
      });

      test('that is over is told in plain words, also where nobody opened the group', () async {
        final back = await withSos();
        await back.receive(onSos('Bo: !ALLCLEAR bat41%'));
        final notice = back.notifier.messages[sosId(back)]!;
        expect([notice.title, notice.text, notice.alarm], ['Bo: all is well again', 'The alarm is over.', false]);
        await back.receive(onSos('!ALLCLEAR found the dog', time: 1700000401));
        expect(back.notifier.messages[sosId(back)]!.title, 'All is well again');
        expect(back.notifier.messages[sosId(back)]!.text, '!ALLCLEAR found the dog');
        await back.receive(onPrat('Bo: !ALLCLEAR bat41%'));
        expect(back.notifier.messages, hasLength(1), reason: 'in another group it is an ordinary message');
      });

      test('the same words in another group are an ordinary message: silent until that group was opened', () async {
        final back = await withSos();
        await back.receive(onPrat('Bo: !SOS no GPS bat41%'));
        expect(back.notifier.messages, isEmpty);
        expect(back.notifier.alarms, isEmpty);
      });

      test('other words in #sos follow the ordinary rule', () async {
        final back = await withSos();
        await back.receive(onSos('Bo: is this thing on'));
        expect(back.notifier.messages, isEmpty, reason: 'nobody opened the group');
      });
    });

    test('a muted chat is not notified, its messages come in and count all the same, and unmuted it notifies again', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await back.app.store.keepConversation(adaId, title: 'Ada');
      await chat.setMuted(true);
      await back.receive(fromAda('one'));
      expect(back.notifier.messages, isEmpty);
      expect(back.notifier.said('message:'), isEmpty);
      expect(await unread(back, adaId), 1);
      await chat.setMuted(false);
      await back.receive(fromAda('two', time: 1700000201));
      final notice = back.notifier.messages[adaId]!;
      expect(notice.text, 'two');
      expect(notice.count, 1, reason: 'the one that came while it was muted was never notified, and is not counted in');
    });

    test('a mute with an end is silent until the end, and notifies again by itself after it', () async {
      var at = phoneTime;
      final back = await Back.open(store: MemoryChatStore(now: () => at));
      await back.app.store.keepConversation(adaId, title: 'Ada');
      await back.app.store.setMuted(adaId, muted: true, until: phoneTime.add(const Duration(hours: 1)));
      await back.receive(fromAda('one'));
      expect(back.notifier.messages, isEmpty);
      at = phoneTime.add(const Duration(hours: 1));
      await back.receive(fromAda('two', time: 1700000201));
      expect(back.notifier.messages[adaId]!.text, 'two');
    });

    test('a message whose chat was deleted in the instant after it came is not notified: there is nothing to open', () async {
      final back = await Back.open(store: GoneStore(now: () => phoneTime));
      await back.receive(fromAda('one'));
      expect(back.notifier.messages, isEmpty);
      expect(back.notifier.said('message:'), isEmpty);
    });

    test('a muted group that was opened is silent too, and only that one', () async {
      final back = await Back.open();
      final store = back.app.store;
      await store.markChatOpened(pratId);
      await store.keepConversation(pratId, title: '#prat');
      await store.setMuted(pratId, muted: true);
      await back.receive(onPrat('Bo: anyone there'));
      await back.receive(fromAda('one'));
      expect(back.notifier.messages.keys, [adaId]);
    });

    test('a deleted group that a new message brings back is silent until its chat is opened again', () async {
      final back = await Back.open();
      final chat = Chat(back.app, pratId);
      await chat.open();
      await chat.close();
      await back.receive(onPrat('Bo: one'));
      expect(back.notifier.messages.keys, [pratId]);
      // Deleted on the phone while the radio could not be told: the group is still on it.
      await chat.close();
      expect(await back.app.store.deleteChat(pratId), isTrue);
      expect(await back.app.store.chatOpened(pratId), isFalse);
      back.notifier.messages.clear();
      await back.receive(onPrat('Bo: two', time: 1700000301));
      expect(back.notifier.messages, isEmpty);
      expect(await unread(back, pratId), 1, reason: 'the chat is back in the list');
      expect(await back.b.texts(pratId), ['two']);
    });

    test('a deleted chat with one person notifies again when they write', () async {
      final back = await Back.open();
      await back.receive(fromAda('one'));
      await Chat(back.app, adaId).delete();
      back.notifier.messages.clear();
      await back.receive(fromAda('two', time: 1700000201));
      expect(back.notifier.messages.keys, [adaId]);
      expect(await back.b.texts(adaId), ['two']);
    });

    test('the opened mark is kept in the store: a channel opened in an earlier run notifies', () async {
      final store = MemoryChatStore(now: () => phoneTime);
      await store.markChatOpened(pratId);
      final back = await Back.open(store: store);
      await back.receive(onPrat('Bo: anyone there'));
      expect(back.notifier.messages.keys, [pratId]);
    });

    test('the conversation on the screen is not notified; one behind it is', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await chat.open();
      await back.receive(fromAda('one'));
      expect(back.notifier.messages, isEmpty);
      back.b.radio.contacts.add(contactFrame(seed: 9, name: 'Bo'));
      await back.receive(directFrame(seed: 9, text: 'from Bo', time: 1700000400));
      expect(back.notifier.messages.keys, [boId]);
      expect(back.notifier.messages[boId]!.title, bo.name);
    });

    test('with the app in the background the open chat is notified too', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await chat.open();
      back.lifecycle.toBack();
      await back.receive(fromAda('one'));
      expect(back.notifier.messages.keys, [adaId]);
      expect(back.notifier.messages[adaId]!.title, ada.name);
    });

    test('opening the conversation clears its notification and starts the count over', () async {
      final back = await Back.open();
      await back.receive(fromAda('one'));
      await back.receive(fromAda('two', time: 1700000201));
      final chat = Chat(back.app, adaId);
      await chat.open();
      await back.settle();
      expect(back.notifier.messages, isEmpty);
      await chat.close();
      await back.receive(fromAda('three', time: 1700000202));
      expect(back.notifier.messages[adaId]!.count, 1);
      expect(back.notifier.messages[adaId]!.quiet, isFalse);
    });

    test('coming back to the app with the chat open clears its notification', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await chat.open();
      back.lifecycle.toBack();
      await back.receive(fromAda('one'));
      expect(back.notifier.messages, hasLength(1));
      back.lifecycle.toFront();
      await back.settle();
      expect(back.notifier.messages, isEmpty);
    });

    test('a conversation that comes on the screen clears a notification left by an earlier run', () async {
      final back = await Back.open();
      final chat = Chat(back.app, adaId);
      await chat.open();
      await back.settle();
      expect(back.notifier.calls, contains('message cleared: $adaId'));
    });

    test('a queue of messages sounds once; one that comes 10 seconds later sounds again', () async {
      final back = await Back.open();
      await back.receive(fromAda('one'));
      await back.receive(fromAda('two', time: 1700000201));
      expect(back.notifier.messages[adaId]!.quiet, isTrue);
      await back.pass(const Duration(seconds: 9));
      await back.receive(fromAda('three', time: 1700000202));
      expect(back.notifier.messages[adaId]!.quiet, isTrue, reason: '9 s after the sound');
      await back.pass(const Duration(seconds: 1));
      await back.receive(fromAda('four', time: 1700000203));
      expect(back.notifier.messages[adaId]!.quiet, isFalse, reason: '10 s after the sound');
      await back.receive(fromAda('five', time: 1700000204));
      expect(back.notifier.messages[adaId]!.quiet, isTrue, reason: 'the gap counts from the last sound');
    });

    test('nothing is notified after the notices are put away', () async {
      final back = await Back.open();
      await back.background.dispose();
      await back.receive(fromAda('one'));
      expect(back.notifier.messages, isEmpty);
    });
  });

  group('how the link is, for "radio disconnected"', () {
    test('working only when connected and started; closed when off with no fault; down otherwise', () {
      expect(linkHealth(status(LinkState.connected, name: 'Räven')), LinkHealth.working);
      expect(linkHealth(status(LinkState.connected)), LinkHealth.down);
      expect(linkHealth(status(LinkState.connecting, name: 'Räven')), LinkHealth.down);
      expect(linkHealth(status(LinkState.off, fault: LinkFault.radioGone)), LinkHealth.down);
      expect(linkHealth(status(LinkState.off)), LinkHealth.closed);
    });

    test('the words: what happened, then what to do, for each fault', () {
      expect(
        radioGoneWords(LinkFault.outOfRange),
        const NoticeWords('Your radio is out of reach', 'Switch it on and hold it near your phone. Stafett then connects by itself.'),
      );
      expect(radioGoneWords(LinkFault.radioGone), radioGoneWords(LinkFault.outOfRange));
      expect(radioGoneWords(LinkFault.other), radioGoneWords(LinkFault.outOfRange));
      expect(radioGoneWords(null), radioGoneWords(LinkFault.outOfRange));
      expect(
        radioGoneWords(LinkFault.bluetoothOff),
        const NoticeWords('Bluetooth is off', 'Stafett cannot reach your radio. Switch Bluetooth on.'),
      );
      expect(
        radioGoneWords(LinkFault.staleBond),
        const NoticeWords('Your radio must be connected again', 'Open Stafett to fix it.'),
      );
      expect(radioGoneWords(LinkFault.pairingRefused), radioGoneWords(LinkFault.staleBond));
      expect(
        radioGoneWords(LinkFault.permissionMissing),
        const NoticeWords('Stafett cannot use Bluetooth', 'Open Stafett and allow it when the phone asks.'),
      );
    });

    test('no word of them is a radio person\'s, shouts, or names the radio by the name others call the person', () {
      for (final fault in [...LinkFault.values, null]) {
        final words = radioGoneWords(fault);
        final all = '${words.title} ${words.text}'.toLowerCase();
        for (final never in ['pair', 'android', 'repeater', 'node', 'device', '!', 'error', 'warning', 'lost']) {
          expect(all.contains(never), isFalse, reason: '$never in "$all"');
        }
        expect(words.title.endsWith('.'), isFalse, reason: 'a title, not a sentence');
        expect(words.text!.endsWith('.'), isTrue);
      }
    });

    test('the grace time is 2 minutes: longer than the quick tries of the reconnect schedule take', () {
      final quick = BleLink.reconnectDelays.take(4).fold(Duration.zero, (sum, wait) => sum + wait + BleLink.connectTimeout);
      expect(quick, const Duration(seconds: 78));
      expect(RadioGone.grace, const Duration(minutes: 2));
      expect(RadioGone.grace, greaterThan(quick + BleLink.reconnectDelays[4]));
    });
  });

  group('"radio disconnected"', () {
    test('a working link that drops: nothing for 2 minutes, then one notification', () async {
      final back = await Back.open();
      await back.drop();
      await back.pass(RadioGone.grace - const Duration(milliseconds: 1));
      expect(back.notifier.radioGone, isNull);
      expect(back.background.radioGone.said, isFalse);
      await back.pass(const Duration(milliseconds: 1));
      expect(back.notifier.radioGone, radioGoneWords(LinkFault.radioGone));
      expect(back.background.radioGone.said, isTrue);
    });

    /// A second radio, connected and started.
    Future<ScriptedLink> another(Back back) async {
      final link = ScriptedLink(), radio = Radio();
      final self = selfInfoFrame(name: 'Fickan');
      self[4] = 0xB0;
      link.onSend = (f) => f[0] == cmdAppStart ? [self] : radio.answer(f);
      await back.app.addRadio(link);
      await link.open();
      await back.settle();
      return link;
    }

    test('nothing while another radio is there; from when the last one goes, 2 minutes and once', () async {
      final back = await Back.open();
      final link = await another(back);
      await back.drop();
      await back.pass(const Duration(minutes: 10));
      expect(back.notifier.radioGone, isNull);
      link.drop(LinkFault.bluetoothOff);
      await back.settle();
      await back.pass(RadioGone.grace - const Duration(milliseconds: 1));
      expect(back.notifier.radioGone, isNull);
      await back.pass(const Duration(milliseconds: 1));
      expect(back.notifier.radioGone, radioGoneWords(LinkFault.bluetoothOff));
      await link.open();
      await back.settle();
      expect(back.notifier.radioGone, isNull, reason: 'any of them ends it');
      expect(back.notifier.said('radio gone:'), hasLength(1));
    });

    test('is said when the one in use was closed on purpose and the other is out of reach', () async {
      final back = await Back.open();
      final link = await another(back);
      await back.drop();
      await link.close();
      await back.settle();
      expect(back.app.status.fault, LinkFault.radioGone);
      await back.pass(RadioGone.grace);
      expect(back.notifier.radioGone, radioGoneWords(LinkFault.radioGone));
    });

    test('the service line counts the radios as they come and go', () async {
      final back = await Back.open();
      expect(back.app.status.radiosHere, 1);
      final link = await another(back);
      final both = back.app.status;
      expect(both.radiosHere, 2);
      expect(back.b.statuses.last, both, reason: 'and it is told');
      link.drop();
      await back.settle();
      expect(back.b.statuses.last.radiosHere, 1);
    });

    test('"Disconnect" lets go of all with no change of radio on the way, and "Connect" takes all back', () async {
      final back = await Back.open();
      final link = await another(back);
      final first = back.app.session;
      final asked = link.sent.length;
      await back.app.disconnect();
      await back.settle();
      expect((back.b.link.state, link.state), (LinkState.off, LinkState.off));
      expect(back.app.session, first);
      expect(link.sent, hasLength(asked));
      expect(back.notifier.radioGone, isNull);
      await back.app.connect();
      await back.settle();
      expect((back.b.link.state, link.state), (LinkState.connected, LinkState.connected));
      expect(back.app.status.radiosHere, 2);
    });

    test('"Connect" does not fail for another radio that is not there, and leaves a radio nobody let go of alone', () async {
      final back = await Back.open();
      final link = await another(back);
      await back.app.disconnect();
      link.refuseOpen = LinkFault.outOfRange;
      expect(await back.app.connect(), isTrue);
      await back.settle();
      link.refuseOpen = null;
      await link.close();
      await back.app.connect();
      await back.settle();
      expect(link.state, LinkState.off);
    });

    test('it is said once, however long the link stays down and whatever it tries', () async {
      final back = await Back.open();
      await back.drop();
      await back.pass(RadioGone.grace);
      back.b.link.refuseOpen = LinkFault.outOfRange;
      for (var i = 0; i < 3; i++) {
        await expectLater(back.app.connect(), throwsA(isA<LinkException>()));
        await back.pass(const Duration(minutes: 5));
      }
      expect(back.notifier.said('radio gone:'), hasLength(1));
    });

    test('tries to reconnect during the wait do not start it over', () async {
      final back = await Back.open();
      await back.drop();
      await back.pass(const Duration(seconds: 100));
      back.b.link.refuseOpen = LinkFault.bluetoothOff;
      await expectLater(back.app.connect(), throwsA(isA<LinkException>()));
      await back.settle();
      await back.pass(const Duration(seconds: 20));
      expect(back.notifier.radioGone, radioGoneWords(LinkFault.bluetoothOff), reason: 'the fault it has then');
      await back.pass(const Duration(minutes: 5));
      expect(back.notifier.said('radio gone:'), hasLength(1), reason: 'one wait, however many tries');
    });

    test('a link that is back within the wait: nothing is said, then or later', () async {
      final back = await Back.open();
      await back.drop();
      await back.pass(const Duration(seconds: 119));
      expect(await back.app.connect(), isTrue);
      await back.pass(const Duration(minutes: 10));
      expect(back.notifier.calls.where((c) => c.startsWith('radio gone')), isEmpty);
    });

    test('a link that was back and drops again waits its own 2 minutes, not what was left of the first', () async {
      final back = await Back.open();
      await back.drop();
      await back.pass(const Duration(seconds: 60));
      expect(await back.app.connect(), isTrue);
      await back.settle();
      await back.pass(const Duration(seconds: 40));
      await back.drop();
      await back.pass(const Duration(seconds: 119));
      expect(back.notifier.radioGone, isNull);
      await back.pass(const Duration(seconds: 1));
      expect(back.notifier.radioGone, isNotNull);
    });

    test('a link that is back after it was said: the notification is withdrawn, and a new drop is said again', () async {
      final back = await Back.open();
      await back.drop();
      await back.pass(RadioGone.grace);
      expect(await back.app.connect(), isTrue);
      await back.settle();
      expect(back.notifier.radioGone, isNull);
      expect(back.notifier.said('radio gone cleared'), hasLength(1));
      await back.drop();
      await back.pass(RadioGone.grace);
      expect(back.notifier.said('radio gone:'), hasLength(2));
    });

    test('a link closed on purpose says nothing, and withdraws what was said', () async {
      final back = await Back.open();
      await back.drop();
      await back.pass(RadioGone.grace);
      await back.chosen.choose(null);
      await back.settle();
      expect(back.notifier.radioGone, isNull);

      final other = await Back.open();
      await other.drop();
      await other.pass(const Duration(seconds: 30));
      await other.chosen.choose(null);
      await other.pass(const Duration(minutes: 10));
      expect(other.notifier.calls.where((c) => c.startsWith('radio gone')), isEmpty);
    });

    test('after a link was closed on purpose, one that never worked since says nothing', () async {
      final back = await Back.open();
      await back.chosen.close();
      await back.settle();
      back.b.link.refuseOpen = LinkFault.outOfRange;
      await expectLater(back.app.connect(), throwsA(isA<LinkException>()));
      await back.settle();
      await back.pass(const Duration(minutes: 10));
      expect(back.notifier.radioGone, isNull);
    });

    test('a radio that was never reached since the app started says nothing', () async {
      final back = await Back.open(connect: false);
      back.b.link.refuseOpen = LinkFault.outOfRange;
      await expectLater(back.app.connect(), throwsA(isA<LinkException>()));
      await back.settle();
      await back.pass(const Duration(minutes: 10));
      expect(back.notifier.radioGone, isNull);
    });

    test('put away during the wait: nothing is said', () async {
      final back = await Back.open();
      await back.drop();
      await back.background.dispose();
      await back.pass(RadioGone.grace);
      expect(back.notifier.radioGone, isNull);
    });
  });

  group('what the service\'s notification says', () {
    test('one short line when connected, without the radio\'s name, and how to hand the radio to another app; else the status line\'s words', () {
      const connected = NoticeWords('Connected to your radio.', 'Disconnect to use it in another app.', 'Disconnect');
      expect(serviceWords(status(LinkState.connected, name: 'Räven', repeaters: 3)), connected);
      expect(serviceWords(status(LinkState.connected, name: '')), connected);
      expect(serviceWords(status(LinkState.connected)), const NoticeWords('Connecting…'));
      expect(serviceWords(status(LinkState.connecting)), const NoticeWords('Connecting…'));
      expect(serviceWords(status(LinkState.connecting, name: 'Räven')), const NoticeWords('Connecting to Räven…'));
      expect(serviceWords(status(LinkState.off)), const NoticeWords('Not connected.'));
    });

    test('with several radios: how many, and which one sends', () {
      expect(serviceWords(status(LinkState.connected, name: 'Räven', radios: 2)).title, 'Connected to 2 radios. Räven sends.');
      expect(serviceWords(status(LinkState.connected, name: '', radios: 2)).title, 'Connected to your radio.');
      expect(serviceWords(status(LinkState.connecting, name: 'Räven', radios: 2)).title, 'Connecting to Räven…');
    });

    test('a fault: the status line\'s sentence, then what to do', () {
      for (final fault in [LinkFault.outOfRange, LinkFault.radioGone, LinkFault.other]) {
        expect(
          serviceWords(status(LinkState.off, fault: fault)),
          const NoticeWords('Radio out of reach. Trying again.', 'Switch it on and hold it near your phone.'),
        );
      }
      expect(
        serviceWords(status(LinkState.off, fault: LinkFault.bluetoothOff)),
        const NoticeWords('Bluetooth is off.', 'Switch Bluetooth on to reach your radio.'),
      );
      expect(serviceWords(status(LinkState.off, fault: LinkFault.staleBond)), const NoticeWords('The radio must be connected again.', 'Open Stafett to fix it.'));
      expect(serviceWords(status(LinkState.off, fault: LinkFault.pairingRefused)), const NoticeWords('The radio must be connected again.', 'Open Stafett to fix it.'));
      expect(
        serviceWords(status(LinkState.off, fault: LinkFault.permissionMissing)),
        const NoticeWords('Stafett cannot use Bluetooth.', 'Open Stafett to fix it.'),
      );
    });

    test('every state says what the status line says, but for the repeaters', () {
      for (final s in [
        status(LinkState.connecting, name: 'Räven'),
        status(LinkState.off),
        status(LinkState.off, fault: LinkFault.outOfRange),
        status(LinkState.off, fault: LinkFault.bluetoothOff),
      ]) {
        expect(serviceWords(s).title, statusWords(s).words);
      }
    });

    test('words with and without the button are two different notices, or the button would stay when the radio is gone', () {
      expect(const NoticeWords('a', 'b', 'c'), isNot(const NoticeWords('a', 'b')));
      expect(const NoticeWords('a', 'b', 'c'), const NoticeWords('a', 'b', 'c'));
    });

    test('it runs while a radio is chosen and the switch is on', () {
      expect(serviceWanted(hasRadio: true, switchedOn: true), isTrue);
      expect(serviceWanted(hasRadio: true, switchedOn: false), isFalse);
      expect(serviceWanted(hasRadio: false, switchedOn: true), isFalse);
    });
  });

  group('the service', () {
    test('runs from the start with a radio chosen, and follows the link in the status line\'s words', () async {
      final back = await Back.open(connect: false);
      expect(back.notifier.service, const NoticeWords('Not connected.'));
      expect(await back.app.connect(), isTrue);
      await back.settle();
      expect(back.notifier.service!.title, 'Connected to your radio.');
      back.b.link.drop();
      await back.settle();
      expect(back.notifier.service!.title, 'Radio out of reach. Trying again.');
    });

    test('its notification is written again only when its words change', () async {
      final back = await Back.open();
      final before = back.notifier.said('service:').length;
      await back.b.hear(regionFrame(1));
      await back.b.hear(regionFrame(2));
      expect(back.app.status.repeatersHeard, 2);
      expect(back.notifier.said('service:'), hasLength(before));
    });

    test('its button lets the radio go as Settings does: the service ends, and nothing connects by itself', () async {
      final store = MemoryChatStore(now: () => phoneTime);
      final back = await Back.open(store: store);
      back.notifier.tapDisconnect();
      await back.settle();
      expect(back.app.status.link, LinkState.off);
      expect(back.app.status.heldByYou, isTrue);
      expect(back.notifier.service, isNull);
      expect(back.notifier.radioGone, isNull, reason: 'the person asked for it');
    });

    test('the button is there only while the radio is connected, and a late tap does no harm', () async {
      final back = await Back.open();
      expect(back.notifier.service!.button, 'Disconnect');
      back.b.link.drop();
      await back.settle();
      expect(back.notifier.service!.button, isNull);
      back.notifier.tapDisconnect();
      await back.settle();
      expect(back.app.status.heldByYou, isTrue);
      expect(back.notifier.service, isNull);
    });

    test('with no radio chosen it does not run; it starts when one is chosen', () async {
      final back = await Back.open(connect: false, radio: false);
      expect(back.notifier.calls, isEmpty);
      await back.chosen.choose(back.b.link);
      await back.settle();
      expect(back.notifier.service, const NoticeWords('Not connected.'));
    });

    test('"Use another radio" with none chosen stops it', () async {
      final back = await Back.open();
      await back.chosen.choose(null);
      await back.settle();
      expect(back.notifier.service, isNull);
      expect(back.notifier.calls.last, 'service stopped');
      expect(back.notifier.said('service stopped'), hasLength(1));
    });

    test('the switch is on by default; off stops the service and is remembered; on starts it again', () async {
      final store = MemoryChatStore(now: () => phoneTime);
      final back = await Back.open(store: store);
      final service = back.background.service;
      expect(service.on, isTrue);
      await service.setOn(false);
      expect(service.on, isFalse);
      expect(back.notifier.service, isNull);
      expect(await store.loadServiceOn(), isFalse);
      back.b.link.drop();
      await back.settle();
      expect(back.notifier.service, isNull, reason: 'a status change does not start it');
      expect(back.notifier.said('service stopped'), hasLength(1));
      await service.setOn(true);
      expect(back.notifier.service!.title, 'Radio out of reach. Trying again.');
      expect(await store.loadServiceOn(), isTrue);
    });

    test('a switch that was turned off in an earlier run is off, and nothing is started', () async {
      final store = MemoryChatStore(now: () => phoneTime);
      await store.saveServiceOn(false);
      final back = await Back.open(store: store);
      expect(back.background.service.on, isFalse);
      expect(back.notifier.said('service'), isEmpty);
    });

    test('a start that Android has not confirmed is asked for again at the next change', () async {
      final refused = await Back.open(connect: false, radio: false);
      refused.notifier.refuseService = true;
      await refused.chosen.choose(refused.b.link);
      await refused.settle();
      await refused.chosen.choose(refused.b.link);
      await refused.settle();
      expect(refused.notifier.said('service:'), ['service: Not connected.', 'service: Not connected.']);
    });

    test('messages are notified with the switch off too, while the app lives', () async {
      final back = await Back.open();
      await back.background.service.setOn(false);
      await back.receive(fromAda('one'));
      expect(back.notifier.messages, hasLength(1));
    });

    test('put away, it follows nothing more', () async {
      final back = await Back.open();
      final calls = back.notifier.calls.length;
      await back.background.dispose();
      back.notifier.tapDisconnect();
      await back.settle();
      expect(back.app.status.heldByYou, isFalse);
      back.b.link.drop();
      await back.chosen.choose(null);
      await pumpEventQueue();
      expect(back.notifier.calls, hasLength(calls));
    });
  });
}

/// A repeater says a region: one more repeater heard.
List<int> regionFrame(int repeater) => announcement('se-xxx', repeater: repeater);
