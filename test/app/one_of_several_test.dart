import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/connector/meshcore_protocol.dart' show cmdSyncNextMessage;
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/chat.dart';
import 'package:stafett/src/app/radio_parts.dart';
import 'package:stafett/src/app/repeater_control.dart';
import 'package:stafett/src/firstrun/start_connect.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';
import 'app_state_test.dart' show Bench, GatedStore, HeldLink, LoggedLink, Radio, adaId, bench, boId, cmdAddUpdateContact, pratId, second;

/// A phone that can keep no setting and settle no message while [full], and answers a setting first when [gate] is done.
class FullPhone extends MemoryChatStore {
  bool full = false;
  Completer<void>? gate;

  @override
  Future<void> putSetting(String key, String? value) async {
    await gate?.future;
    await super.putSetting(key, value);
  }

  @override
  Future<int> settleOutgoing({String? outbox}) async => full ? throw StateError('full') : await super.settleOutgoing(outbox: outbox);
}

/// A link that takes its time to open, as a Bluetooth one does, and then does not.
class SlowOpening extends LoggedLink {
  SlowOpening(super.name, super.log);

  Completer<void>? opening;

  /// The end of a try says nothing of the link, which is another radio's by then.
  bool keepsState = false;

  /// As a Bluetooth link: what goes wrong after a try is only heard by whoever made it.
  @override
  bool reconnectsItself = false;

  @override
  Future<void> open() async {
    final wait = opening;
    if (wait == null) return super.open();
    if (state != LinkState.off) return;
    log.add('$name opens');
    setState(LinkState.connecting);
    await wait.future;
    if (!keepsState) setState(LinkState.off, fault: LinkFault.outOfRange);
    throw const LinkException(LinkFault.outOfRange);
  }
}

/// Doing something to one of several radios (NEWCOMER-APP-9q): letting go of it, connecting it, moving it in the
/// owner's order. The other one is connected in every test, and is looked at afterwards.
void main() {
  /// Two connected radios whose links write down when they open and close. The first is in use.
  Future<({Bench b, LoggedLink first, LoggedLink other, Radio radio, List<String> log})> two({Radio? mine, Radio? theirs, ChatStore? store, LoggedLink Function(List<String>)? on}) async {
    final log = <String>[];
    final first = LoggedLink('first', log), other = on?.call(log) ?? LoggedLink('second', log);
    final b = await bench(link: first, radio: mine, store: store);
    final (_, radio) = await second(b, on: other, like: theirs, name: 'Reserv');
    await b.settle();
    log.clear();
    return (b: b, first: first, other: other, radio: radio, log: log);
  }

  int count(ScriptedLink link, int command) => link.sent.where((f) => f[0] == command).length;
  String keyIn(RadioParts radio) => radio.key!;

  test('"Connect" for one that is there does nothing', () async {
    final t = await two();
    t.b.app.radios.forEach(t.b.app.reconnect);
    await t.b.settle();
    expect(t.log, isEmpty);
  });

  group('what a message was sent from', () {
    Future<List<String?>> from(Bench b, ConversationId id) async => [for (final message in await b.store.messages(id)) message.sentFrom];

    test('is kept when it was not the first, in a group and to a person, and not when it was', () async {
      final t = await two();
      expect(Chat(t.b.app, adaId).send('ett'), isNull);
      expect(Chat(t.b.app, pratId).send('ett'), isNull);
      await t.b.settle();
      t.first.drop();
      await t.b.settle();
      expect(t.b.app.radioInUse, t.b.app.radios.last);
      expect(Chat(t.b.app, adaId).send('två'), isNull);
      expect(Chat(t.b.app, pratId).send('två'), isNull);
      await t.b.settle();
      expect((await from(t.b, adaId), await from(t.b, pratId)).toString(), '([null, Reserv], [null, Reserv])');
      // The one it went through made the first of them changes nothing in what was sent.
      t.b.app.orderRadios(t.b.app.radios.reversed.toList());
      expect(Chat(t.b.app, adaId).send('tre'), isNull);
      await t.b.settle();
      expect(await from(t.b, adaId), [null, 'Reserv', null]);
      expect(t.b.errors, isEmpty);
    });

    test('is what it was when it was given to the radio, also when that became the first before it was stored', () async {
      final t = await two();
      t.first.drop();
      await t.b.settle();
      expect(Chat(t.b.app, adaId).send('hej'), isNull);
      t.b.app.orderRadios(t.b.app.radios.reversed.toList());
      await t.b.settle();
      expect(await from(t.b, adaId), ['Reserv']);
    });

    test('is nothing with one radio, also after the first was let go of', () async {
      final t = await two();
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      expect(Chat(t.b.app, adaId).send('hej'), isNull);
      await t.b.settle();
      expect(await from(t.b, adaId), [null]);
    });

    test('"Send again" goes through the radio in use, and nothing is sent again by itself', () async {
      final t = await two();
      final before = count(t.other, cmdSendDirect);
      await t.b.store.addOutgoing(adaId, const OutgoingMessage(id: 900, channelIndex: null, text: 'hej', senderTime: 1, state: DeliveryState.notConfirmed, attempts: 1), title: 'Ada');
      t.first.drop();
      await t.b.settle();
      await t.b.pass(const Duration(hours: 1));
      expect(count(t.other, cmdSendDirect), before);
      expect(Chat(t.b.app, adaId).sendAgain((await t.b.store.messages(adaId)).single), isNull);
      await t.b.settle();
      expect((count(t.other, cmdSendDirect), count(t.first, cmdSendDirect)), (before + 1, 0));
      expect(await from(t.b, adaId), [null, 'Reserv']);
    });
  });

  group('letting go of one', () {
    test('that is not in use closes its link alone, and the one in use goes on as it was', () async {
      final t = await two();
      final session = t.b.app.session, starts = count(t.first, cmdAppStart);
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.settle();
      expect(t.log, ['second closes']);
      expect((t.b.app.radios.length, t.b.app.status.radiosHere, t.first.state), (1, 1, LinkState.connected));
      expect((identical(t.b.app.session, session), count(t.first, cmdAppStart)), (true, starts));
      await t.b.receive(directFrame(seed: 1, text: 'kvar'));
      expect(await t.b.texts(adaId), ['kvar']);
      expect(t.b.errors, isEmpty);
    });

    test('that is in use gives its place to the other at once, and what is written goes through that', () async {
      final t = await two();
      final other = t.b.app.radios.last;
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      expect(t.log, ['first closes']);
      expect((t.b.app.radioInUse, t.b.app.link), (other, t.other));
      final before = count(t.other, cmdSendDirect);
      expect(Chat(t.b.app, adaId).send('hej'), isNull);
      await t.b.settle();
      expect((count(t.other, cmdSendDirect) - before, count(t.first, cmdSendDirect)), (1, 0));
      expect(t.b.errors, isEmpty);
    });

    test('that is in use gives its place also to one that is away', () async {
      final t = await two();
      t.other.drop();
      await t.b.settle();
      final other = t.b.app.radios.last;
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      expect((t.b.app.radioInUse, t.b.app.status.link, t.b.app.status.fault), (other, LinkState.off, LinkFault.radioGone));
      await t.other.open();
      await t.b.settle();
      expect((t.b.app.status.link, t.b.app.status.isStarted), (LinkState.connected, true));
      expect(t.b.errors, isEmpty);
    });

    test('while "Disconnect" closes the links works as well', () async {
      final t = await two();
      t.other.closing = Completer<void>();
      final disconnecting = t.b.app.disconnect();
      await pumpEventQueue();
      final removing = t.b.app.removeRadio(t.b.app.radios.first);
      await pumpEventQueue();
      expect(t.b.app.radioInUse, t.b.app.radios.single);
      t.other.closing!.complete();
      await Future.wait([disconnecting, removing]);
      await t.b.settle();
      expect((t.b.app.status.link, t.b.app.heldByYou), (LinkState.off, true));
      expect(await t.b.app.connect(), isTrue);
    });

    test('a message it had not heard back about is not confirmed; one under way through the other is', () async {
      final t = await two();
      expect(Chat(t.b.app, adaId).send('genom den första'), isNull);
      await t.b.settle();
      final other = t.b.app.radios.last;
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      expect(Chat(t.b.app, adaId).send('genom den andra'), isNull);
      await t.b.settle();
      List<(String, String?, DeliveryState?)> now(List<StoredMessage> all) => [for (final m in all) (m.text, m.radio, m.state)];
      final messages = now(await t.b.store.messages(adaId));
      expect(messages.map((m) => '${m.$1}: ${m.$3!.name}').join(', '), 'genom den första: notConfirmed, genom den andra: sent');
      expect(messages.last.$2, keyIn(other));
      t.other.fromRadio([0x82, ...u32(7), ...u32(900)]);
      await t.b.settle();
      expect(now(await t.b.store.messages(adaId)).last.$3, DeliveryState.delivered);
    });

    test('what it had handed over is in the store, and what it says afterwards is not heard', () async {
      final t = await two(theirs: Radio());
      t.radio.waiting.add(directFrame(seed: 1, text: 'i tid'));
      t.other.fromRadio([0x83]);
      await pumpEventQueue();
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.settle();
      expect(await t.b.texts(adaId), ['i tid']);
      await t.other.open();
      t.radio.waiting.add(directFrame(seed: 1, text: 'för sent'));
      t.other.fromRadio([0x83]);
      await t.b.settle();
      expect((await t.b.texts(adaId)).join(','), 'i tid');
      expect(t.b.app.status.radiosHere, 1);
      expect(t.b.errors, isEmpty);
    });

    test('that does not answer, in the middle of its start, holds up nothing', () async {
      final t = await two();
      t.other.drop();
      await t.b.settle();
      t.radio.silent = true;
      await t.other.open();
      await pumpEventQueue();
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.settle();
      expect((t.b.app.radios.length, t.first.state, t.b.app.status.isStarted), (1, LinkState.connected, true));
      expect(t.b.errors, isEmpty);
    });

    test('that is being tried ends the tries', () async {
      final t = await two();
      await t.b.app.disconnect();
      t.other.refuseOpen = LinkFault.outOfRange;
      await t.b.app.connect();
      await t.b.settle();
      final other = t.b.app.radios.last;
      t.log.clear();
      await t.b.app.removeRadio(other);
      await t.b.pass(const Duration(minutes: 5));
      expect(t.log, ['second closes']);
      await t.b.app.connect();
      expect(t.log.where((line) => line.startsWith('second')), ['second closes'], reason: '"Connect" does not know it');
    });

    test('and another in its place: their messages are not taken for each other\'s', () async {
      final t = await two();
      t.first.drop();
      await t.b.settle();
      expect(Chat(t.b.app, adaId).send('genom den andra'), isNull);
      await t.b.settle();
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.settle();
      final (_, _) = await second(t.b);
      await t.b.settle();
      expect(Chat(t.b.app, adaId).send('genom den tredje'), isNull);
      await t.b.settle();
      expect(await t.b.texts(adaId), ['genom den andra', 'genom den tredje']);
      expect({for (final radio in t.b.app.radios) radio.name}, hasLength(2));
    });

    test('and a new one with two left: all three have their own name', () async {
      final t = await two();
      await second(t.b);
      await t.b.app.removeRadio(t.b.app.radios[1]);
      await second(t.b);
      expect({for (final radio in t.b.app.radios) radio.name}, hasLength(3));
    });

    test('settles only what went through it, also with one under way through each', () async {
      final t = await two();
      final [first, other] = t.b.app.radios;
      await t.b.pass(const Duration(seconds: 10));
      expect(Chat(t.b.app, adaId).send('genom den första'), isNull);
      await t.b.settle();
      t.b.app.orderRadios([other, first]);
      expect(Chat(t.b.app, adaId).send('genom den andra'), isNull);
      await t.b.settle();
      await t.b.app.removeRadio(first);
      await t.b.settle();
      expect([for (final m in await t.b.store.messages(adaId)) m.state!.name].join(', '), 'notConfirmed, sent');
    });

    for (final gone in [false, true]) {
      test('waits for what it handed over to be stored${gone ? ', also when it went before that' : ', with its link open'}', () async {
        final store = GatedStore();
        final t = await two(store: store);
        store.gate = Completer<void>();
        t.radio.waiting.add(directFrame(seed: 1, text: 'i tid'));
        t.other.fromRadio([0x83]);
        await pumpEventQueue();
        if (gone) t.other.drop();
        var over = false;
        final removing = t.b.app.removeRadio(t.b.app.radios.last).then((_) => over = true);
        await pumpEventQueue();
        expect((over, t.other.state), (false, gone ? LinkState.off : LinkState.connected));
        store.gate!.complete();
        await removing;
        expect(await t.b.texts(adaId), ['i tid']);
      });
    }

    test('a message from somebody only it knew is stored under their name', () async {
      final store = GatedStore();
      final t = await two(store: store, theirs: Radio()..contacts = [contactFrame(seed: 9, name: 'Bo')]);
      store.gate = Completer<void>();
      t.radio.waiting.addAll([directFrame(seed: 1, text: 'först'), directFrame(seed: 9, text: 'från Bo')]);
      t.other.fromRadio([0x83]);
      await pumpEventQueue();
      final removing = t.b.app.removeRadio(t.b.app.radios.last);
      await pumpEventQueue();
      store.gate!.complete();
      await removing;
      expect(await t.b.texts(boId), ['från Bo']);
      expect((await store.conversation(boId))!.title, 'Bo');
    });

    test('a group message handed over while its groups are still read is in its group', () async {
      final t = await two();
      t.other.drop();
      await t.b.settle();
      var held = true;
      t.radio.before = (f) => held && f[0] == cmdGetContacts ? const [] : null;
      t.radio.waiting.add(channelMessageFrame(channel: 1, text: 'Ada: mitt i starten'));
      await t.other.open();
      await pumpEventQueue();
      t.other.fromRadio([0x83]);
      await pumpEventQueue();
      final removing = t.b.app.removeRadio(t.b.app.radios.last);
      await pumpEventQueue();
      held = false;
      for (final frame in contactList(t.radio.contacts)) {
        t.other.fromRadio(frame);
      }
      await removing;
      await t.b.settle();
      expect((await t.b.store.messages(pratId)).map((m) => m.text), ['mitt i starten']);
      expect(t.b.app.unplaced, 0);
    });

    test('while it starts: a start that ends before the link is closed counts for nothing', () async {
      final store = GatedStore(), held = HeldLink();
      final b = await bench(store: store);
      final (_, radio) = await second(b, on: held);
      store.gate = Completer<void>();
      radio.waiting.add(directFrame(seed: 1, text: 'i tid'));
      held.fromRadio([0x83]);
      await pumpEventQueue();
      held.drop();
      await pumpEventQueue();
      held.hold = Completer<void>();
      await held.open();
      await pumpEventQueue();
      final gone = b.app.radios.last, removing = b.app.removeRadio(gone);
      held.hold!.complete();
      await pumpEventQueue();
      expect((gone.session.isStarted, held.state), (true, LinkState.connected), reason: 'the store is still at work');
      expect((b.app.status.radiosHere, b.app.radioInUse), (1, b.app.radios.single));
      store.gate!.complete();
      await removing;
      expect(b.errors, isEmpty);
    });

    test('a message asked for is waited for, and the next is left on the radio', () async {
      final t = await two();
      t.radio.before = (f) => f[0] == cmdSyncNextMessage ? const [] : null;
      t.other.fromRadio([0x83]);
      await pumpEventQueue();
      final asked = count(t.other, cmdSyncNextMessage);
      final removing = t.b.app.removeRadio(t.b.app.radios.last);
      await pumpEventQueue();
      expect(t.other.state, LinkState.connected);
      t.other.fromRadio(directFrame(seed: 1, text: 'på väg'));
      await removing;
      expect(await t.b.texts(adaId), ['på väg']);
      expect(count(t.other, cmdSyncNextMessage), asked);
    });

    test('while it is away and its link takes its time to close: it is not tried again', () async {
      final t = await two();
      t.other
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      t.b.app.reconnect(t.b.app.radios.last);
      await pumpEventQueue();
      t.other.closing = Completer<void>();
      final removing = t.b.app.removeRadio(t.b.app.radios.last);
      t.log.clear();
      await t.b.pass(const Duration(seconds: 5));
      expect(t.log.where((line) => line == 'second opens'), isEmpty);
      t.other.closing!.complete();
      await removing;
    });

    test('on a full phone: the rest is done all the same, and what went wrong is said', () async {
      final store = FullPhone();
      final t = await two(store: store);
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      t.other.refuseOpen = LinkFault.outOfRange;
      t.other.drop();
      await t.b.settle();
      store.full = true;
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      expect((t.b.errors.length, starter.trying, t.b.app.radios.length), (1, true, 1));
      starter.stop();
    });

    test('after "Disconnect" or with its pairing refused: "Connect" does not open it', () async {
      final t = await two();
      await t.b.app.disconnect();
      await t.b.app.removeRadio(t.b.app.radios.last);
      t.log.clear();
      await t.b.app.connect();
      expect(t.log.join(', '), 'first opens');
      final third = LoggedLink('third', t.log);
      await second(t.b, on: third);
      third
        ..refuseOpen = LinkFault.pairingRefused
        ..drop();
      await t.b.settle();
      t.b.app.reconnect(t.b.app.radios.last);
      await t.b.settle();
      await t.b.app.removeRadio(t.b.app.radios.last);
      t.log.clear();
      await t.b.app.connect();
      expect(t.log.join(', '), 'first opens');
    });

    test('while the phone notes that "Connect" was asked: it is not opened', () async {
      final store = FullPhone();
      final t = await two(store: store);
      await t.b.app.disconnect();
      store.gate = Completer<void>();
      final other = t.b.app.radios.last;
      final connecting = t.b.app.connect(radio: other);
      await pumpEventQueue();
      final removing = t.b.app.removeRadio(other);
      t.log.clear();
      store.gate!.complete();
      expect(await connecting, isFalse);
      await removing;
      expect(t.log.where((line) => line == 'second opens'), isEmpty);
    });

    test('that is not one of several is refused, and changes nothing', () async {
      final t = await two();
      final gone = t.b.app.radios.last;
      await t.b.app.removeRadio(gone);
      await expectLater(t.b.app.removeRadio(gone), throwsStateError);
      await expectLater(t.b.app.removeRadio(t.b.app.radios.single), throwsStateError);
      expect((t.b.app.radios.length, t.first.state), (1, LinkState.connected));
    });

    test('the owner\'s scope reaches it no more, and still the other', () async {
      final t = await two();
      await t.b.app.removeRadio(t.b.app.radios.last);
      final sent = t.other.sent.length;
      t.b.app.scope.chooseScope('se-m');
      await t.b.settle();
      expect((t.other.sent.length, t.b.app.ownerScope.name), (sent, 'se-m'));
      expect(await t.b.store.loadOwnerScope(), OwnerScope.named('se-m'));
    });

    test('who only it knew is there until it is forgotten; one there is a chat with stays kept', () async {
      final t = await two(
        mine: Radio()..contacts = [contactFrame(seed: 1, name: 'Ada')],
        theirs: Radio()..contacts = [contactFrame(seed: 9, name: 'Bo'), contactFrame(seed: 2, name: 'Cia')],
      );
      await t.b.store.keepConversation(boId, title: 'Bo');
      final key = keyIn(t.b.app.radios.last);
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.app.forgetContactsOf(key);
      expect([for (final contact in t.b.app.known) contact.name], ['Ada']);
      final kept = await t.b.store.keptContacts();
      expect({for (final contact in kept) contact.name: contact.radios.length}, {'Ada': 1, 'Bo': 0});
    });

    test('forgetting what a third knew takes nothing from the two that are left', () async {
      final t = await two(theirs: Radio()..contacts = [contactFrame(seed: 9, name: 'Bo')]);
      final gone = ConversationId.contactKey(key(5)).value.substring(2);
      await t.b.store.keepContacts(gone, put: [KeptContact(key: ConversationId.contactKey(key(6)).value.substring(2), name: 'Spöke', typeCode: 1, lastAdvert: 1, lastModified: 1, latitude: 0, longitude: 0, radios: {gone})], gone: const []);
      final again = await bench(store: t.b.store, radio: t.b.radio);
      await second(again, like: t.radio);
      await again.settle();
      expect([for (final contact in again.app.known) contact.name], contains('Spöke'));
      await again.app.forgetContactsOf(gone);
      expect([for (final contact in again.app.known) contact.name], ['Ada', 'Bo']);
    });
  });

  group('back to one radio, the favourites are its own again', () {
    Radio marked(Map<int, int> flags) =>
        Radio()..contacts = [for (final MapEntry(:key, :value) in flags.entries) contactFrame(seed: key, name: 'P$key', flags: value)];
    String on(Radio radio) => [for (final contact in radio.contacts) if (contact[34] & 1 == 1) contact[1]].join(',');
    /// How many radios' marks were taken into the phone's own. None when the radio's own count.
    Future<int?> met(Bench b) async => (await b.store.setting(AppState.markedFromKey))?.split(' ').length;

    /// The first radio goes and comes back.
    Future<void> back(({Bench b, LoggedLink first, LoggedLink other, Radio radio, List<String> log}) t) async {
      t.first.drop();
      await t.b.settle();
      await t.first.open();
      await t.b.settle();
      await t.b.pass(const Duration(seconds: 10));
    }

    test('at once when it is there, and a mark is then the radio\'s', () async {
      final t = await two(mine: marked({1: 0x01, 9: 0}), theirs: marked({1: 0, 9: 0x01}));
      expect(await met(t.b), 2);
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.settle();
      expect((await met(t.b), on(t.b.radio)), (null, '1,9'));
      await t.b.app.setFavourite(boId, on: false);
      expect((on(t.b.radio), t.b.app.isFavourite(boId), t.b.app.isFavourite(adaId)), ('1', false, true));
    });

    test('one that is away gets the phone\'s marks first, and its old ones do not come back', () async {
      final t = await two(mine: marked({1: 0x01, 9: 0x01}), theirs: marked({1: 0x01, 9: 0x01}));
      t.other.drop();
      await t.b.settle();
      await t.b.app.setFavourite(boId, on: false);
      await t.b.settle();
      expect((on(t.b.radio), on(t.radio)), ('1', '1,9'));
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      expect((await met(t.b), t.b.app.isFavourite(boId)), (2, false), reason: 'the phone\'s still count');
      await t.other.open();
      await t.b.settle();
      expect((on(t.radio), await met(t.b), t.b.app.isFavourite(boId)), ('1', null, false));
    });

    test('one that does not take a mark keeps the phone\'s until it does', () async {
      final t = await two(mine: marked({1: 0}), theirs: marked({1: 0}));
      t.b.radio.before = (f) => f[0] == cmdAddUpdateContact ? const [] : null;
      await t.b.app.setFavourite(adaId, on: true);
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.pass(const Duration(seconds: 30));
      expect((on(t.b.radio), await met(t.b), t.b.app.isFavourite(adaId)), ('', 2, true));
      t.b.radio.before = null;
      await t.b.app.setFavourite(adaId, on: true);
      await t.b.pass(const Duration(seconds: 30));
      expect((on(t.b.radio), await met(t.b), t.b.app.isFavourite(adaId)), ('1', null, true));
    });

    /// What the radio in use was last told about the contact with [seed]: marked or not.
    bool? toldOf(Bench b, int seed) => b.link.sent.where((f) => f[0] == cmdAddUpdateContact && f[1] == seed).lastOrNull?[34].isOdd;

    test('a mark on somebody already passed, made while the rest are set, reaches the radio too', () async {
      final t = await two(mine: marked({1: 0, 9: 0}), theirs: marked({1: 0, 9: 0}));
      t.b.radio.before = (f) => f[0] == cmdAddUpdateContact ? const [[1, 6]] : null;
      await t.b.app.setFavourite(boId, on: true);
      await t.b.pass(const Duration(seconds: 30));
      var asked = 0;
      t.b.radio.before = (f) => f[0] == cmdAddUpdateContact && asked++ == 0 ? const [] : null;
      await t.b.app.removeRadio(t.b.app.radios.last);
      await pumpEventQueue();
      expect(asked, 1);
      // Bo is on the way, and Ada comes before Bo in the list.
      final marking = t.b.app.setFavourite(adaId, on: true);
      await pumpEventQueue();
      t.b.link.fromRadio([0]);
      await marking;
      await t.b.settle();
      expect((t.b.app.isFavourite(adaId), t.b.app.isFavourite(boId), toldOf(t.b, 1), toldOf(t.b, 9)), (true, true, true, true));
    });

    test('a radio that refused them all is given them with the next mark, not first at its next start', () async {
      final t = await two(mine: marked({1: 0, 9: 0}), theirs: marked({1: 0, 9: 0}));
      t.b.radio.before = (f) => f[0] == cmdAddUpdateContact ? const [[1, 6]] : null;
      await t.b.app.setFavourite(boId, on: true);
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.settle();
      t.b.radio.before = null;
      t.b.link.sent.clear();
      await t.b.app.setFavourite(adaId, on: true);
      await t.b.settle();
      expect((toldOf(t.b, 1), toldOf(t.b, 9)), (true, true));
    });

    test('a mark on somebody already passed, saved first when the radio has all the others, reaches it too', () async {
      final store = FullPhone();
      final t = await two(mine: marked({1: 0, 9: 0}), theirs: marked({1: 0, 9: 0}), store: store);
      t.b.radio.before = (f) => f[0] == cmdAddUpdateContact ? const [[1, 6]] : null;
      await t.b.app.setFavourite(boId, on: true);
      await t.b.pass(const Duration(seconds: 30));
      var asked = 0;
      t.b.radio.before = (f) => f[0] == cmdAddUpdateContact && asked++ == 0 ? const [] : null;
      await t.b.app.removeRadio(t.b.app.radios.last);
      await pumpEventQueue();
      store.gate = Completer<void>();
      final marking = t.b.app.setFavourite(adaId, on: true);
      t.b.link.fromRadio([0]);
      await pumpEventQueue();
      store.gate!.complete();
      await marking;
      await t.b.settle();
      expect((toldOf(t.b, 1), toldOf(t.b, 9)), (true, true));
    });

    test('and a radio that is added again: the phone\'s marks count again, and stay', () async {
      final t = await two(mine: marked({1: 0x01}), theirs: marked({1: 0x01}));
      await t.b.app.removeRadio(t.b.app.radios.last);
      await t.b.settle();
      expect(await met(t.b), isNull);
      await second(t.b, like: marked({1: 0x01}));
      await t.b.settle();
      expect(await met(t.b), 2);
      await back(t);
      expect(await met(t.b), 2);
    });

    test('and not while others are only not added yet, as right after the app started', () async {
      final t = await two(mine: marked({1: 0x01}), theirs: marked({1: 0x01}));
      final again = await bench(store: t.b.store, radio: t.b.radio);
      expect(await met(again), 2);
      again.app.onlyOneLeft();
      await again.settle();
      expect(await met(again), isNull);
    });
  });

  group('the order', () {
    String names(AppState app) => [for (final radio in app.radios) '<${radio.name}>'].join();

    test('counts at once, both ways, and touches no link', () async {
      final t = await two();
      final [first, other] = t.b.app.radios;
      await t.b.pass(const Duration(seconds: 10));
      t.b.app.orderRadios([other, first]);
      expect((t.b.app.radioInUse, names(t.b.app)), (other, '<${other.name}><${first.name}>'));
      t.b.app.orderRadios([first, other]);
      expect(t.b.app.radioInUse, first);
      await t.b.settle();
      expect((t.log.join(', '), t.b.app.link), ('', t.first), reason: 'nothing opened or closed');
    });

    test('is what the next change goes by', () async {
      final t = await two();
      final [first, other] = t.b.app.radios;
      await t.b.pass(const Duration(seconds: 10));
      t.b.app.orderRadios([other, first]);
      t.other.drop();
      await t.b.settle();
      expect(t.b.app.radioInUse, first);
      await t.other.open();
      await t.b.settle();
      await t.b.pass(const Duration(seconds: 10));
      expect(t.b.app.radioInUse, other, reason: 'back in the first place');
    });

    test('one that is moved up while it is away takes over when it is back', () async {
      final t = await two();
      final [first, other] = t.b.app.radios;
      t.other.drop();
      await t.b.settle();
      t.b.app.orderRadios([other, first]);
      expect(t.b.app.radioInUse, first);
      await t.other.open();
      await t.b.settle();
      await t.b.pass(const Duration(seconds: 10));
      expect(t.b.app.radioInUse, other);
    });

    test('has every radio once', () async {
      final t = await two();
      final [first, other] = t.b.app.radios;
      for (final wrong in [[first], [first, first], [first, other, first], <RadioParts>[]]) {
        expect(() => t.b.app.orderRadios(wrong), throwsArgumentError);
      }
      expect(t.b.app.radios, [first, other]);
    });
  });

  group('connecting one', () {
    test('leaves alone another that waits for the person', () async {
      final t = await two();
      final (third, _) = await second(t.b, on: LoggedLink('third', t.log), open: false);
      await t.b.app.disconnect();
      t.other.refuseOpen = LinkFault.pairingRefused;
      await t.b.app.connect();
      await t.b.settle();
      t.log.clear();
      expect(await t.b.app.connect(radio: t.b.app.radios.last), isTrue);
      expect((t.log.join(', '), third.state), ('third opens', LinkState.connected));
    });

    test('answers about that one, and says what went wrong with it', () async {
      final t = await two();
      t.other.drop();
      await t.b.settle();
      t.other.refuseOpen = LinkFault.outOfRange;
      await expectLater(t.b.app.connect(radio: t.b.app.radios.last), throwsA(isA<LinkException>()));
      t.other.refuseOpen = null;
      t.radio.silent = true;
      final answer = t.b.app.connect(radio: t.b.app.radios.last);
      await pumpEventQueue();
      await t.b.pass(const Duration(seconds: 10));
      expect((await answer, t.first.state), (false, LinkState.connected));
    });

    test('by itself is tried until it is there, and not when it is there or is no radio of the app\'s', () async {
      final t = await two();
      final other = t.b.app.radios.last;
      t.b.app.reconnect(other);
      expect(t.log, isEmpty, reason: 'it is there');
      t.other.refuseOpen = LinkFault.pairingRefused;
      t.other.drop();
      await t.b.settle();
      t.log.clear();
      t.b.app.reconnect(other);
      await t.b.pass(const Duration(minutes: 1));
      expect(t.log, ['second opens'], reason: 'it waits for the person');
      t.other.refuseOpen = LinkFault.outOfRange;
      t.b.app.reconnect(other);
      await t.b.settle();
      t.other.refuseOpen = null;
      await t.b.pass(const Duration(seconds: 1));
      expect((t.log.length, t.other.state, t.first.state), (3, LinkState.connected, LinkState.connected));
      await t.b.app.removeRadio(other);
      t.log.clear();
      t.b.app.reconnect(other);
      expect(t.log, isEmpty);
    });
  });

  group('the tries from outside the app', () {
    test('go on with the next radio when the first is let go of', () async {
      final t = await two();
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      t.other
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await t.b.settle();
      t.log.clear();
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      expect((t.log.join(', '), starter.trying), ('second opens, first closes', true));
      t.other.refuseOpen = null;
      await t.b.pass(const Duration(seconds: 1));
      expect((t.other.state, starter.trying), (LinkState.connected, false));
      t.other.drop();
      await t.b.settle();
      expect(t.other.state, LinkState.connected, reason: 'a drop of the new one is heard');
      starter.stop();
    });

    test('do not ask the person again about one that waits for them, but "Connect" does', () async {
      final t = await two();
      await t.b.app.disconnect();
      t.other.refuseOpen = LinkFault.pairingRefused;
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      await t.b.settle();
      t.log.clear();
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.pass(const Duration(minutes: 1));
      expect((t.log.join(', '), t.b.app.firstNeedsPerson), ('first closes', true));
      t.other.refuseOpen = null;
      starter.start();
      await t.b.settle();
      expect((t.other.state, t.b.app.firstNeedsPerson), (LinkState.connected, false));
      starter.stop();
    });

    /// Every wait of the schedule gives one try: neither two sets of tries nor none.
    Future<void> oneTryEach(({Bench b, LoggedLink first, LoggedLink other, Radio radio, List<String> log}) t, {String of = 'second'}) async {
      for (final wait in [1, 2, 5, 10, 30, 30]) {
        t.log.clear();
        await t.b.pass(Duration(seconds: wait));
        expect(t.log.join(', '), '$of opens', reason: 'after $wait s');
      }
    }

    for (final late in [false, true]) {
      test('go on when a try for the next one was under way${late ? ' and ends before the old one is closed' : ''}', () async {
        final t = await two(on: (log) => SlowOpening('second', log));
        final slow = (t.other as SlowOpening)
          ..reconnectsItself = true
          ..opening = Completer<void>();
        final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
        slow.drop();
        t.b.app.reconnect(t.b.app.radios.last);
        await pumpEventQueue();
        expect(slow.state, LinkState.connecting);
        if (late) t.first.closing = Completer<void>();
        final removing = t.b.app.removeRadio(t.b.app.radios.first);
        await pumpEventQueue();
        // This try ends, and the next is slow too, until the old radio is closed.
        final under = slow.opening!;
        slow.opening = Completer<void>();
        under.complete();
        await pumpEventQueue();
        t.first.closing?.complete();
        await removing;
        await pumpEventQueue();
        slow.opening!.complete();
        await pumpEventQueue();
        slow
          ..opening = null
          ..refuseOpen = LinkFault.outOfRange;
        expect(starter.trying, isTrue, reason: 'they are made from here now');
        await oneTryEach(t);
        starter.stop();
      });
    }

    /// The slow radio is the only one left, and [StartConnect]'s own try for it is under way.
    Future<(({Bench b, LoggedLink first, LoggedLink other, Radio radio, List<String> log}), SlowOpening, StartConnect)> tryingSlowly() async {
      final t = await two(on: (log) => SlowOpening('second', log)..reconnectsItself = true);
      final slow = t.other as SlowOpening;
      await t.b.app.removeRadio(t.b.app.radios.first);
      slow
        ..drop()
        ..opening = Completer<void>();
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      await pumpEventQueue();
      expect((slow.state, starter.trying), (LinkState.connecting, true));
      return (t, slow, starter);
    }

    for (final (how, ends) in [('and started again while a try is under way', false), ('and started again after a try ended', true)]) {
      test('go on when they are stopped $how', () async {
        final (t, slow, starter) = await tryingSlowly();
        starter.stop();
        expect(starter.trying, isFalse);
        void end() {
          slow.opening!.complete();
          slow
            ..opening = null
            ..refuseOpen = LinkFault.outOfRange;
        }

        if (ends) {
          end();
          await pumpEventQueue();
          t.log.clear();
          await t.b.pass(const Duration(minutes: 1));
          expect(t.log, isEmpty, reason: 'stopped is stopped');
          starter.start();
        } else {
          starter.start();
          expect(starter.trying, isTrue);
          end();
        }
        await pumpEventQueue();
        await oneTryEach(t);
        starter.stop();
      });
    }

    test('begin anew with "Connect", also when the try from before "Disconnect" has not ended', () async {
      final (t, slow, starter) = await tryingSlowly();
      final before = slow.opening!;
      await t.b.app.disconnect();
      slow.opening = null;
      t.log.clear();
      starter.start();
      await t.b.settle();
      expect((t.log.join(', '), slow.state, t.b.app.heldByYou), ('second opens', LinkState.connected, false));
      starter.stop();
      before.complete();
    });

    test('go on when the radio goes again before it has answered', () async {
      final t = await two();
      await t.b.app.removeRadio(t.b.app.radios.first);
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      t.radio.before = (f) => f[0] == cmdDeviceQuery ? const [] : null;
      t.other.drop();
      await pumpEventQueue();
      expect((t.other.state, starter.trying), (LinkState.connected, true), reason: 'opened again, and not answered');
      t.other
        ..refuseOpen = LinkFault.radioGone
        ..drop();
      await t.b.settle();
      expect(starter.trying, isTrue);
      await oneTryEach(t);
      starter.stop();
    });

    test('of an old one behind the same link leave the new one alone', () async {
      final (t, slow, starter) = await tryingSlowly();
      final before = slow.opening!;
      slow
        ..opening = null
        ..setState(LinkState.connected);
      await t.b.settle();
      t.log.clear();
      before.complete();
      // Its end is told as a fault, while the link is open for the radio that came after.
      slow.keepsState = true;
      await pumpEventQueue();
      await t.b.pass(const Duration(minutes: 1));
      expect((t.log.join(', '), slow.state), ('', LinkState.connected));
      starter.stop();
    });

    test('leave alone a link that somebody else opened while they waited', () async {
      final t = await two();
      await t.b.app.removeRadio(t.b.app.radios.first);
      t.other
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      await t.b.settle();
      t.other.refuseOpen = null;
      await t.other.open();
      await t.b.settle();
      t.log.clear();
      final starts = count(t.other, cmdAppStart);
      await t.b.pass(const Duration(minutes: 1));
      expect((t.log.join(', '), count(t.other, cmdAppStart) - starts, starter.trying), ('', 0, false));
      starter.stop();
    });

    test('begin anew with "Connect" once, whenever the try from before "Disconnect" ends', () async {
      final (t, slow, starter) = await tryingSlowly();
      final before = slow.opening!;
      await t.b.app.disconnect();
      slow
        ..opening = null
        ..refuseOpen = LinkFault.outOfRange;
      starter.start();
      await t.b.settle();
      before.complete();
      await t.b.settle();
      await oneTryEach(t);
      starter.stop();
    });

    test('begin for the next radio when the first is let go of while they are stopped, in the middle of a try', () async {
      final (t, slow, starter) = await tryingSlowly();
      final third = LoggedLink('third', t.log);
      await second(t.b, on: third);
      third
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await t.b.settle();
      // As "Use another radio" does.
      starter.stop();
      await t.b.app.removeRadio(t.b.app.radios.first);
      t.log.clear();
      starter.start();
      await t.b.settle();
      expect(t.log.join(', '), 'third opens');
      slow.opening!.complete();
      await oneTryEach(t, of: 'third');
      starter.stop();
    });

    test('for one that is let go of give way at once to those for the next, which is away', () async {
      final (t, slow, starter) = await tryingSlowly();
      final third = LoggedLink('third', t.log);
      await second(t.b, on: third);
      third
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await t.b.settle();
      t.log.clear();
      final removing = t.b.app.removeRadio(t.b.app.radios.first);
      await pumpEventQueue();
      expect((t.log.contains('third opens'), starter.trying), (true, true));
      slow.opening!.complete();
      await removing;
      await oneTryEach(t, of: 'third');
      starter.stop();
    });

    test('for one that is let go of end with it', () async {
      final (t, slow, starter) = await tryingSlowly();
      final third = LoggedLink('third', t.log);
      await second(t.b, on: third);
      final removing = t.b.app.removeRadio(t.b.app.radios.first);
      await pumpEventQueue();
      slow.opening!.complete();
      await removing;
      t.log.clear();
      await t.b.pass(const Duration(minutes: 1));
      expect((t.log.join(', '), starter.trying), ('', false));
      starter.stop();
    });

    test('go on when the next one is to be tried twice at the same moment', () async {
      final t = await two(on: (log) => SlowOpening('second', log));
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      final slow = (t.other as SlowOpening)
        ..drop()
        ..opening = Completer<void>();
      await t.b.settle();
      final removing = t.b.app.removeRadio(t.b.app.radios.first);
      t.b.app.reconnect(t.b.app.radios.single);
      await removing;
      expect(slow.state, LinkState.connecting);
      slow.opening!.complete();
      await pumpEventQueue();
      slow
        ..opening = null
        ..refuseOpen = LinkFault.outOfRange;
      await oneTryEach(t);
      starter.stop();
    });

    test('do not begin while the owner has disconnected', () async {
      final t = await two();
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      await t.b.app.disconnect();
      t.log.clear();
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.pass(const Duration(minutes: 1));
      expect((t.log.join(', '), t.b.app.heldByYou), ('first closes', true));
      starter.stop();
    });

    test('do not ask a third one again that waits for the person', () async {
      final t = await two();
      final third = LoggedLink('third', t.log);
      await second(t.b, on: third);
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      third
        ..refuseOpen = LinkFault.pairingRefused
        ..drop();
      await t.b.settle();
      t.b.app.reconnect(t.b.app.radios.last);
      t.other.drop();
      await t.b.settle();
      t.log.clear();
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      expect(t.log.join(', '), isNot(contains('third')));
      expect(t.other.state, LinkState.connected);
      starter.stop();
    });

    test('are the only ones: the app\'s own for that radio end', () async {
      final t = await two();
      await t.b.app.disconnect();
      t.other.refuseOpen = LinkFault.outOfRange;
      final starter = StartConnect(t.b.app, timer: t.b.timers.call)..start();
      await t.b.settle();
      await t.b.pass(const Duration(seconds: 1));
      await t.b.app.removeRadio(t.b.app.radios.first);
      await t.b.settle();
      t.log.clear();
      for (final wait in [1, 2, 5, 10, 30]) {
        await t.b.pass(Duration(seconds: wait));
        expect(t.log, ['second opens'], reason: 'one try after $wait s');
        t.log.clear();
      }
      starter.stop();
      await t.b.pass(const Duration(minutes: 1));
      expect(t.log, isEmpty);
    });
  });

  test('a command to a repeater that was cut off by the change of radio: that radio was out of reach', () async {
    final t = await two();
    final repeater = t.b.app.contacts.contacts.first;
    final RepeaterControl asked = t.b.app.remote;
    t.b.radio.before = (f) => f[0] == cmdSendDirect ? [sentFrame(code: 7, wait: 20000)] : null;
    final answer = asked.command(repeater, 'ver');
    await pumpEventQueue();
    t.first.drop();
    expect(await answer, isNull);
    await t.b.settle();
    expect((identical(t.b.app.remote, asked), t.b.app.remote.outOfReach, asked.outOfReach), (false, false, true));
  });
}
