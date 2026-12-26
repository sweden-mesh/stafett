import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/heard_packet.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/radio/radio_session.dart';

import 'support.dart';

Uint8List bytes(List<int> b) => Uint8List.fromList(b);

const seconds = Duration(seconds: 1);
const cmdSetScope = 54;
final sendTime = u32(phoneTime.millisecondsSinceEpoch ~/ 1000);
final secret = List<int>.generate(16, (i) => 0xC0 + i);
final channelHash = sha256.convert(secret).bytes[0];
final slot = ChannelSlot.parse(bytes(channelFrame(2, '#prat', secret: secret)));
final ada = Contact.parse(bytes(contactFrame(seed: 1, name: 'Ada')));

/// A repeat of the channel message "hej" from the radio named Räven: hash, MAC, one block of 16.
List<int> channelRepeat({int? hash, int length = 19, int route = 1, List<int> path = const [0x4C], int type = 5}) =>
    heardFrame(route: route, type: type, path: path, payload: [hash ?? channelHash, ...List.filled(length - 1, 0x77)]);

/// A repeat of the direct message "hej" to Ada: her hash, ours, MAC, one block of 16.
List<int> directRepeat({int dest = 1, int src = 0xA0, int length = 20, int type = 2}) =>
    heardFrame(type: type, payload: [dest, src, ...List.filled(length - 2, 0x66)]);

class Bench {
  Bench(this.link, this.session, this.timers, this.outbox);

  final ScriptedLink link;
  final RadioSession session;
  final FakeTimers timers;
  final Outbox outbox;
  final List<OutgoingMessage> updates = [];
  final List<FloodOutcome> outcomes = [];
  final List<HeardPacket> relays = [];

  List<DeliveryState> get states => updates.map((u) => u.state).toList();

  /// The frames sent after the three of the start.
  List<Uint8List> get sent => link.sent.skip(3).toList();
  List<int> get sentCodes => sent.map((f) => f[0]).toList();

  Future<void> pass(Duration span) async {
    timers.elapse(span);
    await pumpEventQueue();
  }

  Future<void> hear(List<int> frame) async {
    link.fromRadio(frame);
    await pumpEventQueue();
  }
}

/// A started session with fake timers. [answer] gives the radio's answers to what the outbox sends.
Future<Bench> bench(Iterable<List<int>> Function(Uint8List frame) answer) async {
  final timers = FakeTimers();
  final link = ScriptedLink()..onSend = radio();
  await link.open();
  final session = RadioSession(link, now: () => phoneTime, newTimer: timers.call);
  await session.start();
  link.onSend = answer;
  final b = Bench(link, session, timers, Outbox(session));
  b.outbox.updates.listen(b.updates.add);
  b.outbox.floodOutcomes.listen(b.outcomes.add);
  b.outbox.relaysHeard.listen(b.relays.add);
  return b;
}

Iterable<List<int>> okToAll(Uint8List frame) => [ok];

/// A link whose writes never end while [hangs] is true.
class _HangingLink extends ScriptedLink {
  bool hangs = false;

  @override
  Future<void> send(Uint8List frame) => hangs ? Completer<void>().future : super.send(frame);
}

void main() {
  group('after a timeout', () {
    Future<(ScriptedLink, RadioSession, FakeTimers)> timedOut() async {
      final timers = FakeTimers();
      final link = ScriptedLink()..onSend = radio();
      await link.open();
      final session = RadioSession(link, now: () => phoneTime, newTimer: timers.call, settle: seconds * 2);
      await session.start();
      link.onSend = (_) => const [];
      final lost = expectLater(session.request(bytes([20]), expect: {12}), throwsA(isA<RadioTimeout>()));
      await pumpEventQueue();
      timers.elapse(seconds * 5);
      await lost;
      return (link, session, timers);
    }

    test('the late answer is dropped and not taken by the next request for the same code', () async {
      final (link, session, timers) = await timedOut();
      final next = session.request(bytes([21]), expect: {12});
      await pumpEventQueue();
      expect(link.sent.last, [20], reason: 'the next command is held back');
      link.fromRadio([12, 0xAA]);
      await pumpEventQueue();
      timers.elapse(seconds * 2);
      await pumpEventQueue();
      expect(link.sent.last, [21]);
      link.fromRadio([12, 0xBB]);
      expect(await next, [12, 0xBB]);
    });

    test('the next command waits until the radio was quiet for the whole settle time, counted from its last frame', () async {
      final (link, session, timers) = await timedOut();
      final next = session.request(bytes([21]), expect: {12});
      await pumpEventQueue();
      timers.elapse(seconds * 1);
      link.fromRadio([12, 0xAA]);
      await pumpEventQueue();
      timers.elapse(const Duration(milliseconds: 1999));
      await pumpEventQueue();
      expect(link.sent.last, [20], reason: '2999 ms after the timeout, but only 1999 after the late frame');
      timers.elapse(const Duration(milliseconds: 1));
      await pumpEventQueue();
      expect(link.sent.last, [21]);
      link.fromRadio([12, 1]);
      await next;
    });

    test('a push in the settle time does not make the wait longer, and still comes out on pushes', () async {
      final (link, session, timers) = await timedOut();
      final pushes = <List<int>>[];
      session.pushes.listen(pushes.add);
      final next = session.request(bytes([21]), expect: {12});
      await pumpEventQueue();
      timers.elapse(seconds * 1);
      link.fromRadio([0x88, 1]);
      await pumpEventQueue();
      timers.elapse(seconds * 1);
      await pumpEventQueue();
      expect(link.sent.last, [21]);
      expect(pushes, [[0x88, 1]]);
      link.fromRadio([12, 1]);
      await next;
    });

    test('the wait is made once: the request after the next one goes out at once', () async {
      final (link, session, timers) = await timedOut();
      link.onSend = (_) => [[12]];
      final next = session.request(bytes([21]), expect: {12});
      await pumpEventQueue();
      timers.elapse(seconds * 2);
      await next;
      await session.request(bytes([22]), expect: {12});
      expect(link.sent.last, [22]);
    });

    test('the settle time is the timeout when nothing else is said', () {
      final session = RadioSession(ScriptedLink(), now: () => phoneTime, timeout: seconds * 7);
      expect(session.settle, seconds * 7);
    });
  });

  test('a request that was answered in time does not hold the next one back', () async {
    final b = await bench((_) => [[12]]);
    await b.session.request(bytes([20]), expect: {12});
    await b.session.request(bytes([21]), expect: {12});
    expect(b.sentCodes, [20, 21]);
  });

  group('a heard packet', () {
    test('gives signal, route, type, hops and payload from their places', () {
      final p = HeardPacket.tryParse(bytes(heardFrame(snr: 0xF6, rssi: 0xA6, route: 1, type: 5, path: [1, 2], payload: [9, 8, 7])))!;
      expect(p.snr, -2.5);
      expect(p.rssi, -90);
      expect(p.routeType, 1);
      expect(p.payloadType, 5);
      expect(p.pathLength, 2);
      expect(p.hops, 2);
      expect(p.payload, [9, 8, 7]);
      expect(p.isFlood, isTrue);
      expect(p.isRelayed, isTrue);
      expect(() => p.payload[0] = 0, throwsUnsupportedError);
    });

    test('with transport codes has its path four bytes later', () {
      final scoped = HeardPacket.tryParse(bytes(heardFrame(route: 0, type: 2, path: [5], payload: [9, 8])))!;
      expect(scoped.isFlood, isTrue);
      expect(scoped.payloadType, 2);
      expect(scoped.hops, 1);
      expect(scoped.payload, [9, 8]);
      final direct = HeardPacket.tryParse(bytes(heardFrame(route: 3, path: [5], payload: [9])))!;
      expect(direct.isFlood, isFalse);
      expect(direct.payload, [9]);
    });

    test('with two bytes per hop has hops from the low six bits and twice the path bytes', () {
      final p = HeardPacket.tryParse(bytes(heardFrame(pathLength: 0x42, path: [1, 2, 3, 4], payload: [9])))!;
      expect(p.hops, 2);
      expect(p.payload, [9]);
    });

    test('is relayed only when it is a flood with at least one hop', () {
      bool relayed(int route, List<int> path) => HeardPacket.tryParse(bytes(heardFrame(route: route, path: path, payload: [9])))!.isRelayed;
      expect(relayed(1, [7]), isTrue);
      expect(relayed(0, [7]), isTrue);
      expect(relayed(1, []), isFalse, reason: 'heard from its sender, no repeater between');
      expect(relayed(2, [7]), isFalse, reason: 'a direct route');
      expect(relayed(3, [7]), isFalse);
    });

    test('that is cut short, has no payload, or is not a heard packet is not read', () {
      final whole = heardFrame(path: [1, 2], payload: [9]);
      expect(HeardPacket.tryParse(bytes(whole)), isNotNull);
      for (var length = 0; length < whole.length; length++) {
        expect(HeardPacket.tryParse(bytes(whole.sublist(0, length))), isNull, reason: '$length bytes');
      }
      final scoped = heardFrame(route: 0, path: [], payload: [9]);
      expect(HeardPacket.tryParse(bytes(scoped)), isNotNull);
      expect(HeardPacket.tryParse(bytes(scoped.sublist(0, 9))), isNull);
      expect(HeardPacket.tryParse(bytes([0x87, ...whole.skip(1)])), isNull);
      expect(HeardPacket.tryParse(bytes(heardFrame(pathLength: 0xC1, path: [1, 2, 3, 4], payload: [9]))), isNull, reason: 'four bytes per hop is not a path');
      expect(HeardPacket.tryParse(bytes(heardFrame(pathLength: 0x61, path: List.filled(66, 1), payload: [9]))), isNull, reason: 'over 64 path bytes');
      expect(HeardPacket.tryParse(bytes(heardFrame(pathLength: 0x60, path: List.filled(64, 1), payload: [9]))), isNotNull);
    });
  });

  test('a channel slot gives the hash byte its packets carry: the first byte of the SHA-256 of its secret', () {
    expect(slot.hash, channelHash);
    expect(slot.toString(), 'ChannelSlot(2, #prat)');
  });

  group('a channel message', () {
    test('goes out as command 3 with the slot, the session\'s time and the text, and is sent when the radio says OK', () async {
      final b = await bench((_) => const []);
      final id = b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      expect(b.sent.single, [cmdSendChannel, 0, 2, ...sendTime, ...utf8.encode('hej'), 0]);
      expect(b.states, [DeliveryState.sending]);
      expect(b.updates.single.id, id);
      expect(b.updates.single.channelIndex, 2);
      expect(b.updates.single.isChannel, isTrue);
      expect(b.updates.single.text, 'hej');
      expect(b.updates.single.senderTime, phoneTime.millisecondsSinceEpoch ~/ 1000);
      expect(b.updates.single.attempts, 0);
      await b.hear(ok);
      expect(b.states, [DeliveryState.sending, DeliveryState.sent]);
      expect(b.updates.last.attempts, 1);
    });

    test('is repeated when a repeater is heard sending it on, and its outcome comes when the 15 seconds are up, not before', () async {
      final b = await bench(okToAll);
      final id = b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 3);
      await b.hear(channelRepeat());
      expect(b.states.last, DeliveryState.repeated);
      await b.hear(channelRepeat(path: [0x3B, 0xD7]));
      expect(b.states.length, 3, reason: 'a second repeat changes nothing');
      await b.pass(const Duration(milliseconds: 11999));
      expect(b.outcomes, isEmpty);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.outcomes.single.messageId, id);
      expect(b.outcomes.single.attempt, 1);
      expect(b.outcomes.single.repeated, isTrue);
      await b.pass(seconds * 60);
      expect(b.sentCodes, [cmdSendChannel], reason: 'a repeated message is not sent again');
      expect(b.outcomes.length, 1);
      expect(b.states.last, DeliveryState.repeated);
    });

    test('that nobody repeats is sent once more, the same frame, when the 15 seconds are up', () async {
      final b = await bench(okToAll);
      final id = b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(const Duration(milliseconds: 14999));
      expect(b.sent.length, 1);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.outcomes.single.repeated, isFalse);
      expect(b.sent.length, 2);
      expect(b.sent[1], b.sent[0], reason: 'the same time and text: the mesh knows it for the same message');
      expect(b.updates.last.state, DeliveryState.sent);
      expect(b.updates.last.attempts, 2);
      await b.pass(seconds * 2);
      await b.hear(channelRepeat());
      expect(b.states.last, DeliveryState.repeated);
      await b.pass(seconds * 13);
      expect(b.outcomes.map((o) => (o.messageId, o.attempt, o.repeated)), [(id, 1, false), (id, 2, true)]);
    });

    test('that nobody repeats twice is not confirmed, and is never sent a third time', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.pass(const Duration(milliseconds: 14999));
      expect(b.states.last, DeliveryState.sent);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.states, [DeliveryState.sending, DeliveryState.sent, DeliveryState.sent, DeliveryState.notConfirmed]);
      expect(b.outcomes.map((o) => (o.attempt, o.repeated)), [(1, false), (2, false)]);
      await b.hear(channelRepeat());
      await b.pass(seconds * 600);
      expect(b.sentCodes, [cmdSendChannel, cmdSendChannel]);
      expect(b.states.last, DeliveryState.notConfirmed, reason: 'a repeat after the window is not counted');
      expect(b.outcomes.length, 2);
      expect(b.timers.pending, 0);
    });

    test('answered with no hops while its window is open was heard nearby: still sent once more, and never given up', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'Ping');
      await pumpEventQueue();
      b.outbox.heardNearby(slot.index);
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.pass(seconds * 15);
      expect(b.sentCodes, [cmdSendChannel, cmdSendChannel]);
      expect(b.states, [DeliveryState.sending, DeliveryState.sent, DeliveryState.heardNearby]);
      expect(b.outcomes.map((o) => (o.repeated, o.nearby)), [(false, true), (false, true)]);
    });

    test('heard nearby, then a repeat: passed on', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      b.outbox.heardNearby(slot.index);
      await b.hear(channelRepeat());
      await b.pass(seconds * 15);
      await b.pass(seconds * 15);
      expect(b.states.last, DeliveryState.repeated);
      expect(b.sentCodes, [cmdSendChannel], reason: 'it got out: nothing more to send');
    });

    test('an answer before the send, after the last window, or in another channel says nothing about it', () async {
      final b = await bench(okToAll);
      b.outbox.heardNearby(slot.index);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      b.outbox.heardNearby(slot.index + 1);
      await b.pass(seconds * 15);
      await b.pass(seconds * 15);
      expect(b.states.last, DeliveryState.notConfirmed);
      b.outbox.heardNearby(slot.index);
      await pumpEventQueue();
      expect(b.states.last, DeliveryState.notConfirmed);
    });

    // The window is 15 s and is open to its last millisecond. The two tests below stand on each side of that edge.
    test('answered in the last millisecond of the second window is heard nearby, and only the second flood says so', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.pass(const Duration(milliseconds: 14999));
      b.outbox.heardNearby(slot.index);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.states.last, DeliveryState.heardNearby);
      expect(b.outcomes.map((o) => (o.attempt, o.nearby)), [(1, false), (2, true)]);
    });

    test('answered when the second window has just closed is not confirmed', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.pass(seconds * 15);
      b.outbox.heardNearby(slot.index);
      await pumpEventQueue();
      expect(b.states.last, DeliveryState.notConfirmed);
      expect(b.outcomes.map((o) => o.nearby), [false, false]);
    });

    test('two at once: an answer nearby is for the one still waiting, not for one a relay has passed on', () async {
      final b = await bench(okToAll);
      final passedOn = b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.hear(channelRepeat());
      final waiting = b.outbox.sendChannel(slot, 'hej igen, lite längre');
      await pumpEventQueue();
      b.outbox.heardNearby(slot.index);
      b.outbox.heardNearby(slot.index); // a second answer says nothing new
      await pumpEventQueue();
      DeliveryState last(int id) => b.updates.lastWhere((u) => u.id == id).state;
      expect(last(passedOn), DeliveryState.repeated);
      expect(last(waiting), DeliveryState.heardNearby);
      expect(b.states.where((s) => s == DeliveryState.heardNearby).length, 1);
    });

    test('is sent to the slot its channel has at each send, and heard nearby only there', () async {
      final b = await bench(okToAll);
      b.outbox.atSlot = (_, send) => send(slot.index + 1);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      expect(b.sent.single[2], slot.index + 1);
      b.outbox.heardNearby(slot.index);
      await pumpEventQueue();
      expect(b.states.last, DeliveryState.sent, reason: 'another channel has that slot now');
      b.outbox.heardNearby(slot.index + 1);
      await pumpEventQueue();
      expect(b.states.last, DeliveryState.heardNearby);
    });

    test('is not sent when another radio came while its scope was set: the slot was found on the one before', () async {
      final link = _HangingLink()..onSend = radio();
      await link.open();
      final session = sessionOn(link);
      await session.start();
      final outbox = Outbox(session)..channelScope = (_) => const SendScope.region('se');
      final states = <DeliveryState>[];
      outbox.updates.listen((message) => states.add(message.state));
      link.hangs = true;
      outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      link
        ..hangs = false
        ..drop();
      await link.open();
      await session.start();
      link
        ..sent.clear()
        ..onSend = okToAll;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(states, [DeliveryState.sending, DeliveryState.failed]);
      expect(link.sent, isEmpty);
    });

    test('whose turn comes after another radio took over is not sent through that one', () async {
      final b = await bench(okToAll);
      b.outbox.atSlot = (_, send) async {
        b.link.drop();
        b.link.onSend = radio({cmdAppStart: [selfInfoFrame()..[4] = 0xB0]});
        await b.link.open();
        await b.session.start();
        b.link
          ..sent.clear()
          ..onSend = okToAll;
        await send(slot.index);
      };
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      expect(b.states, [DeliveryState.sending, DeliveryState.failed]);
      expect(b.link.sent, isEmpty);
    });

    test('to a person who is given to the radio first is not sent when another radio took over meanwhile', () async {
      final b = await bench(okToAll);
      b.outbox.holds = (_) async {
        b.link.drop();
        b.link.onSend = radio({cmdAppStart: [selfInfoFrame()..[4] = 0xB0]});
        await b.link.open();
        await b.session.start();
        b.link
          ..sent.clear()
          ..onSend = okToAll;
      };
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      expect(b.states, [DeliveryState.sending, DeliveryState.failed]);
      expect(b.link.sent, isEmpty);
    });

    test('whose channel the radio no longer has is not sent: the first send has failed, a retry is not confirmed', () async {
      final b = await bench(okToAll);
      int? now;
      b.outbox.atSlot = (_, send) => send(now);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      expect(b.states, [DeliveryState.sending, DeliveryState.failed]);
      now = slot.index;
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      now = null;
      await b.pass(const Duration(seconds: 15));
      expect(b.states.last, DeliveryState.notConfirmed);
      await b.pass(const Duration(seconds: 15));
      expect(b.sent, hasLength(1));
      expect(b.outcomes, hasLength(1));
    });

    test('a message to one person is never heard nearby: its own answer is what counts', () async {
      final b = await bench((_) => [sentFrame(flood: true)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      b.outbox.heardNearby(slot.index);
      await pumpEventQueue();
      expect(b.states.last, DeliveryState.sent, reason: 'it is waiting for that answer, so the test means something');
    });

    test('whose retry the radio refuses stays heard nearby', () async {
      var sends = 0;
      final b = await bench((f) => f[0] == cmdSendChannel && ++sends == 2 ? [[1, 2]] : [ok]);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      b.outbox.heardNearby(slot.index);
      await b.pass(seconds * 15);
      await b.pass(seconds * 15);
      expect(b.states.last, DeliveryState.heardNearby);
    });

    test('is not taken as repeated by a packet that is not its repeat', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.hear(channelRepeat(hash: channelHash ^ 1));
      await b.hear(channelRepeat(length: 35));
      await b.hear(channelRepeat(length: 18));
      await b.hear(channelRepeat(path: []));
      await b.hear(channelRepeat(route: 2));
      await b.hear(channelRepeat(type: 6));
      await b.hear(channelRepeat(type: 2));
      expect(b.states.last, DeliveryState.sent);
      await b.hear(channelRepeat(route: 0));
      expect(b.states.last, DeliveryState.repeated, reason: 'a flood with transport codes is a flood');
    });

    test('has the length on the air of time, type, "name: text" in blocks of 16, after hash and MAC', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hejs');
      await pumpEventQueue();
      await b.hear(channelRepeat(length: 19));
      expect(b.states.last, DeliveryState.sent, reason: '5 + 6 + 2 + 4 = 17 bytes is two blocks');
      await b.hear(channelRepeat(length: 35));
      expect(b.states.last, DeliveryState.repeated);
    });

    test('that the radio refuses has failed: no outcome, no retry', () async {
      final b = await bench((_) => [[1, 2]]);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      expect(b.states, [DeliveryState.sending, DeliveryState.failed]);
      expect(b.updates.last.attempts, 0);
      await b.pass(seconds * 600);
      expect(b.outcomes, isEmpty);
      expect(b.sent.length, 1);
    });

    test('whose retry the radio refuses is not confirmed, with one outcome for the one flood', () async {
      var asked = 0;
      final b = await bench((_) => asked++ == 0 ? [ok] : [[1, 2]]);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      expect(b.states.last, DeliveryState.notConfirmed);
      expect(b.updates.last.attempts, 1);
      await b.pass(seconds * 600);
      expect(b.outcomes.length, 1);
      expect(b.sent.length, 2);
    });

    test('with no text, or more than the firmware sends whole, is refused and nothing goes out', () async {
      final b = await bench(okToAll);
      expect(() => b.outbox.sendChannel(slot, ''), throwsArgumentError);
      // 160 bytes for "Räven: " (8 bytes) and the text.
      expect(() => b.outbox.sendChannel(slot, 'a' * 153), throwsArgumentError);
      b.outbox.sendChannel(slot, 'a' * 152);
      await pumpEventQueue();
      expect(b.sent.length, 1);
      expect(b.updates.first.id, 1, reason: 'a refused text takes no id');
    });

    test('ids count up from 1, and two messages are followed apart', () async {
      final b = await bench(okToAll);
      final first = b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 10);
      final second = b.outbox.sendChannel(slot, 'hejs');
      await pumpEventQueue();
      expect([first, second], [1, 2]);
      await b.hear(channelRepeat(length: 35));
      expect(b.updates.last.id, 2);
      expect(b.updates.last.state, DeliveryState.repeated);
      await b.pass(seconds * 5);
      expect(b.outcomes.map((o) => (o.messageId, o.repeated)), [(1, false)]);
      await b.pass(seconds * 10);
      expect(b.outcomes.map((o) => (o.messageId, o.attempt, o.repeated)), [(1, 1, false), (2, 1, true)]);
    });
  });

  group('a relayed packet', () {
    test('is said each time one is heard, whoever it is from, and a packet no repeater sent on is not', () async {
      final b = await bench(okToAll);
      await b.hear(heardFrame(type: 4, path: [7], payload: [1, 2, 3]));
      await b.hear(heardFrame(type: 4, path: [], payload: [1, 2, 3]));
      await b.hear(heardFrame(route: 2, type: 2, path: [7], payload: [1, 2, 3]));
      await b.hear([0x88, 1]);
      await b.hear(heardFrame(route: 0, type: 5, path: [7, 8], payload: [4]));
      expect(b.relays.map((p) => (p.payloadType, p.hops)), [(4, 1), (5, 2)]);
      expect(b.sent, isEmpty);
    });
  });

  group('a direct message', () {
    test('goes out as command 2 with attempt 0, the session\'s time, six bytes of the key and the text', () async {
      final b = await bench((_) => const []);
      final id = b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      expect(b.sent.single, [cmdSendDirect, 0, 0, ...sendTime, ...key(1).sublist(0, 6), ...utf8.encode('hej'), 0]);
      expect(b.updates.single.id, id);
      expect(b.updates.single.channelIndex, isNull);
      expect(b.updates.single.isChannel, isFalse);
      await b.hear(sentFrame());
      expect(b.states, [DeliveryState.sending, DeliveryState.sent]);
      expect(b.updates.last.attempts, 1);
    });

    test('is delivered when the radio pushes the confirmation with the code it gave, and is not sent again', () async {
      final b = await bench((_) => [sentFrame(code: 0xDEADBEEF, wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(confirmedFrame(0xDEADBEEE));
      expect(b.states.last, DeliveryState.sent, reason: 'another message\'s code');
      await b.hear([0x82, 0xEF, 0xBE, 0xAD]);
      expect(b.states.last, DeliveryState.sent, reason: 'a confirmation cut short');
      await b.hear(confirmedFrame(0xDEADBEEF));
      expect(b.states.last, DeliveryState.delivered);
      await b.hear(confirmedFrame(0xDEADBEEF));
      expect(b.states.length, 3, reason: 'the same confirmation again changes nothing');
      await b.pass(seconds * 600);
      expect(b.sentCodes, [cmdSendDirect]);
      expect(b.outcomes, isEmpty, reason: 'it went by a direct route: no flood, no outcome');
      expect(b.timers.pending, 0);
    });

    test('that is not confirmed in the radio\'s time has its path forgotten and is sent once more, as attempt 1', () async {
      var sends = 0;
      final b = await bench((f) => f[0] == cmdResetPath ? [ok] : [sends++ == 0 ? sentFrame(code: 1, wait: 4000) : sentFrame(flood: true, code: 2, wait: 9000)]);
      final id = b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(const Duration(milliseconds: 3999));
      expect(b.sent.length, 1);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath, cmdSendDirect]);
      expect(b.sent[1], [cmdResetPath, ...key(1)]);
      expect(b.sent[2], [cmdSendDirect, 0, 1, ...sendTime, ...key(1).sublist(0, 6), ...utf8.encode('hej'), 0]);
      expect(b.updates.last.state, DeliveryState.sent);
      expect(b.updates.last.attempts, 2);
      await b.pass(const Duration(milliseconds: 8999));
      expect(b.states.last, DeliveryState.sent);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.states.last, DeliveryState.notConfirmed);
      await b.pass(seconds * 600);
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath, cmdSendDirect], reason: 'one retry, never two');
      expect(b.outcomes.map((o) => (o.messageId, o.attempt, o.repeated)), [(id, 2, false)], reason: 'only the retry was a flood');
      expect(b.timers.pending, 0);
    });

    test('is delivered by the confirmation of either send, also one that comes after it was given up', () async {
      var sends = 0;
      Iterable<List<int>> answer(Uint8List f) => f[0] == cmdResetPath ? [ok] : [sentFrame(flood: sends > 0, code: ++sends, wait: 4000)];
      final b = await bench(answer);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 4);
      await b.hear(confirmedFrame(1));
      expect(b.states.last, DeliveryState.delivered, reason: 'the first send\'s code, after the retry went out');
      await b.hear(confirmedFrame(2));
      expect(b.states.where((s) => s == DeliveryState.delivered).length, 1, reason: 'delivered is said once');
      await b.pass(seconds * 600);
      expect(b.states.last, DeliveryState.delivered, reason: 'the retry\'s wait does not undo it');
      expect(b.outcomes.single.repeated, isTrue, reason: 'a flood that was confirmed got through');

      sends = 0;
      final c = await bench(answer);
      c.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await c.pass(seconds * 4);
      await c.pass(seconds * 4);
      expect(c.states.last, DeliveryState.notConfirmed);
      await c.hear(confirmedFrame(2));
      expect(c.states.last, DeliveryState.delivered);
    });

    test('that was flooded the first time is sent once more without forgetting a path, with an outcome for each flood', () async {
      final b = await bench((f) => [sentFrame(flood: true, code: 5, wait: 20000)]);
      final id = b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      expect(b.outcomes.map((o) => (o.messageId, o.attempt, o.repeated)), [(id, 1, false)]);
      expect(b.sent.length, 1, reason: 'the retry waits for the radio\'s time, not for the repeat window');
      await b.pass(seconds * 5);
      expect(b.sentCodes, [cmdSendDirect, cmdSendDirect]);
      expect(b.sent[1][2], 1);
      await b.pass(seconds * 15);
      expect(b.outcomes.map((o) => (o.attempt, o.repeated)), [(1, false), (2, false)]);
    });

    test('that was flooded has a repeated outcome when its repeat is heard: receiver\'s hash, ours, and its length', () async {
      final b = await bench((f) => [sentFrame(flood: true, code: 5, wait: 20000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(directRepeat(dest: 2));
      await b.hear(directRepeat(src: 0xA1));
      await b.hear(directRepeat(length: 36));
      await b.hear(directRepeat(type: 5));
      await b.pass(seconds * 15);
      expect(b.outcomes.single.repeated, isFalse);
      expect(b.relays.length, 4);

      final c = await bench((f) => [sentFrame(flood: true, code: 5, wait: 20000)]);
      c.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await c.hear(directRepeat());
      expect(c.states.last, DeliveryState.sent, reason: 'a repeat is not a delivery');
      await c.pass(seconds * 15);
      expect(c.outcomes.single.repeated, isTrue);
    });

    test('that is confirmed while its retry is on the way to the radio stays delivered', () async {
      var sends = 0;
      final b = await bench((f) => f[0] == cmdResetPath ? [ok] : (sends++ == 0 ? [sentFrame(code: 1, wait: 4000)] : const []));
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 4);
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath, cmdSendDirect]);
      await b.hear(confirmedFrame(1));
      await b.hear(sentFrame(flood: true, code: 2, wait: 4000));
      expect(b.states.last, DeliveryState.delivered);
      expect(b.states.where((s) => s == DeliveryState.delivered).length, 1);
      await b.pass(seconds * 15);
      await b.pass(seconds * 600);
      expect(b.states.last, DeliveryState.delivered);
      expect(b.outcomes.single.repeated, isTrue);
      expect(b.timers.pending, 0);
    });

    test('has the length on the air of time, type and text in blocks of 16, after two hashes and MAC', () async {
      final b = await bench((f) => [sentFrame(flood: true, code: 5, wait: 20000)]);
      b.outbox.sendDirect(ada, 'a' * 12);
      await pumpEventQueue();
      await b.hear(directRepeat(length: 20));
      await b.pass(seconds * 15);
      expect(b.outcomes.single.repeated, isFalse, reason: '5 + 12 = 17 bytes is two blocks');
      final c = await bench((f) => [sentFrame(flood: true, code: 5, wait: 20000)]);
      c.outbox.sendDirect(ada, 'a' * 12);
      await pumpEventQueue();
      await c.hear(directRepeat(length: 36));
      await c.pass(seconds * 15);
      expect(c.outcomes.single.repeated, isTrue);
    });

    test('that the radio refuses, or answers with a frame too short, has failed and is not sent again', () async {
      final b = await bench((_) => [[1, 2]]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      expect(b.states, [DeliveryState.sending, DeliveryState.failed]);
      final c = await bench((_) => [sentFrame().sublist(0, 9)]);
      c.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      expect(c.states, [DeliveryState.sending, DeliveryState.failed]);
      await b.pass(seconds * 600);
      await c.pass(seconds * 600);
      expect(b.sent.length, 1);
      expect(c.sent.length, 1);
      expect(c.outcomes, isEmpty);
    });

    test('whose path the radio will not forget is not confirmed, and is not sent again', () async {
      final b = await bench((f) => f[0] == cmdResetPath ? [[1, 2]] : [sentFrame(wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 4);
      expect(b.states.last, DeliveryState.notConfirmed);
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath]);
      await b.pass(seconds * 600);
      expect(b.sent.length, 2);
    });

    test('for which the radio gives no time to wait gets the repeat window', () async {
      final b = await bench((f) => f[0] == cmdResetPath ? [ok] : [sentFrame(wait: 0)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(const Duration(milliseconds: 14999));
      expect(b.sent.length, 1);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.sent.length, 3);
    });

    test('with no text, or more than 156 bytes, is refused and nothing goes out', () async {
      final b = await bench((_) => [sentFrame()]);
      expect(() => b.outbox.sendDirect(ada, ''), throwsArgumentError);
      expect(() => b.outbox.sendDirect(ada, 'a' * 157), throwsArgumentError);
      b.outbox.sendDirect(ada, 'a' * 156);
      await pumpEventQueue();
      expect(b.sent.length, 1);
    });

    test('keeps only the last 8 confirmation codes, as the radio does', () async {
      var code = 0;
      final b = await bench((_) => [sentFrame(code: ++code, wait: 4000)]);
      for (var i = 0; i < 9; i++) {
        b.outbox.sendDirect(ada, 'hej $i');
      }
      await pumpEventQueue();
      await b.hear(confirmedFrame(1));
      expect(b.states.where((s) => s == DeliveryState.delivered), isEmpty);
      await b.hear(confirmedFrame(2));
      await b.hear(confirmedFrame(9));
      expect(b.updates.where((u) => u.state == DeliveryState.delivered).map((u) => u.id), [2, 9]);
    });

    test('with confirmation code 0 expects none, and a push with code 0 does not deliver it', () async {
      final b = await bench((_) => [sentFrame(code: 0, wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(confirmedFrame(0));
      expect(b.states.last, DeliveryState.sent);
    });
  });

  group('a direct message on a radio that tries again by itself', () {
    /// The radio's news of a message it tries again: push 0xC8.
    List<int> news(int kind, int code, {int attempt = 0, int wait = 0}) => [0xC8, kind, ...u32(code), attempt, ...u32(wait)];

    Future<Bench> lou(Iterable<List<int>> Function(Uint8List frame) answer) async {
      final b = await bench(answer);
      b.outbox.radioResends = true;
      return b;
    }

    test('is sent once from here, and a radio that says nothing more is waited out for its time and 10 seconds', () async {
      final b = await lou((_) => [sentFrame(code: 7, wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(const Duration(milliseconds: 13999));
      expect(b.states.last, DeliveryState.sent);
      expect(b.sentCodes, [cmdSendDirect], reason: 'the radio\'s time is up, and nothing is sent from here');
      await b.pass(const Duration(milliseconds: 1));
      expect(b.states.last, DeliveryState.notConfirmed);
      await b.pass(seconds * 600);
      expect(b.sentCodes, [cmdSendDirect]);
      expect(b.timers.pending, 0);
    });

    test('counts the radio\'s attempts and waits the new time the radio gives', () async {
      final b = await lou((_) => [sentFrame(code: 7, wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 4);
      await b.hear(news(1, 7, attempt: 1, wait: 9000));
      expect(b.updates.last.attempts, 2);
      expect(b.states.last, DeliveryState.sent);
      await b.pass(const Duration(milliseconds: 18999));
      expect(b.states.last, DeliveryState.sent, reason: '9 seconds and the 10 of grace, counted from the news');
      await b.hear(news(1, 7, attempt: 2, wait: 20000));
      expect(b.updates.last.attempts, 3);
      await b.pass(const Duration(milliseconds: 29999));
      expect(b.states.last, DeliveryState.sent);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.states.last, DeliveryState.notConfirmed);
      expect(b.sentCodes, [cmdSendDirect]);
      expect(b.timers.pending, 0);
    });

    test('is delivered by the confirmation under the first code, whichever attempt it was for', () async {
      final b = await lou((_) => [sentFrame(code: 7, wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(news(1, 7, attempt: 1, wait: 9000));
      await b.hear(confirmedFrame(7));
      expect(b.states.last, DeliveryState.delivered);
      await b.pass(seconds * 600);
      expect(b.states.last, DeliveryState.delivered);
      expect(b.sentCodes, [cmdSendDirect]);
      expect(b.timers.pending, 0);
    });

    test('is not confirmed the moment the radio says it gave up, and is still delivered by a late confirmation', () async {
      final b = await lou((_) => [sentFrame(code: 7, wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(news(2, 7, attempt: 2));
      expect(b.states.last, DeliveryState.notConfirmed);
      expect(b.timers.pending, 0);
      await b.hear(confirmedFrame(7));
      expect(b.states.last, DeliveryState.delivered);
      expect(b.sentCodes, [cmdSendDirect]);
    });

    test('that the radio did not take gets its one retry from here, when the radio\'s time is up', () async {
      var sends = 0;
      final b = await lou((f) => f[0] == cmdResetPath ? [ok] : [sends++ == 0 ? sentFrame(code: 7, wait: 4000) : sentFrame(flood: true, code: 8, wait: 9000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(news(3, 7));
      await b.pass(const Duration(milliseconds: 3999));
      expect(b.sentCodes, [cmdSendDirect]);
      await b.pass(const Duration(milliseconds: 1));
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath, cmdSendDirect]);
      expect(b.sent[2][2], 1, reason: 'attempt 1: the radio leaves that one alone');
      await b.pass(seconds * 9);
      expect(b.states.last, DeliveryState.notConfirmed, reason: 'the retry waits the radio\'s time, with no grace');
      await b.pass(seconds * 6);
      expect(b.timers.pending, 0, reason: 'the flood\'s window of 15 seconds has closed too');
    });

    test('that the radio did not take hears no more news: a "gave up" under its code changes nothing', () async {
      final b = await lou((f) => f[0] == cmdResetPath ? [ok] : [sentFrame(code: 7, wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(news(3, 7));
      await b.hear(news(2, 7));
      expect(b.states.last, DeliveryState.sent);
      await b.pass(seconds * 4);
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath, cmdSendDirect], reason: 'the retry from here is still made');
    });

    test('takes a "not taken" that overtakes the answer to the send', () async {
      var sends = 0;
      late Bench b;
      b = await lou((f) {
        if (f[0] == cmdResetPath) return [ok];
        if (sends++ > 0) return [sentFrame(flood: true, code: 8, wait: 9000)];
        return [news(3, 7), sentFrame(code: 7, wait: 4000)];
      });
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 4);
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath, cmdSendDirect]);
    });

    test('ignores news under another code, news cut short, and a kind it does not know', () async {
      final b = await lou((_) => [sentFrame(code: 7, wait: 4000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(news(2, 8));
      await b.hear(news(2, 7).sublist(0, 10));
      expect(b.states.last, DeliveryState.sent);
      await b.hear(news(9, 7));
      expect(b.states.last, DeliveryState.sent);
      await b.pass(seconds * 10);
      expect(b.states.last, DeliveryState.notConfirmed, reason: 'after an unknown kind the radio is given the grace, no more');
      expect(b.sentCodes, [cmdSendDirect]);
    });

    test('for which the radio gives no code is retried from here, as on a stock radio', () async {
      var sends = 0;
      final b = await lou((f) => f[0] == cmdResetPath ? [ok] : [sends++ == 0 ? sentFrame(code: 0, wait: 4000) : sentFrame(flood: true, code: 0, wait: 9000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 4);
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath, cmdSendDirect]);
    });

    test('leaves a channel message as it is: one retry from here when nobody repeats it', () async {
      final b = await lou(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      expect(b.sentCodes, [cmdSendChannel, cmdSendChannel]);
    });

    test('news from the radio change nothing while the retries are made from here', () async {
      var sends = 0;
      final b = await bench((f) => f[0] == cmdResetPath ? [ok] : [sends++ == 0 ? sentFrame(code: 7, wait: 4000) : sentFrame(flood: true, code: 8, wait: 9000)]);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(news(2, 7));
      expect(b.states.last, DeliveryState.sent);
      await b.pass(seconds * 4);
      expect(b.sentCodes, [cmdSendDirect, cmdResetPath, cmdSendDirect]);
    });
  });

  test('messages are sent one at a time: the second waits for the radio\'s answer to the first', () async {
    final b = await bench((_) => const []);
    b.outbox.sendDirect(ada, 'ett');
    b.outbox.sendChannel(slot, 'två');
    await pumpEventQueue();
    expect(b.sentCodes, [cmdSendDirect]);
    await b.hear(sentFrame());
    expect(b.sentCodes, [cmdSendDirect, cmdSendChannel]);
    await b.hear(ok);
    expect(b.updates.map((u) => (u.id, u.state)).toList().sublist(2), [(1, DeliveryState.sent), (2, DeliveryState.sent)]);
  });

  test('a message given to a session that is not started has failed', () async {
    final timers = FakeTimers();
    final link = ScriptedLink();
    await link.open();
    final outbox = Outbox(RadioSession(link, now: () => phoneTime, newTimer: timers.call));
    final states = <DeliveryState>[];
    outbox.updates.listen((u) => states.add(u.state));
    outbox.sendDirect(ada, 'hej');
    await pumpEventQueue();
    expect(states, [DeliveryState.sending, DeliveryState.failed]);
    expect(link.sent, isEmpty);
  });

  group('when another radio has taken over before the retry', () {
    /// The link goes, and comes back with a radio whose key starts with [first]; 0xA0 is the same one.
    Future<void> comesBack(Bench b, int first, Iterable<List<int>> Function(Uint8List) answer) async {
      b.link.drop();
      await pumpEventQueue();
      final self = selfInfoFrame();
      self[4] = first;
      b.link.onSend = radio({cmdAppStart: [self]});
      await b.link.open();
      await b.session.start();
      expect(b.session.selfInfo!.publicKey[0], first);
      b.link.sent.clear();
      b.link.onSend = answer;
    }

    test('a channel message does not go out through it: its slot can be another group there', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await comesBack(b, 0xB0, okToAll);
      await b.pass(seconds * 60);
      expect(b.link.sent, isEmpty);
      expect(b.states, [DeliveryState.sending, DeliveryState.sent, DeliveryState.notConfirmed]);
    });

    test('a channel message with a group scope leaves the new radio\'s scope alone too', () async {
      final b = await bench(okToAll);
      b.outbox.channelScope = (_) => const SendScope.region('se-jkp');
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await comesBack(b, 0xB0, okToAll);
      await b.pass(seconds * 60);
      expect(b.link.sent, isEmpty);
    });

    test('a channel message that was heard nearby stays so', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      b.outbox.heardNearby(slot.index);
      await comesBack(b, 0xB0, okToAll);
      await b.pass(seconds * 60);
      expect(b.link.sent, isEmpty);
      expect(b.states.last, DeliveryState.heardNearby);
    });

    test('a direct message does not go out under its key, and no path is forgotten there', () async {
      Iterable<List<int>> answer(Uint8List frame) => [frame[0] == cmdSendDirect ? sentFrame(code: 7, wait: 9000) : ok];
      final b = await bench(answer);
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await comesBack(b, 0xB0, answer);
      await b.pass(seconds * 60);
      expect(b.link.sent, isEmpty);
      expect(b.states, [DeliveryState.sending, DeliveryState.sent, DeliveryState.notConfirmed]);
    });

    test('the same radio, back in time, still makes the one retry', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await comesBack(b, 0xA0, okToAll);
      await b.pass(seconds * 60);
      expect(b.link.sent.map((f) => f[0]), [cmdSendChannel]);
      expect(b.updates.last.attempts, 2);
    });

    test('an answer close by on the new radio says nothing about a message of the old one', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await comesBack(b, 0xB0, okToAll);
      b.outbox.heardNearby(slot.index);
      await pumpEventQueue();
      expect(b.states.last, DeliveryState.sent);
    });

    test('a scope the old radio did not take back is not taken back on the new one, and is when the old one is there again', () async {
      final b = await bench((f) => f[0] == cmdSendChannel ? const [] : [ok]);
      b.outbox.channelScope = (_) => const SendScope.region('se-jkp');
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      expect(b.sentCodes, [cmdSetScope, cmdSendChannel], reason: 'the scope is set and the text not answered');
      b.outbox.channelScope = null;
      await comesBack(b, 0xB0, okToAll);
      b.outbox.sendChannel(slot, 'hos två');
      await pumpEventQueue();
      expect(b.link.sent.map((f) => f[0]), [cmdSendChannel]);
      await comesBack(b, 0xA0, okToAll);
      b.outbox.sendChannel(slot, 'hos ett');
      await pumpEventQueue();
      expect(b.link.sent.map((f) => f[0]), [cmdSetScope, cmdSendChannel]);
      b.outbox.sendChannel(slot, 'igen');
      await pumpEventQueue();
      expect(b.link.sent.map((f) => f[0]), [cmdSetScope, cmdSendChannel, cmdSendChannel], reason: 'taken back once');
    });

    test('that no repeat was heard is not said about a message whose radio is gone, with another one there or none', () async {
      final b = await bench(okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await comesBack(b, 0xB0, okToAll);
      await b.pass(seconds * 60);
      expect(b.outcomes, isEmpty);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      b.link.drop();
      await b.pass(seconds * 60);
      expect(b.outcomes, isEmpty);
    });

    test('a new message goes out through the new radio', () async {
      final b = await bench(okToAll);
      await comesBack(b, 0xB0, okToAll);
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      expect(b.link.sent.map((f) => f[0]), [cmdSendChannel]);
      expect(b.states, [DeliveryState.sending, DeliveryState.sent]);
    });
  });

  test('an outbox that is put away sends nothing more and stops its timers', () async {
    final b = await bench(okToAll);
    b.outbox.sendChannel(slot, 'hej');
    await pumpEventQueue();
    await b.outbox.dispose();
    expect(b.timers.pending, 0);
    await b.pass(seconds * 600);
    expect(b.sent.length, 1);
  });

  test('a message and an outcome say what they are without the text', () {
    expect(
      const OutgoingMessage(id: 3, channelIndex: 1, text: 'hemligt', senderTime: 0, state: DeliveryState.sent, attempts: 1).toString(),
      'OutgoingMessage(3, sent, 1 sent)',
    );
    expect(const FloodOutcome(messageId: 3, attempt: 2, repeated: true).toString(), 'FloodOutcome(message 3, attempt 2, repeated true)');
    expect(HeardPacket.tryParse(bytes(heardFrame(path: [1], payload: [1, 2])))!.toString(), 'HeardPacket(type 5, 1 hops, 2 bytes)');
  });
}
