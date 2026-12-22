import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/no_link.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show announcement;
import 'app_state_test.dart' show Bench, Radio, adaId, bench, prat, pratId, secret;

const cmdSetChannel = 32;

/// The first 16 bytes of the SHA-256 of a hashtag channel's name.
List<int> hashtagSecret(String name) => sha256.convert(utf8.encode(name)).bytes.sublist(0, 16);

/// A radio that also takes "set channel", and keeps what it was told.
Future<(Bench, List<Uint8List>)> benchThatSetsChannels({Radio? radio}) async {
  final b = await bench(radio: radio);
  final sets = <Uint8List>[];
  final answer = b.link.onSend!;
  b.link.onSend = (f) {
    if (f[0] != cmdSetChannel) return answer(f);
    sets.add(f);
    final name = utf8.decode(f.sublist(2, f.indexOf(0, 2)));
    b.radio.slots[f[1]] = channelFrame(f[1], name, secret: f.sublist(34, 50));
    return [ok];
  };
  return (b, sets);
}

void main() {
  group('repeaters heard, in the status', () {
    test('none at the start', () async {
      final b = await bench();
      expect(b.app.status.repeatersHeard, 0);
    });

    test('each repeater heard is said once, and hearing it again says nothing', () async {
      final b = await bench();
      final before = b.statuses.length;
      await b.hear(heardFrame(path: [0x4c], payload: [1, 2]));
      expect(b.app.status.repeatersHeard, 1);
      expect(b.statuses, hasLength(before + 1));
      await b.hear(heardFrame(path: [0x4c], payload: [3, 4]));
      expect(b.statuses, hasLength(before + 1));
      await b.hear(heardFrame(path: [0x5a], payload: [1, 2]));
      expect(b.statuses.last.repeatersHeard, 2);
      expect(b.statuses, hasLength(before + 2));
    });

    test('a frame that is no evidence changes nothing and starts no timer', () async {
      final b = await bench();
      final before = b.statuses.length;
      final timers = b.timers.pending;
      await b.hear(heardFrame(path: [], payload: [1, 2]));
      expect(b.statuses, hasLength(before));
      expect(b.timers.pending, timers);
    });

    test('a repeater that is not heard again leaves after 30 minutes, and that is said without any frame', () async {
      final b = await bench();
      await b.hear(heardFrame(path: [0x4c], payload: [1, 2]));
      await b.pass(const Duration(minutes: 29, seconds: 59));
      expect(b.app.status.repeatersHeard, 1);
      final before = b.statuses.length;
      await b.pass(const Duration(seconds: 1));
      expect(b.statuses, hasLength(before + 1));
      expect(b.statuses.last.repeatersHeard, 0);
    });

    test('each leaves at its own time', () async {
      final b = await bench();
      await b.hear(heardFrame(path: [0x4c], payload: [1, 2]));
      await b.pass(const Duration(minutes: 10));
      await b.hear(heardFrame(path: [0x5a], payload: [1, 2]));
      await b.pass(const Duration(minutes: 20));
      expect(b.statuses.last.repeatersHeard, 1);
      await b.pass(const Duration(minutes: 9, seconds: 59));
      expect(b.app.status.repeatersHeard, 1);
      await b.pass(const Duration(seconds: 1));
      expect(b.statuses.last.repeatersHeard, 0);
    });

    test('one that is heard again stays, and one timer waits at a time', () async {
      final b = await bench();
      final timers = b.timers.pending;
      await b.hear(heardFrame(path: [0x4c], payload: [1, 2]));
      expect(b.timers.pending, timers + 1);
      await b.pass(const Duration(minutes: 20));
      await b.hear(heardFrame(path: [0x4c], payload: [3, 4]));
      expect(b.timers.pending, timers + 1);
      await b.pass(const Duration(minutes: 20));
      expect(b.app.status.repeatersHeard, 1);
      expect(b.timers.pending, timers + 1);
      await b.pass(const Duration(minutes: 10));
      expect(b.app.status.repeatersHeard, 0);
      expect(b.timers.pending, timers);
    });

    test('an announcement counts its repeater too', () async {
      final b = await bench();
      await b.hear(announcement('jkp', repeater: 7));
      expect(b.app.status.repeatersHeard, 1);
    });

    test('two statuses that differ only in the count are not equal', () {
      const a = AppStatus(link: LinkState.connected, fault: null, radioName: 'R', scope: ScopeChoice(null, ScopeSource.none));
      const c = AppStatus(
        link: LinkState.connected,
        fault: null,
        radioName: 'R',
        scope: ScopeChoice(null, ScopeSource.none),
        repeatersHeard: 1,
      );
      expect(a.repeatersHeard, 0);
      expect(a, isNot(c));
      expect(a.hashCode, isNot(c.hashCode));
    });

    test('put away with a repeater counted, no timer is left', () async {
      final b = await bench();
      await b.hear(heardFrame(path: [0x4c], payload: [1, 2]));
      await b.app.dispose();
      expect(b.timers.pending, 0);
    });
  });

  group('titles follow the names', () {
    test('a contact that is renamed: its conversation takes the new name', () async {
      final b = await bench();
      await b.receive(directFrame(text: 'hej'));
      expect((await b.store.conversation(adaId))!.title, 'Ada');
      b.radio.contacts = [contactFrame(seed: 1, name: 'SE-XXX-Hill-1A2B')];
      await b.app.contacts.refresh();
      await b.settle();
      expect((await b.store.conversation(adaId))!.title, 'SE-XXX-Hill-1A2B');
    });

    test('a channel that is renamed: its conversation takes the new name', () async {
      final b = await bench();
      await b.receive(channelMessageFrame(channel: 2, text: 'Ada: hej'));
      expect((await b.store.conversation(pratId))!.title, '#prat');
      b.radio.slots[2] = channelFrame(2, '#snack', secret: secret);
      await b.app.channels.read();
      await b.settle();
      expect((await b.store.conversation(pratId))!.title, '#snack');
    });

    test('a channel moved to another slot keeps its conversation and name', () async {
      final b = await bench(autoGroups: false);
      await b.receive(channelMessageFrame(channel: 2, text: 'Ada: hej'));
      b.radio.slots = {0: b.radio.slots[0]!, 3: channelFrame(3, '#prat', secret: secret)};
      await b.app.channels.read();
      await b.settle();
      expect((await b.store.conversation(pratId))!.title, '#prat');
      expect(await b.store.conversations(), hasLength(1));
    });

    test('nothing is written when the names are as they were', () async {
      final b = await bench();
      await b.receive(directFrame(text: 'hej'));
      await b.receive(channelMessageFrame(channel: 2, text: 'Ada: hej'));
      var changes = 0;
      b.store.changes.listen((_) => changes++);
      await b.app.contacts.refresh();
      await b.app.channels.read();
      await b.settle();
      expect(changes, 0);
    });

    test('a name that became empty, and a contact or channel that is gone, leave the title', () async {
      final b = await bench();
      await b.receive(directFrame(text: 'hej'));
      await b.receive(channelMessageFrame(channel: 2, text: 'Ada: hej'));
      b.radio.contacts = [contactFrame(seed: 1, name: '')];
      b.radio.slots[2] = channelFrame(2, '', secret: secret);
      await b.app.contacts.refresh();
      await b.app.channels.read();
      await b.settle();
      expect((await b.store.conversation(adaId))!.title, 'Ada');
      expect((await b.store.conversation(pratId))!.title, '#prat');
      b.radio.contacts = [];
      b.radio.slots.remove(2);
      await b.app.contacts.refresh();
      await b.app.channels.read();
      await b.settle();
      expect((await b.store.conversation(adaId))!.title, 'Ada');
      expect((await b.store.conversation(pratId))!.title, '#prat');
    });

    test('an unknown sender\'s conversation keeps its bytes as title', () async {
      final b = await bench(autoGroups: false);
      await b.receive(directFrame(seed: 9, text: 'vem'));
      final unknown = (await b.store.conversations()).single;
      expect(unknown.id.isUnknownSender, isTrue);
      await b.app.channels.read();
      await b.settle();
      expect((await b.store.conversations()).single.title, unknown.title);
    });

    test('only the conversation of the renamed one changes', () async {
      final b = await bench(autoGroups: false);
      b.radio.contacts = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 9, name: 'Bo')];
      await b.app.contacts.refresh();
      await b.receive(directFrame(text: 'hej'));
      await b.receive(directFrame(seed: 9, text: 'hej'));
      b.radio.contacts = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 9, name: 'SE-XXX-Lake-9C0D')];
      await b.app.contacts.refresh();
      await b.settle();
      expect([for (final c in await b.store.conversations()) c.title]..sort(), ['Ada', 'SE-XXX-Lake-9C0D']);
    });
  });

  group('joining a hashtag channel', () {
    test('the name is made lower case and gets its #', () {
      expect(ChannelList.hashtagName('Test'), '#test');
      expect(ChannelList.hashtagName('  #Fiske-Vatten2 '), '#fiske-vatten2');
      expect(ChannelList.hashtagName('#${'a' * 30}'), '#${'a' * 30}');
    });

    test('what is no hashtag name', () {
      for (final typed in ['', '#', '##test', 'två ord', 'test-', '-test', 'a--b', 'å', '#${'a' * 31}', 'a_b']) {
        expect(ChannelList.hashtagName(typed), isNull, reason: typed);
      }
    });

    test('it goes into the first empty slot with the name and the secret of the name, and the slot is read back', () async {
      final (b, sets) = await benchThatSetsChannels();
      final events = <void>[];
      b.app.channels.changed.listen(events.add);
      final slot = await b.app.channels.joinHashtag('Fiske');
      await b.settle();
      expect(sets, hasLength(1));
      expect(sets.single.length, 50);
      expect(sets.single[1], 1, reason: 'slots 0 and 2 are taken');
      expect(utf8.decode(sets.single.sublist(2, 8)), '#fiske');
      expect(sets.single.sublist(8, 34), everyElement(0));
      expect(sets.single.sublist(34), hashtagSecret('#fiske'));
      expect(slot.index, 1);
      expect(slot.name, '#fiske');
      expect(slot.isEmpty, isFalse);
      expect(b.app.channels.slots[1].name, '#fiske');
      expect(b.app.channels.inUse.map((s) => s.name), ['Public', '#fiske', '#prat']);
      expect(events, hasLength(1));
    });

    test('a channel the radio holds already is given back, and nothing is sent', () async {
      final radio = Radio()..slots[3] = channelFrame(3, '#fiske', secret: hashtagSecret('#fiske'));
      final (b, sets) = await benchThatSetsChannels(radio: radio);
      final slot = await b.app.channels.joinHashtag('#FISKE');
      expect(slot.index, 3);
      expect(sets, isEmpty);
    });

    test('a slot with the same name and another secret is another channel', () async {
      final radio = Radio()..slots[1] = channelFrame(1, '#fiske', secret: secret);
      final (b, sets) = await benchThatSetsChannels(radio: radio);
      final slot = await b.app.channels.joinHashtag('fiske');
      expect(slot.index, 3);
      expect(sets, hasLength(1));
    });

    test('no empty slot: no room, and nothing is sent', () async {
      final radio = Radio();
      for (final i in [1, 3]) {
        radio.slots[i] = channelFrame(i, 'full$i', secret: List.filled(16, i));
      }
      final (b, sets) = await benchThatSetsChannels(radio: radio);
      await expectLater(b.app.channels.joinHashtag('fiske'), throwsA(isA<RadioNoRoom>()));
      expect(sets, isEmpty);
      expect(const RadioNoRoom().toString(), 'RadioNoRoom');
    });

    test('a name that is none is refused before anything is sent', () async {
      final (b, sets) = await benchThatSetsChannels();
      await expectLater(b.app.channels.joinHashtag('två ord'), throwsArgumentError);
      expect(sets, isEmpty);
    });

    test('the radio refuses: the slots are as they were', () async {
      final b = await bench();
      final answer = b.link.onSend!;
      b.link.onSend = (f) => f[0] == cmdSetChannel ? [[1, 2]] : answer(f);
      final before = b.app.channels.slots;
      await expectLater(b.app.channels.joinHashtag('fiske'), throwsA(isA<RadioRefused>()));
      expect(b.app.channels.slots, same(before));
    });

    test('before the radio is started it is refused as not started', () async {
      final b = await bench(connect: false);
      await expectLater(b.app.channels.joinHashtag('fiske'), throwsA(isA<RadioNotStarted>()));
    });

    test('the joined channel can be written on, and its conversation has its name', () async {
      final (b, _) = await benchThatSetsChannels();
      final slot = await b.app.channels.joinHashtag('fiske');
      b.app.sendChannel(slot, 'napp');
      await b.settle();
      final conversation = (await b.store.conversation(ConversationId.channel(slot)))!;
      expect(conversation.title, '#fiske');
      expect(prat.name, '#prat');
    });
  });

  group('no radio chosen', () {
    test('the link is off, cannot be opened, and takes no frame', () async {
      final link = NoLink();
      expect(link.state, LinkState.off);
      expect(link.fault, isNull);
      await expectLater(link.open(), throwsA(isA<LinkException>()));
      expect(link.state, LinkState.off);
      await expectLater(link.send(Uint8List(1)), throwsA(isA<LinkException>()));
      await link.close();
    });

    test('the app state opens on it and shows what the store holds', () async {
      final store = MemoryChatStore();
      await store.keepConversation(pratId, title: '#prat');
      final app = await AppState.open(NoLink(), store);
      expect(app.status.link, LinkState.off);
      expect(app.status.isStarted, isFalse);
      expect(await app.store.conversations(), hasLength(1));
      await app.dispose();
    });
  });
}
