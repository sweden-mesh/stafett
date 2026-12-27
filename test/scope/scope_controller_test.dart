import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/radio/radio_session.dart';
import 'package:stafett/src/scope/group_region.dart';
import 'package:stafett/src/scope/scope_controller.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/kept_scope_debts.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';

const cmdSetScope = 63;
const cmdGetScope = 64;
const cmdSendScope = 54;
const seconds = Duration(seconds: 1);

final secret = List<int>.generate(16, (i) => 0xC0 + i);
final slot = ChannelSlot.parse(Uint8List.fromList(channelFrame(2, '#prat', secret: secret)));
final ada = Contact.parse(Uint8List.fromList(contactFrame(seed: 1, name: 'Ada')));

List<int> scopeKey(String name) => sha256.convert(utf8.encode('#$name')).bytes.sublist(0, 16);

/// Command 63 for a named scope: the name in 31 bytes, then its key.
List<int> setScope(String name) => [cmdSetScope, ...padded(name, 31), ...scopeKey(name)];

/// Response 28: the radio's default scope, or none.
List<int> scopeOnRadio(String? name) => name == null ? [28] : [28, ...padded(name, 31), ...scopeKey(name)];

/// Push 0x8E with a repeater's region announcement.
List<int> announcement(String region, {int repeater = 1, int snr = 20}) => [
  0x8E, snr, 0xA6, 0,
  0xD0, 0, 0, 0, 0, repeater, 2, 3, 4, 0x9C, 0xD8, region.length, ...utf8.encode(region),
];

final relay = heardFrame(type: 4, path: [7], payload: [1, 2, 3]);

class Bench {
  Bench(this.link, this.timers, this.session, this.outbox, this.controller);

  final ScriptedLink link;
  final FakeTimers timers;
  final RadioSession session;
  final Outbox outbox;
  final ScopeController controller;
  final List<ScopeChoice> choices = [];

  /// What the radio answers to "get scope" (a frame), and to "set scope".
  List<List<int>> onGet = [scopeOnRadio(null)];
  List<List<int>> onSet = [ok];

  /// What the radio answers to command 54, the scope for the next sends.
  List<List<int>> onSendScope = [ok];

  /// The answers to a message send, by attempt, for the next direct message.
  List<List<int>> Function(Uint8List frame) onDirect = (_) => [sentFrame(flood: true, code: 7, wait: 20000)];

  final Iterable<List<int>> Function(Uint8List) _start = radio();

  Iterable<List<int>> answer(Uint8List f) => switch (f[0]) {
    cmdGetScope => onGet,
    cmdSetScope => onSet,
    cmdSendScope => onSendScope,
    cmdSendChannel => [ok],
    cmdSendDirect => onDirect(f),
    cmdResetPath => [ok],
    _ => _start(f),
  };

  /// The scope commands sent, set and get.
  List<Uint8List> get scopeCommands => link.sent.where((f) => f[0] == cmdSetScope || f[0] == cmdGetScope).toList();
  List<Uint8List> get sets => link.sent.where((f) => f[0] == cmdSetScope).toList();

  Future<void> start() async {
    await link.open();
    await session.start();
    await pumpEventQueue();
  }

  Future<void> pass(Duration span) async {
    timers.elapse(span);
    await pumpEventQueue();
  }

  /// As [pass], a second at a time: what a timeout sets off has its own timers.
  Future<void> live(Duration span) async {
    for (var s = 0; s < span.inSeconds; s++) {
      await pass(const Duration(seconds: 1));
    }
  }

  Future<void> hear(List<int> frame) async {
    link.fromRadio(frame);
    await pumpEventQueue();
  }

  /// A channel message that nobody repeats, to its end: sent, sent once more, given up.
  Future<void> unrepeatedMessage() async {
    outbox.sendChannel(slot, 'hej');
    await pumpEventQueue();
    await pass(seconds * 15);
    await pass(seconds * 15);
  }
}

/// A bench that is not started. [country] gives the engine its country.
Bench bench({String? country, Duration? tick}) {
  final timers = FakeTimers();
  final link = ScriptedLink();
  final session = RadioSession(link, now: () => phoneTime.add(timers.time), newTimer: timers.call);
  final outbox = Outbox(session);
  final engine = ScopeEngine(countryCode: country);
  final controller = tick == null
      ? ScopeController(session, outbox, engine: engine)
      : ScopeController(session, outbox, engine: engine, tick: tick);
  final b = Bench(link, timers, session, outbox, controller);
  link.onSend = b.answer;
  b.controller.choices.listen(b.choices.add);
  return b;
}

void main() {
  group('at a start', () {
    test('the radio\'s scope is read, and nothing is set when it is the one wanted', () async {
      final b = bench(country: 'SE')..onGet = [scopeOnRadio('se')];
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope]]);
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
    });

    test('the country fallback comes from the presets file: Norway sets no, Germany sets none', () async {
      final norway = bench(country: 'NO');
      await norway.start();
      expect(norway.scopeCommands, [[cmdGetScope], setScope('no')]);
      expect(norway.controller.choice, const ScopeChoice('no', ScopeSource.country));
      final germany = bench(country: 'DE');
      await germany.start();
      expect(germany.scopeCommands, [[cmdGetScope]]);
      expect(germany.controller.choice, const ScopeChoice(null, ScopeSource.none));
    });

    test('nothing is set when the radio has no scope and none is wanted', () async {
      final b = bench();
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope]]);
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.none));
    });

    test('a radio with another scope is given the one wanted, once: name in 31 bytes, then the key', () async {
      final b = bench(country: 'SE')..onGet = [scopeOnRadio('jkp')];
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope], setScope('se')]);
      expect(b.sets.single.length, 48);
      await b.hear(relay);
      await b.pass(seconds * 600);
      expect(b.sets.length, 1);
    });

    test('a radio with no scope is given the one wanted', () async {
      final b = bench(country: 'SE');
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope], setScope('se')]);
    });

    test('a radio with a scope when none is wanted has it cleared with the command alone', () async {
      final b = bench()..onGet = [scopeOnRadio('se')];
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope], [cmdSetScope]]);
    });

    test('a radio that will not say its scope is given the one wanted, once', () async {
      final b = bench(country: 'SE')..onGet = [[1, 1]];
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope], setScope('se')]);
      final none = bench()..onGet = [[1, 1]];
      await none.start();
      expect(none.scopeCommands, [[cmdGetScope], [cmdSetScope]], reason: 'also when what is wanted is no scope');
    });
  });

  group('a change of choice', () {
    test('from the repeaters\' announcements sets the radio once, and not again while the choice is the same', () async {
      final b = bench();
      await b.start();
      await b.hear(announcement('jkp'));
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
      expect(b.choices, [const ScopeChoice('jkp', ScopeSource.learned)]);
      expect(b.sets, [setScope('jkp')]);
      await b.hear(announcement('jkp'));
      await b.hear(announcement('jkp', repeater: 2));
      await b.hear(relay);
      expect(b.sets.length, 1);
      expect(b.choices.length, 1);
    });

    test('of where the scope comes from, with the same scope, is said and sets nothing', () async {
      final b = bench(country: 'SE')..onGet = [scopeOnRadio('se')];
      await b.start();
      await b.hear(announcement('se'));
      expect(b.choices, [const ScopeChoice('se', ScopeSource.learned)]);
      expect(b.sets, isEmpty);
    });

    test('that the radio refuses is not tried again until the choice changes', () async {
      final b = bench()..onSet = [[1, 6]];
      await b.start();
      await b.hear(announcement('jkp'));
      await b.hear(announcement('jkp'));
      await b.hear(relay);
      await b.pass(seconds * 600);
      expect(b.sets, [setScope('jkp')]);
      expect(b.controller.choice.scope, 'jkp', reason: 'the choice stands, whatever the radio said');
      b.controller.chooseScope('ost');
      await pumpEventQueue();
      expect(b.sets, [setScope('jkp'), setScope('ost')]);
    });

    test('that the radio does not answer is not tried again until the session starts again', () async {
      final b = bench()..onSet = [];
      await b.start();
      await b.hear(announcement('jkp'));
      await b.pass(seconds * 5);
      await b.pass(seconds * 5);
      await b.hear(announcement('jkp'));
      await b.pass(seconds * 600);
      expect(b.sets.length, 1);
      b.link.drop();
      await pumpEventQueue();
      b.onSet = [ok];
      await b.link.open();
      final restarted = b.session.start();
      await pumpEventQueue();
      await b.pass(seconds * 5); // the session lets the radio settle after the timeout
      await restarted;
      await pumpEventQueue();
      expect(b.scopeCommands.map((f) => f[0]), [cmdGetScope, cmdSetScope, cmdGetScope, cmdSetScope]);
      expect(b.sets.last, setScope('jkp'));
    });

    test('made while the link is off reaches the radio at the next start', () async {
      final b = bench();
      b.controller.chooseScope('jkp');
      await pumpEventQueue();
      expect(b.link.sent, isEmpty);
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope], setScope('jkp')]);
    });

    test('is not sent again at a reconnect when the radio still holds it', () async {
      final b = bench();
      await b.start();
      await b.hear(announcement('jkp'));
      b.link.drop();
      await pumpEventQueue();
      b.onGet = [scopeOnRadio('jkp')];
      await b.start();
      expect(b.scopeCommands.map((f) => f[0]), [cmdGetScope, cmdSetScope, cmdGetScope]);
    });

    test('is sent again at a reconnect when the radio will not say what it holds', () async {
      final b = bench();
      await b.start();
      await b.hear(announcement('jkp'));
      b.link.drop();
      await pumpEventQueue();
      b.onGet = [[1, 1]];
      await b.start();
      expect(b.scopeCommands.map((f) => f[0]), [cmdGetScope, cmdSetScope, cmdGetScope, cmdSetScope]);
    });

    test('that only time brings, the end of a block, is seen at the next event', () async {
      final b = bench(country: 'SE', tick: const Duration(hours: 1));
      await b.start();
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.none));
      await b.pass(const Duration(minutes: 30, seconds: 1));
      expect(b.controller.choice.scope, isNull, reason: 'nothing happened yet to look at the clock');
      await b.hear(relay);
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      expect(b.sets, [setScope('se'), [cmdSetScope], setScope('se')]);
    });

    test('that comes while the last one is on its way to the radio is sent after it', () async {
      final b = bench()..onSet = [];
      await b.start();
      await b.hear(announcement('jkp'));
      b.controller.chooseScope('ost');
      await pumpEventQueue();
      expect(b.sets, [setScope('jkp')]);
      await b.hear(ok);
      expect(b.sets, [setScope('jkp'), setScope('ost')]);
    });
  });

  group('a flood message counts once', () {
    Future<Bench> learned() async {
      final b = bench();
      await b.start();
      await b.hear(announcement('jkp'));
      await b.hear(relay);
      return b;
    }

    test('a message and its retry that nobody repeats are one miss: the scope stays; a second such message drops it', () async {
      final b = await learned();
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, 'jkp', reason: 'two floods, one message, one miss');
      expect(b.sets.length, 1);
      await b.unrepeatedMessage();
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.none));
      expect(b.choices.last, const ScopeChoice(null, ScopeSource.none));
      expect(b.sets.last, [cmdSetScope], reason: 'the radio is told: no scope');
      expect(b.sets.length, 2);
    });

    test('a message repeated on its retry counts as repeated: the miss before it is forgotten', () async {
      final b = await learned();
      await b.unrepeatedMessage();
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.hear(heardFrame(payload: [slot.hash, ...List.filled(18, 0x77)]));
      await b.pass(seconds * 15);
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, 'jkp', reason: 'miss, repeated, miss: never two misses in a row');
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, isNull);
    });

    test('a message answered from close by, with no repeat heard, is no miss: the answer can have covered the repeats', () async {
      final b = await learned();
      for (var i = 0; i < 3; i++) {
        b.outbox.sendChannel(slot, 'Ping');
        await pumpEventQueue();
        b.outbox.heardNearby(slot.index);
        await b.pass(seconds * 15);
        await b.pass(seconds * 15);
      }
      expect(b.controller.choice.scope, 'jkp');
    });

    test('a message repeated on its first send counts as repeated', () async {
      final b = await learned();
      await b.unrepeatedMessage();
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
      await b.hear(heardFrame(payload: [slot.hash, ...List.filled(18, 0x77)]));
      await b.pass(seconds * 15);
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, 'jkp');
    });

    test('a direct message repeated on its first flood and not on its second is still repeated, not a miss', () async {
      final b = await learned();
      await b.unrepeatedMessage();
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.hear(heardFrame(type: 2, payload: [1, 0xA0, ...List.filled(18, 0x66)]));
      await b.pass(seconds * 15);
      await b.pass(seconds * 5);
      await b.pass(seconds * 15);
      await b.pass(seconds * 5);
      expect(b.controller.choice.scope, 'jkp', reason: 'the retry\'s missing repeat is not a second miss');
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, 'jkp', reason: 'and the repeat had forgotten the miss before it');
    });

    test('a direct message flooded twice with no repeat and no confirmation is one miss', () async {
      final b = await learned();
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.pass(seconds * 5);
      await b.pass(seconds * 15);
      await b.pass(seconds * 5);
      expect(b.controller.choice.scope, 'jkp');
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, isNull);
    });

    test('a direct message confirmed after its window closed, before a retry, counts as repeated', () async {
      final b = await learned();
      await b.unrepeatedMessage();
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.hear(confirmedFrame(7));
      await b.pass(seconds * 600);
      await b.hear(relay);
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, 'jkp');
    });

    test('a message whose retry the radio refuses is one miss', () async {
      final b = await learned();
      await b.unrepeatedMessage();
      var sends = 0;
      b.onDirect = (_) => sends++ == 0 ? [sentFrame(flood: true, code: 7, wait: 20000)] : [[1, 3]];
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      expect(b.controller.choice.scope, 'jkp');
      await b.pass(seconds * 5);
      expect(b.controller.choice.scope, isNull, reason: 'the second miss in a row');
    });

    test('a message the radio tries again by itself, confirmed on a later attempt, counts as repeated', () async {
      final b = await learned();
      b.outbox.radioResends = true;
      await b.unrepeatedMessage();
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.hear([0xC8, 1, ...u32(7), 1, ...u32(9000)]);
      await b.hear(confirmedFrame(7));
      await b.pass(seconds * 600);
      await b.hear(relay);
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, 'jkp', reason: 'the confirmation ended the miss streak');
    });

    test('a message the radio tries again by itself and gives up on is one miss', () async {
      final b = await learned();
      b.outbox.radioResends = true;
      await b.unrepeatedMessage();
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      await b.pass(seconds * 15);
      await b.hear([0xC8, 1, ...u32(7), 1, ...u32(9000)]);
      expect(b.controller.choice.scope, 'jkp');
      await b.hear([0xC8, 2, ...u32(7), 0, ...u32(0)]);
      expect(b.controller.choice.scope, isNull, reason: 'the second miss in a row');
    });

    test('misses drop nothing while no repeater is heard relaying', () async {
      final b = bench();
      await b.start();
      await b.hear(announcement('jkp'));
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, 'jkp', reason: 'no relay heard: there may be no repeater in range');
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, isNull, reason: 'the relay heard is passed to the engine');
    });
  });

  group('the owner\'s choice', () {
    test('of a region is set on the radio, is not replaced by announcements and is not dropped by misses', () async {
      final b = bench(country: 'SE')..onGet = [scopeOnRadio('se')];
      await b.start();
      b.controller.chooseScope('  #Jkp ');
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.chosen));
      expect(b.choices, [const ScopeChoice('jkp', ScopeSource.chosen)]);
      expect(b.sets, [setScope('jkp')]);
      await b.hear(announcement('ost'));
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.chosen));
      expect(b.sets.length, 1);
    });

    test('of no scope clears the radio\'s scope and holds against announcements', () async {
      final b = bench(country: 'SE')..onGet = [scopeOnRadio('se')];
      await b.start();
      b.controller.chooseNoScope();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.chosen));
      expect(b.sets, [[cmdSetScope]]);
      await b.hear(announcement('ost'));
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.chosen));
      expect(b.sets.length, 1);
    });

    test('of no scope after a chosen region takes the region away', () async {
      final b = bench();
      await b.start();
      b.controller.chooseScope('jkp');
      b.controller.chooseNoScope();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.chosen));
      b.controller.chooseScope('ost');
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.chosen), reason: 'and a region after no scope takes "no scope" away');
    });

    test('handed back gives what the repeaters announced meanwhile, else the country\'s scope', () async {
      final b = bench(country: 'SE')..onGet = [scopeOnRadio('se')];
      await b.start();
      b.controller.chooseNoScope();
      await pumpEventQueue();
      b.controller.chooseAutomatic();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      expect(b.sets, [[cmdSetScope], setScope('se')], reason: 'the radio gets the scope back that was cleared');
      b.controller.chooseScope('jkp');
      await b.hear(announcement('ost'));
      b.controller.chooseAutomatic();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.learned));
      expect(b.sets.last, setScope('ost'));
    });

    test('of no scope keeps flood outcomes from the engine: its learned scope is not dropped meanwhile', () async {
      final b = bench();
      await b.start();
      await b.hear(announcement('jkp'));
      await b.hear(relay);
      b.controller.chooseNoScope();
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      b.controller.chooseAutomatic();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
    });

    test('that is not a region\'s name is refused and changes nothing', () async {
      final b = bench();
      await b.start();
      for (final bad in ['', '#', 'två ord', 'jkp_1', '-jkp', 'a' * 31, '<auto>']) {
        expect(() => b.controller.chooseScope(bad), throwsArgumentError, reason: bad);
      }
      await pumpEventQueue();
      expect(b.choices, isEmpty);
      expect(b.sets, isEmpty);
      b.controller.chooseScope('a' * 30);
      await pumpEventQueue();
      expect(b.sets.single.length, 48);
    });
  });

  test('pushes that are not a region announcement change nothing', () async {
    final b = bench();
    await b.start();
    await b.hear([0x8E, 20, 0xA6, 0, 0xD1, 0, 0, 0, 0, 1, 2, 3, 4, 0x9C, 0xD8, 3, ...utf8.encode('jkp')]);
    await b.hear([0x8E, 1]);
    await b.hear([0x83]);
    expect(b.choices, isEmpty);
    expect(b.sets, isEmpty);
  });

  group('the tick', () {
    const minutes = Duration(minutes: 1);

    test('a learned region is not dropped by silence: three hours, a day (operator 2026-12-19)', () async {
      final b = bench();
      await b.start();
      await b.hear(announcement('jkp'));
      expect(b.sets, [setScope('jkp')]);
      for (var i = 0; i < 24 * 60; i++) {
        await b.pass(minutes);
      }
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
      expect(b.sets, [setScope('jkp')]);
    });

    test('a blocked scope is taken again when its 30 minutes end, with no event from the radio', () async {
      final b = bench(country: 'SE');
      await b.start();
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.none));
      expect(b.sets, [setScope('se'), [cmdSetScope]]);
      await b.pass(minutes * 29);
      expect(b.sets.length, 2);
      await b.pass(minutes);
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      expect(b.sets, [setScope('se'), [cmdSetScope], setScope('se')]);
    });

    test('a tick that changes nothing sends nothing and says nothing', () async {
      final b = bench(country: 'SE');
      await b.start();
      final sent = b.link.sent.length;
      final said = b.choices.length;
      await b.pass(minutes * 600);
      expect(b.link.sent.length, sent);
      expect(b.choices.length, said);
    });

    test('comes once a minute unless another time is given', () async {
      expect(bench().controller.tick, minutes);
      final b = bench(country: 'SE', tick: minutes * 10);
      await b.start();
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage(); // dropped and blocked at one minute
      expect(b.sets.length, 2);
      await b.pass(minutes * 38);
      expect(b.controller.choice.scope, isNull, reason: 'the last tick was at 30 minutes, before the block ended');
      expect(b.sets.length, 2);
      await b.pass(minutes);
      expect(b.sets.length, 3);
    });

    test('while the radio is away the choice still follows the time, and the radio gets it at the next start', () async {
      final b = bench(country: 'SE');
      await b.start();
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.sets.length, 2);
      b.link.drop();
      for (var i = 0; i < 31; i++) {
        await b.pass(minutes);
      }
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      expect(b.sets.length, 2, reason: 'nothing is sent to a radio that is away');
      b.onGet = [scopeOnRadio(null)];
      await b.start();
      expect(b.sets.last, setScope('se'));
      expect(b.sets.length, 3);
    });

    test('stops when the controller is put away', () async {
      final b = bench();
      final before = b.timers.pending;
      expect(before, 1, reason: 'the tick waits from the first moment');
      await b.pass(minutes * 5);
      expect(b.timers.pending, 1, reason: 'one timer, set again at each tick');
      await b.controller.dispose();
      expect(b.timers.pending, 0);
      await b.pass(minutes * 5);
      expect(b.timers.pending, 0);
    });
  });

  group('let the radio decide', () {
    // What a radio with auto-scope answers to "get scope": the name it holds, or `<auto>` and an
    // empty key while it has learned none, and then 1 for learning, 0 for pinned.
    List<int> learning(String? name) => [
      28, ...padded(name ?? '<auto>', 31), ...(name == null ? List.filled(16, 0) : scopeKey(name)), 1,
    ];
    List<int> pinned(String name) => [28, ...padded(name, 31), ...scopeKey(name), 0];

    // What another radio says it is: the same, with its own public key.
    final another = [...selfInfoFrame().take(4), ...List.filled(32, 7), ...selfInfoFrame().skip(36)];
    // What stock firmware (companion v1.17.1) answers: no byte after the key.
    List<int> stock(String name) => [28, ...padded(name, 31), ...scopeKey(name)];
    final auto = setScope('<auto>');

    /// The radio's answers to "get scope", one after the other; the last one stays.
    void gets(Bench b, List<List<int>> answers) {
      b.link.onSend = (f) {
        if (f[0] != cmdGetScope) return b.answer(f);
        return [answers.length > 1 ? answers.removeAt(0) : answers.single];
      };
    }

    test('a radio whose answer has the state byte can: it is told <auto>, asked, and the choice is the radio\'s', () async {
      final b = bench(country: 'SE');
      expect((b.controller.radioCanDecide, b.controller.radioWasRead), (false, false), reason: 'not known before the radio was asked');
      b.onGet = [pinned('se')];
      await b.start();
      expect((b.controller.radioCanDecide, b.controller.radioWasRead), (true, true));
      // "Decide for me" leaves it learning, from the country's scope it already holds.
      expect(b.scopeCommands, [[cmdGetScope], auto, [cmdGetScope]]);
      b.onGet = [learning('se-xxx')];
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.scopeCommands.sublist(3), [auto, [cmdGetScope]]);
      expect(auto.sublist(0, 8), [cmdSetScope, ...utf8.encode('<auto>'), 0]);
      expect(b.controller.choice, const ScopeChoice('se-xxx', ScopeSource.radio));
      expect(b.choices.last, const ScopeChoice('se-xxx', ScopeSource.radio));
      // Chosen once more, nothing is sent and nothing is said.
      final sent = b.link.sent.length;
      final said = b.choices.length;
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.link.sent.length, sent);
      expect(b.choices.length, said);
    });

    test('a radio that learns and has learned nothing yet has no region', () async {
      final b = bench();
      b.onGet = [learning(null)];
      await b.start();
      expect(b.controller.radioCanDecide, isTrue);
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.sets, isEmpty, reason: 'it learns already');
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.radio));
    });

    test('stock firmware cannot: <auto> is never sent, and the scope is chosen automatically', () async {
      // A scope held, none held, and a firmware that does not know the command.
      for (final answer in [stock('se'), [28], [1, 2]]) {
        final b = bench(country: 'SE');
        b.onGet = [answer];
        await b.start();
        expect(b.controller.radioCanDecide, isFalse, reason: '$answer');
        final sent = b.link.sent.length;
        b.controller.letRadioDecide();
        await pumpEventQueue();
        expect(b.link.sent.length, sent, reason: 'nothing is sent: $answer');
        expect(b.controller.radioDecides, isTrue);
        expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
        await b.hear(announcement('jkp'));
        expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
        expect(b.sets.last, setScope('jkp'));
        await b.pass(const Duration(minutes: 5));
        expect(b.sets, isNot(contains(auto)));
      }
    });

    test('chosen before a radio is connected, it waits for what the radio says: stock gets no <auto>', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.link.sent, isEmpty);
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      b.onGet = [stock('ost')];
      await b.start();
      expect(b.sets, [setScope('se')]);
    });

    test('while it holds nothing else is set: not by an announcement, a tick or the country', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      b.onGet = [learning('ost')];
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope]], reason: 'the radio says it learns: nothing is sent');
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.radio));
      await b.hear(announcement('jkp'));
      await b.pass(const Duration(minutes: 200));
      expect(b.sets, isEmpty);
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.radio));
    });

    test('at a start a radio that can, and no longer learns, is told again, once', () async {
      final b = bench();
      b.controller.letRadioDecide();
      gets(b, [pinned('ost'), learning('ost')]);
      await b.start();
      expect(b.scopeCommands, [[cmdGetScope], auto, [cmdGetScope]]);
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.radio));
      b.link.drop();
      await b.start();
      expect(b.sets, [auto], reason: 'it says it learns now');
    });

    test('what the radio holds is read at every start', () async {
      final b = bench();
      b.controller.letRadioDecide();
      gets(b, [learning('ost'), learning('jkp')]);
      await b.start();
      expect(b.controller.choice.scope, 'ost');
      b.link.drop();
      await b.start();
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.radio));
      expect(b.sets, isEmpty);
    });

    test('another radio at the next start that cannot: automatic again, and no <auto>', () async {
      final b = bench();
      b.controller.letRadioDecide();
      gets(b, [learning('ost'), stock('ost')]);
      await b.start();
      expect(b.controller.choice.source, ScopeSource.radio);
      b.link.drop();
      await b.start();
      expect(b.controller.radioCanDecide, isFalse);
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.none));
      expect(b.sets, [[cmdSetScope]]);
    });

    test('flood outcomes are kept from the engine: its learned scope is not dropped meanwhile', () async {
      final b = bench();
      b.onGet = [pinned('jkp')];
      await b.start();
      await b.hear(announcement('jkp'));
      await b.hear(relay);
      b.onGet = [learning('jkp')];
      b.controller.letRadioDecide();
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      b.controller.chooseAutomatic();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
    });

    test('any other choice ends it, and what is then wanted is sent even when the radio learned the same', () async {
      final b = bench(country: 'SE');
      // A vote the app heard for the radio's scope: believed at the start (NEWCOMER-APP-16).
      b.controller.restoreVotes([HeardVote('01020304', 'se', 5, phoneTime.millisecondsSinceEpoch)]);
      b.controller.letRadioDecide();
      b.onGet = [learning('se')];
      await b.start();
      expect(b.sets, isEmpty);
      b.controller.chooseAutomatic();
      await pumpEventQueue();
      expect(b.controller.radioDecides, isFalse);
      // "Decide for me" takes the radio's learning first: it stays on, and the scope is its own.
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.learned));
      expect(b.sets, [auto]);

      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.sets, [auto]);
      b.controller.chooseScope('se');
      await pumpEventQueue();
      expect(b.sets.last, setScope('se'), reason: 'only this pins it: the radio would go on learning');
      expect(b.sets.length, 2);

      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.controller.choice.source, ScopeSource.radio, reason: 'the name chosen before does not stay');
      b.controller.chooseNoScope();
      await pumpEventQueue();
      expect(b.sets.sublist(2), [auto, [cmdSetScope]]);
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.chosen));
    });

    test('after a name or "no scope", on a radio that cannot, it is automatic and not what was chosen before', () async {
      final b = bench(country: 'SE');
      await b.start();
      b.controller.chooseScope('ost');
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      b.controller.chooseNoScope();
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      expect(b.sets, isNot(contains(auto)));
    });

    test('a scope set for one piece of work is followed by <auto> again', () async {
      final b = bench();
      b.controller.letRadioDecide();
      b.onGet = [learning('ost')];
      await b.start();
      await b.controller.during('se', () async {});
      await pumpEventQueue();
      expect(b.sets, [setScope('se'), setScope('ost'), auto]);
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.radio));
    });

    /// A radio that holds what it was last given, and keeps it at <auto>, as the firmware does.
    void holds(Bench b, String? name) {
      var held = name;
      b.link.onSend = (f) {
        if (f[0] == cmdSetScope) {
          final word = f.length == 1 ? '' : utf8.decode(f.sublist(1, 32).takeWhile((c) => c != 0).toList());
          if (word != '<auto>') held = word.isEmpty ? null : word;
        }
        return f[0] == cmdGetScope ? [learning(held)] : b.answer(f);
      };
    }

    for (final before in ['ost', null]) {
      test('a radio that learns holds ${before ?? 'no scope'} again after one piece of work with another', () async {
        final b = bench(country: 'SE');
        b.controller.letRadioDecide();
        holds(b, before);
        await b.start();
        for (var i = 0; i < 2; i++) {
          await b.controller.during('se', () async {});
          await pumpEventQueue();
          expect(b.controller.choice, ScopeChoice(before, ScopeSource.radio));
        }
        expect(b.sets.last, auto, reason: 'and it learns again');
      });
    }

    test('a radio that refuses its scope back is given it again at the next look, not asked what it holds', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      final radio = b.link.onSend!;
      await b.controller.during('se', () async => b.link.onSend = (f) => f[0] == cmdSetScope ? [[1, 2]] : radio(f));
      await pumpEventQueue();
      b.link.onSend = radio;
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.radio));
      expect(b.sets.last, auto);
      expect(b.sets[b.sets.length - 2], setScope('ost'));
    });

    /// A radio with the learning firmware: `<auto>` turns learning on and keeps the scope, a name or
    /// none turns it off, and with no scope and no learning the answer is the code alone.
    ({(String?, bool) Function() state, void Function(String) learn, void Function(bool Function(Uint8List)?) refuse}) firmware(Bench b, String? name) {
      var held = name;
      var on = true;
      bool Function(Uint8List)? refused;
      b.link.onSend = (f) {
        if (f[0] != cmdSetScope && f[0] != cmdGetScope) return b.answer(f);
        if (refused?.call(f) ?? false) return [[1, 2]];
        if (f[0] == cmdGetScope) return held == null && !on ? [[28]] : [[...learning(held).take(48), on ? 1 : 0]];
        final word = f.length == 1 ? '' : utf8.decode(f.sublist(1, 32).takeWhile((c) => c != 0).toList());
        if (word == '<auto>') {
          on = true;
        } else {
          held = word.isEmpty ? null : word;
          on = false;
        }
        return [ok];
      };
      return (state: () => (held, on), learn: (s) => held = s, refuse: (r) => refused = r);
    }

    for (final (before, now) in [('ost', 'vgr'), (null, 'ost'), ('ost', 'no')]) {
      test('"Decide for me": $now, learned since the last look at $before, is kept through an advert', () async {
        final b = bench(country: 'SE');
        final radio = firmware(b, null);
        await b.start();
        if (before != null) radio.learn(before);
        await b.pass(const Duration(minutes: 1));
        radio.learn(now);
        await b.controller.during('no', () async {});
        await pumpEventQueue();
        expect((radio.state(), b.controller.choice.scope), ((now, true), now));
      });
    }

    test('a chosen region refused twice after an advert is still owed when the radio is to decide', () async {
      final b = bench(country: 'SE');
      final radio = firmware(b, 'ost');
      b.controller.chooseScope('ost');
      await b.start();
      await b.controller.during('se', () async => radio.refuse((f) => f[0] == cmdSetScope));
      await pumpEventQueue();
      radio.refuse(null);
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect((radio.state(), b.controller.choice.scope), (('ost', true), 'ost'));
    });

    test('a learning radio without a scope can still decide after an advert', () async {
      final b = bench(country: 'SE');
      final radio = firmware(b, 'ost');
      await b.start();
      b.controller.chooseNoScope();
      await pumpEventQueue();
      await b.controller.during('se', () async {});
      await pumpEventQueue();
      expect(b.controller.radioCanDecide, isTrue);
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(radio.state(), (null, true));
    });

    for (final decides in [true, false]) {
      test('a stock radio after one that learns, its first answer lost, is not written again and again (${decides ? 'radio' : 'app'})', () async {
        final b = bench(country: 'SE');
        if (decides) b.controller.letRadioDecide();
        firmware(b, 'ost');
        await b.start();
        String? held;
        var lost = 0;
        b.link.onSend = (f) {
          if (f[0] == cmdGetScope) return lost++ == 0 ? const [] : [scopeOnRadio(held)];
          if (f[0] != cmdSetScope) return b.answer(f);
          held = f.length == 1 ? null : utf8.decode(f.sublist(1, 32).takeWhile((c) => c != 0).toList());
          return [ok];
        };
        await b.session.start();
        await pumpEventQueue();
        await b.live(const Duration(minutes: 2));
        final sent = b.sets.length;
        await b.live(const Duration(minutes: 10));
        expect(b.sets.length, sent);
      });
    }

    test('a stock radio with no scope, connected after one that learns, cannot decide', () async {
      final b = bench(country: null);
      firmware(b, 'ost');
      await b.start();
      expect(b.controller.radioCanDecide, isTrue);
      b.link.onSend = (f) => f[0] == cmdGetScope ? [scopeOnRadio(null)] : b.answer(f);
      await b.session.start();
      await pumpEventQueue();
      expect(b.controller.radioCanDecide, isFalse);
    });

    test('a name the app cannot write is given back byte for byte, and the next advert goes out', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      final held = [...utf8.encode('a' * 29), 0xC3, 0, ...List.filled(16, 7)];
      b.link.onSend = (f) => f[0] == cmdGetScope ? [[28, ...held, 1]] : b.answer(f);
      await b.start();
      var sent = 0;
      for (var i = 0; i < 2; i++) {
        await b.controller.during('se', () async => sent++);
        await pumpEventQueue();
      }
      expect(sent, 2);
      expect(b.sets, containsAllInOrder([setScope('se'), [cmdSetScope, ...held], auto]));
    });

    test('an error that is not the radio\'s does not stop the work after it', () async {
      final b = bench(country: 'SE');
      holds(b, 'ost');
      await b.start();
      final radio = b.link.onSend!;
      b.link.onSend = (f) => f[0] == cmdSetScope ? throw StateError('the link') : radio(f);
      b.controller.letRadioDecide();
      await expectLater(b.controller.askRadios(), throwsStateError);
      b.controller.chooseScope('ost');
      await pumpEventQueue();
      b.link.onSend = radio;
      var sent = false;
      await b.controller.during('no', () async => sent = true).timeout(const Duration(seconds: 2));
      expect(sent, isTrue);
    });

    for (final mode in ['chosen', 'none', 'app', 'radio']) {
      test('one refused command, wherever it falls: the radio ends as before the advert ($mode)', () async {
        for (final learned in ['ost', null]) {
          for (var at = 0; at < 9; at++) {
            final b = bench(country: 'SE');
            if (mode == 'chosen') b.controller.chooseScope('test');
            if (mode == 'none') b.controller.chooseNoScope();
            if (mode == 'radio') b.controller.letRadioDecide();
            final radio = firmware(b, null);
            await b.start();
            if (learned != null && (mode == 'app' || mode == 'radio')) radio.learn(learned);
            await b.pass(const Duration(minutes: 1));
            final before = radio.state();
            var n = 0;
            radio.refuse((_) => n++ == at);
            await b.controller.during('no', () async {}).catchError((Object _) {}, test: (e) => e is RadioException);
            await pumpEventQueue();
            await b.pass(const Duration(minutes: 1));
            final sent = b.sets.length;
            await b.pass(const Duration(minutes: 10));
            expect((radio.state(), b.controller.choice.scope, b.sets.length), (before, before.$1, sent), reason: 'learned $learned, refused $at');
          }
        }
      });
    }

    for (final chosen in [true, false]) {
      test('the choice handed to the radio while the work runs, from ${chosen ? 'a chosen region' : '"Decide for me"'}', () async {
        final b = bench(country: 'SE');
        holds(b, 'ost');
        await b.start();
        if (chosen) b.controller.chooseScope('ost');
        await pumpEventQueue();
        await b.controller.during('vgr', () async => b.controller.letRadioDecide());
        await pumpEventQueue();
        // "Decide for me" had given the radio the country's before the work.
        expect(b.controller.choice, ScopeChoice(chosen ? 'ost' : 'se', ScopeSource.radio));
        expect(b.sets.last, auto);
      });
    }

    test('"ask the relays now" after a refused give-back gives the scope back first', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      final radio = b.link.onSend!;
      await b.controller.during('se', () async => b.link.onSend = (f) => f[0] == cmdSetScope ? [[1, 2]] : radio(f));
      await pumpEventQueue();
      await expectLater(b.controller.askRadios(), throwsA(isA<RadioException>()));
      b.link.onSend = radio;
      await b.controller.askRadios();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.radio));
      expect(b.sets.sublist(b.sets.length - 2), [setScope('ost'), auto]);
    });

    test('a scope owed to one radio is not given to the next', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      final radio = b.link.onSend!;
      await b.controller.during('se', () async => b.link.onSend = (f) => f[0] == cmdSetScope ? [[1, 2]] : radio(f));
      await pumpEventQueue();
      holds(b, 'vgr');
      final next = b.link.onSend!;
      var silent = true; // its first answer is lost
      b.link.onSend = (f) => f[0] == cmdGetScope && silent ? const [] : f[0] == cmdAppStart ? [another] : next(f);
      await b.session.start();
      await pumpEventQueue();
      await b.live(const Duration(seconds: 6));
      silent = false;
      await b.live(const Duration(minutes: 2));
      expect(b.controller.choice, const ScopeChoice('vgr', ScopeSource.radio));
    });

    // Found by an independent reader (2026-12-24): each of these lost the radio's own region.
    HeardVote vote(String region) => HeardVote('01020304', region, 5, phoneTime.millisecondsSinceEpoch);

    for (final decides in [true, false]) {
      final who = decides ? 'the radio decides' : '"Decide for me"';
      test('a learning radio whose first answer after the app\'s start is lost keeps its region ($who)', () async {
        final b = bench(country: 'SE');
        b.controller.restoreVotes([vote('ost')]);
        if (decides) b.controller.letRadioDecide();
        final radio = firmware(b, 'ost');
        final answers = b.link.onSend!;
        var lost = 0;
        b.link.onSend = (f) => f[0] == cmdGetScope && lost++ < 2 ? const [] : answers(f);
        await b.start();
        await b.live(const Duration(minutes: 4));
        expect(b.sets, isEmpty);
        expect((radio.state(), b.controller.radioCanDecide, b.controller.choice.scope), (('ost', true), true, 'ost'));
      });

      test('a link lost during an advert: the radio gets its region back when it returns ($who)', () async {
        final b = bench(country: 'SE');
        b.controller.restoreVotes([vote('ost')]);
        if (decides) b.controller.letRadioDecide();
        final radio = firmware(b, 'ost');
        await b.start();
        await b.controller.during('no', () async => b.link.drop());
        await pumpEventQueue();
        expect(radio.state(), ('no', false));
        await b.start();
        expect((radio.state(), b.controller.choice.scope), (('ost', true), 'ost'));
      });
    }

    for (final decides in [true, false]) {
      test('a second advert before the give-back keeps the first debt (${decides ? 'the radio decides' : '"Decide for me"'})', () async {
        final b = bench(country: 'SE');
        b.controller.restoreVotes([vote('ost')]);
        if (decides) b.controller.letRadioDecide();
        final radio = firmware(b, 'ost');
        final answers = b.link.onSend!;
        await b.start();
        await b.controller.during('no', () async => b.link.drop());
        await pumpEventQueue();
        // It returns, but says nothing about its region: the app does not know that it holds "no".
        b.link.onSend = (f) => f[0] == cmdGetScope ? const [] : answers(f);
        await b.start();
        await b.live(const Duration(seconds: 11));
        final second = expectLater(b.controller.during('no', () async {}), throwsA(isA<RadioException>()));
        await b.live(const Duration(seconds: 11)); // the silence is given up
        await second;
        b.link.drop();
        b.link.onSend = answers;
        final back = b.start();
        await b.live(const Duration(minutes: 1));
        await back;
        expect((radio.state(), b.controller.choice.scope), (('ost', true), 'ost'));
      });
    }

    for (final decides in [true, false]) {
      final who = decides ? 'the radio decides' : '"Decide for me"';
      test('a link lost before the radio took the advert\'s region: it owes nothing, and learns on ($who)', () async {
        final b = bench(country: 'SE');
        b.controller.restoreVotes([vote('ost'), vote('hbg')]);
        if (decides) b.controller.letRadioDecide();
        final radio = firmware(b, 'ost');
        final answers = b.link.onSend!;
        await b.start();
        b.link.onSend = (f) {
          if (f[0] != cmdSetScope) return answers(f);
          b.link.drop();
          return const [];
        };
        await expectLater(b.controller.during('no', () async {}), throwsA(isA<RadioException>()));
        b.link.onSend = answers;
        b.link.sent.clear();
        await b.start();
        radio.learn('hbg');
        await b.live(const Duration(minutes: 6));
        expect(b.sets, isEmpty);
        expect((radio.state(), b.controller.choice.scope), (('hbg', true), 'hbg'));
        await b.controller.during('no', () async {});
        await pumpEventQueue();
        expect(radio.state(), ('hbg', true));
      });
    }

    test('a link lost before the radio took the advert\'s region, which it then learned itself: it is kept', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      final radio = firmware(b, 'ost');
      final answers = b.link.onSend!;
      await b.start();
      b.link.onSend = (f) {
        if (f[0] != cmdSetScope) return answers(f);
        b.link.drop();
        return const [];
      };
      await expectLater(b.controller.during('no', () async {}), throwsA(isA<RadioException>()));
      b.link.onSend = answers;
      radio.learn('no');
      await b.start();
      await b.live(const Duration(minutes: 2));
      expect((radio.state(), b.controller.choice.scope), (('no', true), 'no'));
      radio.learn('hbg'); // and what it learns after that is seen
      await b.live(const Duration(minutes: 6));
      expect((radio.state(), b.controller.choice.scope), (('hbg', true), 'hbg'));
    });

    test('a link lost during an advert, and the first answer after it: the region is back at the next tick', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      final radio = firmware(b, 'ost');
      final answers = b.link.onSend!;
      await b.start();
      await b.controller.during('no', () async => b.link.drop());
      b.link.onSend = (f) => f[0] == cmdGetScope ? const [] : answers(f);
      await b.start();
      await b.live(const Duration(seconds: 11));
      b.link.onSend = answers;
      await b.live(const Duration(minutes: 1));
      expect((radio.state(), b.controller.choice.scope), (('ost', true), 'ost'));
    });

    for (final asked in [true, false]) {
      test('a region set elsewhere while the radio was away is kept (${asked ? 'its first answer lost, then an advert' : 'at the start'})', () async {
        final b = bench(country: 'SE');
        b.controller.letRadioDecide();
        final radio = firmware(b, 'ost');
        final answers = b.link.onSend!;
        await b.start();
        await b.controller.during('no', () async => b.link.drop());
        answers(Uint8List.fromList(setScope('vgr'))); // another phone
        if (asked) b.link.onSend = (f) => f[0] == cmdGetScope ? const [] : answers(f);
        await b.start();
        if (asked) {
          await b.live(const Duration(seconds: 11));
          b.link.onSend = answers;
          final advert = b.controller.during('no', () async {});
          await b.live(const Duration(seconds: 20)); // the radio is asked when it has been quiet
          await advert;
        }
        await b.live(const Duration(minutes: 2));
        expect((radio.state(), b.controller.choice.scope), (('vgr', true), 'vgr'));
      });
    }

    for (final (who, choose) in <(String, void Function(ScopeController))>[
      ('a chosen region', (c) => c.chooseScope('ost')),
      ('the radio decides', (c) => c.letRadioDecide()),
      ('"Decide for me"', (_) {}),
    ]) {
      test('a give-back that is refused is tried once a minute, not more ($who)', () async {
        final b = bench(country: 'SE');
        b.controller.restoreVotes([vote('ost')]);
        choose(b.controller);
        final radio = firmware(b, 'ost');
        await b.start();
        await b.controller.during('no', () async => radio.refuse((f) => f[0] == cmdSetScope));
        await pumpEventQueue();
        b.link.sent.clear();
        await b.live(const Duration(minutes: 10));
        expect(b.sets, hasLength(10));
        expect(b.sets.toSet().map((f) => f[1]), everyElement('o'.codeUnitAt(0)));
      });
    }

    for (final decides in [true, false]) {
      final who = decides ? 'the radio decides' : '"Decide for me"';
      test('a link lost during an advert in a country without a region: the radio is not taken for a stock one ($who)', () async {
        final b = bench(country: 'DE');
        b.controller.restoreVotes([vote('ost')]);
        if (decides) b.controller.letRadioDecide();
        final radio = firmware(b, 'ost');
        await b.start();
        await b.controller.during(null, () async => b.link.drop());
        await pumpEventQueue();
        expect(radio.state(), (null, false)); // it answers with the code alone, as a stock radio does
        await b.start();
        expect((radio.state(), b.controller.radioCanDecide, b.controller.choice.scope), (('ost', true), true, 'ost'));
      });
    }

    /// The app ended while the radio is lent the country's region: the advert never comes to an end, and a new
    /// app meets the same radio with the same store.
    /// Both apps have heard of [region], as the kept votes see to.
    Future<(Bench, MemoryChatStore)> endedInAdvert(Bench b, String? lent, {bool decides = false, String region = 'ost'}) async {
      final store = MemoryChatStore();
      b.controller.restoreVotes([vote('ost')]);
      await KeptScopeDebts.attach(store, b.controller);
      await b.start();
      unawaited(b.controller.during(lent, () => Completer<void>().future).catchError((Object _) {}));
      await pumpEventQueue();
      final again = bench(country: b.controller.engine.countryCode)..link.onSend = b.link.onSend;
      again.controller.restoreVotes([vote(region)]);
      if (decides) again.controller.letRadioDecide();
      await KeptScopeDebts.attach(store, again.controller);
      return (again, store);
    }

    for (final decides in [true, false]) {
      for (final (country, lent) in [('SE', 'se'), ('DE', null)]) {
        test('the app ended in an advert to $lent: the radio gets its region back (${decides ? 'radio' : 'app'} decides)', () async {
          final b = bench(country: country);
          if (decides) b.controller.letRadioDecide();
          final radio = firmware(b, 'ost');
          final (again, store) = await endedInAdvert(b, lent, decides: decides);
          expect(radio.state(), (lent, false));
          await again.start();
          expect((radio.state(), again.controller.radioCanDecide), (('ost', true), true));
          expect(await store.setting(KeptScopeDebts.settingKey), isNull);
        });
      }
    }

    test('the app ended before the radio took the region: it is owed nothing', () async {
      final b = bench(country: 'SE');
      final radio = firmware(b, 'ost');
      radio.refuse((f) => f[0] == cmdSetScope);
      final (again, store) = await endedInAdvert(b, 'se', region: 'vgr');
      radio.refuse(null);
      radio.learn('vgr');
      await again.start();
      expect((radio.state(), again.controller.choice.scope), (('vgr', true), 'vgr'));
      expect(await store.setting(KeptScopeDebts.settingKey), isNull);
    });

    test('a region the owner chose wins over what the radio was owed when the app ended', () async {
      final b = bench(country: 'SE');
      final radio = firmware(b, 'ost');
      final (again, store) = await endedInAdvert(b, 'se');
      again.controller.chooseScope('vgr');
      await again.start();
      expect(radio.state(), ('vgr', false));
      expect(await store.setting(KeptScopeDebts.settingKey), isNull);
    });

    test('what a radio is owed is stored before it is lent the region, and gone after', () async {
      final b = bench(country: 'SE');
      final radio = firmware(b, 'ost');
      final states = <((String?, bool), int)>[];
      b.controller.restoreVotes([vote('ost')]);
      b.controller.keepDebts = () async => states.add((radio.state(), b.controller.debts.length));
      await b.start();
      await b.controller.during('se', () async {});
      await pumpEventQueue();
      expect(states, [(('ost', true), 1), (('ost', false), 0)]);
    });

    test('with no radio connected the work fails at once, and nothing is owed', () async {
      final b = bench(country: 'SE');
      var sent = false;
      await expectLater(b.controller.during('se', () async => sent = true), throwsA(isA<RadioNotStarted>()));
      expect((sent, b.controller.debts.length), (false, 0));
    });

    test('a store that never answers holds the advert up for two seconds, no more', () async {
      final b = bench(country: 'SE');
      final radio = firmware(b, 'ost');
      b.controller.keepDebts = () => Completer<void>().future;
      b.controller.restoreVotes([vote('ost')]);
      await b.start();
      var sent = false;
      await b.controller.during('se', () async => sent = true);
      await pumpEventQueue();
      expect((sent, radio.state()), (true, ('ost', true)));
    });

    test('another radio connected while the store wrote is lent nothing, and the advert is not sent', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      firmware(b, 'ost');
      await b.start();
      final writing = Completer<void>();
      b.controller.keepDebts = () => writing.future;
      var sent = false;
      final advert = b.controller.during('se', () async => sent = true);
      final failed = expectLater(advert, throwsA(isA<RadioLinkLost>()));
      await pumpEventQueue();
      b.link.drop();
      final other = firmware(b, 'vgr');
      final answer = b.link.onSend!;
      b.link.onSend = (f) => [
            for (final a in answer(f)) a[0] == 5 ? ([...a]..[4] ^= 0xff) : a, // the self info: another public key
          ];
      await b.start();
      writing.complete();
      await failed;
      await pumpEventQueue();
      expect((sent, other.state(), b.controller.debts.length), (false, ('vgr', true), 0));
    });

    test('a store that fails does not stop the advert, and the radio gets its region back', () async {
      final b = bench(country: 'SE');
      final radio = firmware(b, 'ost');
      b.controller.keepDebts = () async => throw StateError('disk full');
      b.controller.restoreVotes([vote('ost')]);
      await b.start();
      var sent = false;
      await b.controller.during('se', () async => sent = true);
      await pumpEventQueue();
      expect((sent, radio.state()), (true, ('ost', true)));
    });

    test('a link lost during an advert, another radio, then the first again: each keeps its own', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      final first = firmware(b, 'ost');
      final firstAnswers = b.link.onSend!;
      await b.start();
      await b.controller.during('no', () async => b.link.drop());
      final second = firmware(b, 'vgr');
      final secondAnswers = b.link.onSend!;
      b.link.onSend = (f) => f[0] == cmdAppStart ? [another] : secondAnswers(f);
      await b.start();
      await b.live(const Duration(minutes: 2));
      expect(second.state(), ('vgr', true));
      b.link.drop();
      b.link.onSend = firstAnswers;
      await b.start();
      expect((first.state(), second.state()), (('ost', true), ('vgr', true)));
    });

    test('a chosen region that could not be given back is tried again at each tick, until the radio takes it', () async {
      final b = bench(country: 'SE');
      b.controller.chooseScope('ost');
      final radio = firmware(b, 'ost');
      await b.start();
      await b.controller.during('se', () async => radio.refuse((f) => f[0] == cmdSetScope));
      await b.live(const Duration(minutes: 3));
      expect(radio.state(), ('se', false));
      radio.refuse(null);
      await b.live(const Duration(minutes: 1));
      expect(radio.state(), ('ost', false));
      final sent = b.sets.length;
      await b.live(const Duration(minutes: 5));
      expect(b.sets.length, sent);
    });

    test('a chosen region is set also on a radio that never says what it holds', () async {
      final b = bench(country: 'SE');
      b.controller.chooseScope('ost');
      b.onGet = [];
      await b.start();
      await b.live(const Duration(minutes: 3));
      expect(b.sets, [setScope('ost')]);
    });

    test('the region the radio had learned, chosen before it is connected, turns its learning off', () async {
      final b = bench(country: 'SE');
      b.controller.chooseScope('ost');
      final radio = firmware(b, 'ost');
      await b.start();
      expect(radio.state(), ('ost', false));
    });

    test('a give-back that waits when the link goes is not sent to the radio that comes next', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      firmware(b, 'ost');
      final answers = b.link.onSend!;
      await b.start();
      final advert = b.controller.during('no', () async {
        b.link.onSend = (_) => const []; // silence from here
        await b.session.request(Uint8List.fromList(const [cmdGetScope]), expect: const {28});
      });
      final failed = expectLater(advert, throwsA(isA<RadioException>()));
      await b.live(const Duration(seconds: 6)); // the answer is given up, the give-back waits for quiet
      await failed;
      b.link.drop();
      final second = firmware(b, 'vgr');
      final secondAnswers = b.link.onSend!;
      b.link.onSend = (f) => f[0] == cmdAppStart ? [another] : secondAnswers(f);
      b.link.sent.clear();
      final started = b.start();
      await b.live(const Duration(seconds: 12));
      await started;
      expect(b.sets, isEmpty);
      expect(second.state(), ('vgr', true));
      b.link.drop();
      b.link.onSend = answers;
      await b.start();
      expect(b.sets.first, setScope('ost'));
    });

    /// A learning radio is connected, then another whose first answer about its scope is lost. The
    /// answers after that are [answer]'s.
    Future<Bench> secondRadio(List<int> answer, {bool radioDecides = false}) async {
      final b = bench(country: 'SE');
      if (radioDecides) b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      await b.pass(const Duration(seconds: 5));
      var lost = true;
      b.link.onSend = (f) {
        if (f[0] != cmdGetScope) return b.answer(f);
        if (!lost) return [answer];
        lost = false;
        return const [];
      };
      b.link.sent.clear();
      await b.session.start();
      await pumpEventQueue();
      return b;
    }

    for (final radioDecides in [true, false]) {
      final who = radioDecides ? 'the radio decides' : '"Decide for me"';
      test('a stock radio after a learning one, its first answer lost, never gets <auto> ($who)', () async {
        final b = await secondRadio(scopeOnRadio(null), radioDecides: radioDecides);
        expect(b.sets, isEmpty); // nothing until the radio has said what it is
        await b.live(const Duration(minutes: 1)); // asked again at the next tick
        expect(b.controller.radioCanDecide, isFalse);
        expect(b.sets, [setScope('se')]);
      });
    }

    test('a learning radio after another, its first answer lost, is set to learn at the next tick', () async {
      final b = await secondRadio(pinned('vgr'), radioDecides: true);
      expect(b.sets, isEmpty);
      await b.live(const Duration(minutes: 1));
      expect(b.controller.radioCanDecide, isTrue);
      expect(b.sets.first, setScope('<auto>'));
    });

    test('a lost first answer is asked for again at the next tick behind the screen too, not after five minutes', () async {
      final b = bench(country: 'SE');
      holds(b, 'ost');
      await b.start();
      b.controller.inFront = false;
      final radio = b.link.onSend!;
      b.link.onSend = (f) => f[0] == cmdGetScope ? const [] : radio(f);
      await b.session.start();
      await pumpEventQueue();
      final asked = b.scopeCommands.where((f) => f[0] == cmdGetScope).length;
      await b.live(const Duration(seconds: 66)); // the tick, and the quiet after an answer that never came
      expect(b.scopeCommands.where((f) => f[0] == cmdGetScope).length, asked + 1);
    });

    test('"Ask the relays now" before the radio has said what it is: asked first, and a stock radio gets nothing', () async {
      final stock = await secondRadio(scopeOnRadio(null), radioDecides: true);
      final refused = expectLater(stock.controller.askRadios(), throwsStateError);
      await stock.live(const Duration(seconds: 11));
      await refused;
      expect(stock.sets, isEmpty);
      final learns = await secondRadio(learning('vgr'), radioDecides: true);
      final asked = learns.controller.askRadios();
      await learns.live(const Duration(seconds: 11));
      await asked;
      expect(learns.sets, [setScope('<auto>')]);
    });

    test('a region chosen after a refused give-back ends what is owed', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      final radio = b.link.onSend!;
      await b.controller.during('se', () async => b.link.onSend = (f) => f[0] == cmdSetScope ? [[1, 2]] : radio(f));
      await pumpEventQueue();
      b.link.onSend = radio;
      b.controller.chooseScope('test');
      await pumpEventQueue();
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.radio));
    });

    test('"Decide for me" gives a refused scope back too, before the radio learns again', () async {
      final b = bench(country: null);
      holds(b, null);
      await b.start();
      final radio = b.link.onSend!;
      await b.controller.during('se', () async => b.link.onSend = (f) => f[0] == cmdSetScope ? [[1, 2]] : radio(f));
      await pumpEventQueue();
      b.link.onSend = radio;
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice.scope, isNull);
      expect(b.sets.sublist(b.sets.length - 2), [[cmdSetScope], auto]);
    });

    test('a chosen region the radio refused back is sent once more', () async {
      final b = bench(country: 'SE');
      holds(b, null);
      await b.start();
      b.controller.chooseScope('ost');
      await pumpEventQueue();
      final radio = b.link.onSend!;
      var refuse = 0;
      await b.controller.during('se', () async => b.link.onSend = (f) => f[0] == cmdSetScope && refuse++ == 0 ? [[1, 2]] : radio(f));
      await pumpEventQueue();
      expect(refuse, 2);
      expect(b.sets.last, setScope('ost'));
    });

    test('a radio that holds the scope already is left as it is', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'se');
      await b.start();
      final sent = b.sets.length;
      var done = false;
      await b.controller.during('se', () async => done = true);
      await pumpEventQueue();
      expect((done, b.sets.length), (true, sent));
    });

    test('a radio that takes its scope back and then says nothing is not given it every minute', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      final radio = b.link.onSend!;
      await b.controller.during('se', () async => b.link.onSend = (f) => f[0] == cmdGetScope ? [[1, 2]] : radio(f));
      await pumpEventQueue();
      final sent = b.sets.length;
      await b.pass(const Duration(minutes: 10));
      expect(b.sets.length, sent);
    });

    test('a scope the radio learned since the last look is the one given back', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      holds(b, 'vgr');
      await b.controller.during('se', () async {});
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('vgr', ScopeSource.radio));
    });

    test('a radio that does not say what it holds is not given another scope, and the work is not done', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      final radio = b.link.onSend!, sent = b.sets.length;
      b.link.onSend = (f) => f[0] == cmdGetScope ? [[1, 2]] : radio(f);
      var done = false;
      await expectLater(b.controller.during('se', () async => done = true), throwsA(isA<RadioException>()));
      await pumpEventQueue();
      expect((done, b.sets.length), (false, sent));
    });

    test('it holds its scope again also when the work fails, and is then only told what is new', () async {
      final b = bench(country: 'SE');
      b.controller.letRadioDecide();
      holds(b, 'ost');
      await b.start();
      await expectLater(b.controller.during('se', () async => throw StateError('no')), throwsStateError);
      await pumpEventQueue();
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.radio));
      final sent = b.sets.length;
      b.controller.chooseScope('test');
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.sets.sublist(sent).where((f) => f.length > 1).map((f) => f[1]), isNot(contains('o'.codeUnitAt(0))), reason: 'given back once only');
    });

    test('a radio that does not answer the reading back keeps the choice, and nothing more is sent', () async {
      final b = bench(country: 'SE');
      b.onGet = [pinned('se')];
      await b.start();
      b.link.onSend = (f) => f[0] == cmdGetScope ? [[1, 2]] : b.answer(f);
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.sets, [auto, auto], reason: 'the first from "Decide for me" at the start; the radio said it was pinned');
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.radio));
    });
  });

  group('"Decide for me" on a radio that learns, and asking it again', () {
    List<int> learning(String? name) => [
      28, ...padded(name ?? '<auto>', 31), ...(name == null ? List.filled(16, 0) : scopeKey(name)), 1,
    ];
    final auto = setScope('<auto>');

    /// The radio's answers to "get scope", one after the other; the last one stays.
    void gets(Bench b, List<List<int>> answers) {
      b.link.onSend = (f) {
        if (f[0] != cmdGetScope) return b.answer(f);
        return [answers.length > 1 ? answers.removeAt(0) : answers.single];
      };
    }

    test('a radio with no scope is given the country\'s to start from, then <auto>', () async {
      final b = bench(country: 'SE')..onGet = [learning(null)];
      await b.start();
      expect(b.sets, [setScope('se'), auto]);
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
    });

    test('a scope the radio learned itself is the choice, from the radios nearby', () async {
      final b = bench(country: 'SE')..onGet = [learning(null)];
      await b.start();
      b.onGet = [learning('test')];
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.learned));
      expect(b.sets, [setScope('se'), auto], reason: 'nothing more is set while the radio learns');
    });

    test('the radio holding what it was given counts as the country\'s, not as learned', () async {
      final b = bench(country: 'SE')..onGet = [learning(null)];
      await b.start();
      b.onGet = [learning('se')];
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
    });

    test('a radio that dropped its learned scope (its three hours of silence) is given that scope again', () async {
      final b = bench(country: 'SE');
      gets(b, [learning(null), learning('se'), learning('test')]);
      await b.start();
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.learned));
      expect(b.sets, [setScope('se'), auto]);
      gets(b, [learning(null), learning('test')]);
      await b.pass(const Duration(minutes: 1));
      expect(b.sets, [setScope('se'), auto, setScope('test'), auto]);
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.learned));
    });

    test('asked every minute with the app in front, every five minutes behind it', () async {
      final b = bench(country: 'SE')..onGet = [learning('test')];
      await b.start();
      int gets() => b.scopeCommands.where((f) => f[0] == cmdGetScope).length;
      final first = gets();
      await b.pass(const Duration(minutes: 1));
      await b.pass(const Duration(minutes: 1));
      expect(gets(), first + 2);
      b.controller.inFront = false;
      for (var i = 0; i < 4; i++) {
        await b.pass(const Duration(minutes: 1));
      }
      expect(gets(), first + 2, reason: 'not yet five minutes behind');
      await b.pass(const Duration(minutes: 1));
      expect(gets(), first + 3);
      b.controller.inFront = true;
      await pumpEventQueue();
      expect(gets(), first + 4, reason: 'coming to the front asks at once');
    });

    test('an announcement the radio passes on has it asked at once', () async {
      final b = bench(country: 'SE')..onGet = [learning('test')];
      await b.start();
      final before = b.scopeCommands.length;
      await b.hear(announcement('jkp'));
      expect(b.scopeCommands.sublist(before), [[cmdGetScope]]);
    });

    for (final (moment, held) in [
      ('while the radio is given the new region', setScope('test')),
      ('while its learning is turned on again', auto),
      ('while it is asked what it holds', Uint8List.fromList([cmdGetScope])),
    ]) {
      test('a second relay heard $moment does not bring the old region back', () async {
        final b = bench(country: 'SE');
        String? holds;
        Uint8List? hold;
        Iterable<List<int>> radio(Uint8List f) {
          if (f[0] == cmdGetScope) return [learning(holds)];
          if (f[0] == cmdSetScope && !listEquals(f, auto)) holds = listEquals(f, setScope('test')) ? 'test' : 'se';
          return b.answer(f);
        }

        b.link.onSend = (f) {
          if (holds != 'se' && holds != 'test' || hold != null) return radio(f);
          // The read that the announcement itself asks for comes before the new region is given.
          final given = b.sets.any((s) => listEquals(s, setScope('test')));
          if (!given || !listEquals(f, held)) return radio(f);
          hold = f;
          return [];
        };
        await b.start();
        expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
        await b.hear(announcement('test'));
        expect(hold, isNotNull);
        await b.hear(announcement('test', repeater: 2));
        radio(hold!).forEach(b.link.fromRadio);
        await pumpEventQueue();
        expect(b.controller.choice, const ScopeChoice('test', ScopeSource.learned));
        expect([holds, b.controller.learnedRegion.$1], ['test', 'test']);
      });
    }

    test('a region given just before the learning failed to come on is given back when the choice does', () async {
      final b = bench(country: 'SE');
      String? holds;
      var refuses = false;
      b.link.onSend = (f) {
        if (f[0] == cmdGetScope) return [learning(holds)];
        if (f[0] != cmdSetScope) return b.answer(f);
        if (listEquals(f, auto)) return refuses ? [[1, 1]] : [ok];
        holds = listEquals(f, setScope('test')) ? 'test' : 'se';
        return [ok];
      };
      await b.start();
      refuses = true;
      b.controller.engine.adopt('test', phoneTime.millisecondsSinceEpoch);
      b.controller.restoreVotes(const []);
      await pumpEventQueue();
      expect(holds, 'test');
      refuses = false;
      b.controller.engine.adopt('se', phoneTime.millisecondsSinceEpoch);
      b.controller.restoreVotes(const []);
      await pumpEventQueue();
      expect(holds, 'se');
      expect(b.controller.choice.scope, 'se');
    });

    test('a radio that cannot learn is never asked again: stock firmware', () async {
      final b = bench(country: 'SE')..onGet = [scopeOnRadio('se')];
      await b.start();
      final before = b.scopeCommands.length;
      for (var i = 0; i < 6; i++) {
        await b.pass(const Duration(minutes: 1));
      }
      expect(b.scopeCommands.length, before);
    });

    test('a name chosen by the owner pins it, and the radio is not asked again', () async {
      final b = bench(country: 'SE')..onGet = [learning('test')];
      await b.start();
      b.controller.chooseScope('ost');
      await pumpEventQueue();
      expect(b.sets.last, setScope('ost'));
      final before = b.scopeCommands.length;
      for (var i = 0; i < 6; i++) {
        await b.pass(const Duration(minutes: 1));
      }
      expect(b.scopeCommands.length, before);
    });

    test('a radio that does not answer a later question keeps what was known, and nothing is set', () async {
      final b = bench(country: 'SE')..onGet = [learning(null)];
      await b.start();
      b.onGet = [learning('test')];
      await b.pass(const Duration(minutes: 1));
      final sets = b.sets.length;
      b.link.onSend = (f) => f[0] == cmdGetScope ? [[1, 2]] : b.answer(f);
      await b.pass(const Duration(minutes: 1));
      await b.pass(seconds * 30);
      expect(b.sets.length, sets);
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.learned));
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.sets.length, sets, reason: 'still known to learn: nothing to turn on');
    });
  });

  group('a learned scope the radio says it holds at a start (NEWCOMER-APP-16)', () {
    List<int> learning(String? name) => [
      28, ...padded(name ?? '<auto>', 31), ...(name == null ? List.filled(16, 0) : scopeKey(name)), 1,
    ];
    final auto = setScope('<auto>');

    void gets(Bench b, List<List<int>> answers) {
      b.link.onSend = (f) {
        if (f[0] != cmdGetScope) return b.answer(f);
        return [answers.length > 1 ? answers.removeAt(0) : answers.single];
      };
    }

    test('with no vote for it in the app is not believed: the country\'s is given, then <auto>', () async {
      final b = bench(country: 'SE');
      gets(b, [learning('test'), learning('se')]);
      await b.start();
      expect(b.sets, [setScope('se'), auto]);
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
    });

    test('with no vote and no country is cleared before <auto>: <auto> alone would keep it', () async {
      final b = bench();
      gets(b, [learning('test'), learning(null)]);
      await b.start();
      expect(b.sets, [[cmdSetScope], auto]);
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.none));
    });

    test('with a vote kept from before a restart is believed, and nothing is set', () async {
      final b = bench(country: 'SE')..onGet = [learning('test')];
      final now = phoneTime.millisecondsSinceEpoch;
      b.controller.restoreVotes([HeardVote('01020304', 'test', 5, now - 60 * 1000)]);
      await b.start();
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.learned));
      expect(b.sets, isEmpty);
    });

    test('with only a vote older than the vote window is not believed', () async {
      final b = bench(country: 'SE')..onGet = [learning('test')];
      final now = phoneTime.millisecondsSinceEpoch;
      b.controller.restoreVotes([HeardVote('01020304', 'test', 5, now - 31 * 60 * 1000)]);
      await b.start();
      expect(b.sets, [setScope('se'), auto]);
    });

    test('learned again by the radio after it was given the country\'s is believed', () async {
      final b = bench(country: 'SE');
      gets(b, [learning('test'), learning('se'), learning('test')]);
      await b.start();
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.learned));
      expect(b.sets, [setScope('se'), auto], reason: 'given once: the radio learning it again is its own');
    });

    test('a radio that refuses the country\'s keeps the doubt: its scope is still not believed', () async {
      final b = bench(country: 'SE')..onGet = [learning('test')];
      b.onSet = [[1, 6]];
      await b.start();
      expect(b.sets, [setScope('se')]);
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
    });
  });

  group('the region kept across a restart, dropped on evidence only (operator 2026-12-19)', () {
    List<int> learning(String? name) => [
      28, ...padded(name ?? '<auto>', 31), ...(name == null ? List.filled(16, 0) : scopeKey(name)), 1,
    ];
    final auto = setScope('<auto>');
    final now = phoneTime.millisecondsSinceEpoch;
    const day = 24 * 60 * 60 * 1000;

    void gets(Bench b, List<List<int>> answers) {
      b.link.onSend = (f) {
        if (f[0] != cmdGetScope) return b.answer(f);
        return [answers.length > 1 ? answers.removeAt(0) : answers.single];
      };
    }

    test('kept from two days ago it is in use at once, and the radio is given it at the start', () async {
      final b = bench(country: 'SE');
      b.controller.restoreLearned('jkp', now - 2 * day);
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
      await b.start();
      expect(b.sets, [setScope('jkp')]);
      expect(b.controller.learnedRegion, ('jkp', now - 2 * day));
    });

    test('a learning radio that holds the kept region is believed, and nothing is set', () async {
      final b = bench(country: 'SE')..onGet = [learning('jkp')];
      b.controller.restoreLearned('jkp', now - 2 * day);
      await b.start();
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
      expect(b.sets, isEmpty);
    });

    test('a learning radio that holds another region is given the kept one to start from, then <auto>', () async {
      final b = bench(country: 'SE');
      gets(b, [learning('test'), learning('jkp')]);
      b.controller.restoreLearned('jkp', now - 2 * day);
      await b.start();
      expect(b.sets, [setScope('jkp'), auto]);
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
    });

    test('a fresh majority for another region replaces it', () async {
      final b = bench(country: 'SE');
      b.controller.restoreLearned('jkp', now - 2 * day);
      await b.start();
      await b.hear(announcement('ost'));
      expect(b.controller.choice, const ScopeChoice('ost', ScopeSource.learned));
      expect(b.controller.learnedRegion.$1, 'ost');
    });

    test('two sends no repeater passes on, while relays are heard, drop it to the country\'s and block it for 30 minutes', () async {
      final b = bench(country: 'SE');
      b.controller.restoreLearned('jkp', now - 2 * day);
      await b.start();
      await b.hear(relay);
      await b.unrepeatedMessage();
      expect(b.controller.choice.scope, 'jkp', reason: 'one miss');
      await b.unrepeatedMessage();
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
      expect(b.controller.learnedRegion, (null, null), reason: 'nothing kept for the next restart');
      expect(b.sets, [setScope('jkp'), setScope('se')]);
      await b.hear(announcement('jkp'));
      expect(b.controller.choice.scope, 'se', reason: 'not taken again within 30 minutes');
      b.controller.restoreLearned('jkp', now);
      expect(b.controller.choice.scope, 'se');
    });

    test('the region a learning radio holds, kept from before (the `test` case), is dropped by two unrepeated sends: the country\'s, then <auto>', () async {
      final b = bench(country: 'SE');
      // The radio holds `test` all along: also after it was given the country's, as if it learned it again.
      b.onGet = [learning('test')];
      b.controller.restoreLearned('test', now - 2 * day);
      await b.start();
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.learned));
      expect(b.sets, isEmpty);
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.sets, [setScope('se'), auto], reason: 'given the country\'s, and asked once');
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country), reason: 'not believed for 30 minutes');
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('se', ScopeSource.country));
    });

    test('with no country the dropped region is cleared before <auto>', () async {
      final b = bench()..onGet = [learning('test')];
      b.controller.restoreLearned('test', now - 2 * day);
      await b.start();
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.sets, [[cmdSetScope], auto]);
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.none));
    });

    test('a region the radio learned in this session, dropped with no country, is cleared before <auto>', () async {
      final b = bench();
      gets(b, [learning(null), learning('jkp')]);
      await b.start();
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
      expect(b.sets, isEmpty);
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.sets, [[cmdSetScope], auto]);
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.none));
    });

    test('a region the radio learned in this session is kept like one the app learned', () async {
      final b = bench(country: 'SE');
      gets(b, [learning(null), learning('jkp')]);
      await b.start();
      await b.pass(const Duration(minutes: 1));
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
      expect(b.controller.learnedRegion.$1, 'jkp');
    });

    test('sends no repeater passes on drop nothing while no relay was heard in 10 minutes', () async {
      final b = bench(country: 'SE');
      b.controller.restoreLearned('jkp', now - 2 * day);
      await b.start();
      await b.hear(relay);
      await b.pass(const Duration(minutes: 11));
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
    });

    test('sends with a group\'s own region say nothing about the region in use', () async {
      final b = bench(country: 'SE');
      b.controller.regionsOfGroups((_) => const GroupRegionInUse('ost', GroupRegionWhy.name));
      b.controller.restoreLearned('jkp', now - 2 * day);
      await b.start();
      await b.hear(relay);
      await b.unrepeatedMessage();
      await b.unrepeatedMessage();
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
    });
  });

  group('asking the radios now (operator 2026-12-19)', () {
    List<int> learning(String? name) => [
      28, ...padded(name ?? '<auto>', 31), ...(name == null ? List.filled(16, 0) : scopeKey(name)), 1,
    ];
    final auto = setScope('<auto>');

    test('sends <auto> once, reads the radio at once, and again 30 and 65 seconds later', () async {
      final b = bench(country: 'SE', tick: const Duration(hours: 1))..onGet = [learning(null)];
      await b.start();
      b.controller.letRadioDecide();
      await pumpEventQueue();
      expect(b.controller.radioLearns, isTrue);
      final before = b.scopeCommands.length;
      await b.controller.askRadios();
      await pumpEventQueue();
      expect(b.scopeCommands.sublist(before), [auto, [cmdGetScope]]);
      b.onGet = [learning('jkp')];
      await b.pass(seconds * 29);
      expect(b.controller.choice, const ScopeChoice(null, ScopeSource.radio));
      await b.pass(seconds);
      expect(b.controller.choice, const ScopeChoice('jkp', ScopeSource.radio));
      await b.pass(seconds * 35);
      expect(b.scopeCommands.sublist(before), [auto, [cmdGetScope], [cmdGetScope], [cmdGetScope]]);
    });

    test('a radio that refuses it, or a session that is not started, fails with the radio\'s reason', () async {
      final b = bench(country: 'SE')..onGet = [learning(null)];
      await b.start();
      b.onSet = [[1, 6]];
      await expectLater(b.controller.askRadios(), throwsA(isA<RadioRefused>()));
      b.link.drop();
      await pumpEventQueue();
      await expectLater(b.controller.askRadios(), throwsA(isA<RadioNotStarted>()));
    });

    test('not while the app chooses alone: stock firmware or the owner\'s region; nothing is sent', () async {
      final b = bench(country: 'SE')..onGet = [scopeOnRadio('se')];
      await b.start();
      expect(b.controller.radioLearns, isFalse);
      final sent = b.link.sent.length;
      await expectLater(b.controller.askRadios(), throwsA(isA<StateError>()));
      final l = bench(country: 'SE')..onGet = [learning('se')];
      await l.start();
      l.controller.chooseScope('ost');
      await pumpEventQueue();
      expect(l.controller.radioLearns, isFalse);
      await expectLater(l.controller.askRadios(), throwsA(isA<StateError>()));
      expect(b.link.sent.length, sent);
    });
  });

  group('a group\'s own region (NEWCOMER-APP-15)', () {
    /// Command 54 with a region's key, with no key (the default again), and for no scope.
    List<int> sendScope(String name) => [cmdSendScope, 0, ...scopeKey(name)];
    const scopeBack = [cmdSendScope, 0];
    const noScope = [cmdSendScope, 1];

    /// What went to the radio for sending, in order: command 54 as it is, a send by its word.
    List<Object> sends(Bench b) => [
      for (final f in b.link.sent)
        if (f[0] == cmdSendScope) f.toList() else if (f[0] == cmdSendChannel) 'group' else if (f[0] == cmdSendDirect) 'person',
    ];

    Future<Bench> started(GroupRegionInUse Function() region, {String? country = 'SE'}) async {
      final b = bench(country: country);
      b.controller.regionsOfGroups((_) => region());
      await b.start();
      return b;
    }

    Future<void> sendInGroup(Bench b) async {
      b.outbox.sendChannel(slot, 'hej');
      await pumpEventQueue();
    }

    test('a region other than the app\'s: set just before the send, the default back right after', () async {
      final b = await started(() => const GroupRegionInUse('se-jkp', GroupRegionWhy.name));
      await sendInGroup(b);
      expect(sends(b), [sendScope('se-jkp'), 'group', scopeBack]);
      expect(b.sets, [setScope('se')], reason: 'the radio\'s default is the app\'s all the time');
    });

    test('the retry of a message nobody repeated carries the group\'s region too', () async {
      final b = await started(() => const GroupRegionInUse('se-jkp', GroupRegionWhy.chosen));
      await b.unrepeatedMessage();
      expect(sends(b), [sendScope('se-jkp'), 'group', scopeBack, sendScope('se-jkp'), 'group', scopeBack]);
    });

    test('the region the app uses anyway, or the app\'s own: nothing more is sent', () async {
      for (final region in [const GroupRegionInUse('se', GroupRegionWhy.name), const GroupRegionInUse.app()]) {
        final b = await started(() => region);
        await sendInGroup(b);
        expect(sends(b), ['group'], reason: '$region');
      }
    });

    test('no region while the app has one: sent with none, then the default back', () async {
      final b = await started(() => const GroupRegionInUse(null, GroupRegionWhy.chosen));
      await sendInGroup(b);
      expect(sends(b), [noScope, 'group', scopeBack]);
    });

    test('no region while the app has none either: nothing more is sent', () async {
      final b = await started(() => const GroupRegionInUse(null, GroupRegionWhy.chosen), country: null);
      await sendInGroup(b);
      expect(sends(b), ['group']);
    });

    test('a radio that refuses the region sends the message with its default, and nothing is taken back', () async {
      final b = await started(() => const GroupRegionInUse('se-jkp', GroupRegionWhy.name));
      b.onSendScope = [[1, 6]];
      final states = <DeliveryState>[];
      b.outbox.updates.listen((m) => states.add(m.state));
      await sendInGroup(b);
      expect(sends(b), [sendScope('se-jkp'), 'group']);
      expect(states, [DeliveryState.sending, DeliveryState.sent]);
    });

    test('a default that could not be taken back is taken back before the next send, of any kind', () async {
      var region = const GroupRegionInUse('se-jkp', GroupRegionWhy.name);
      final b = await started(() => region);
      var backs = 0;
      b.link.onSend = (f) {
        if (f[0] == cmdSendScope && f.length == 2 && f[1] == 0 && backs++ == 0) return [[1, 6]];
        return b.answer(f);
      };
      await sendInGroup(b);
      region = const GroupRegionInUse.app();
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      expect(sends(b), [sendScope('se-jkp'), 'group', scopeBack, scopeBack, 'person']);
    });

    test('a message to a person right after one in the group waits until the default is back', () async {
      final b = await started(() => const GroupRegionInUse('se-jkp', GroupRegionWhy.name));
      b.outbox.sendChannel(slot, 'hej');
      b.outbox.sendDirect(ada, 'hej');
      await pumpEventQueue();
      expect(sends(b), [sendScope('se-jkp'), 'group', scopeBack, 'person']);
    });

    test('two messages in two groups do not mix their regions', () async {
      final regions = [const GroupRegionInUse('se-jkp', GroupRegionWhy.name), const GroupRegionInUse('ost', GroupRegionWhy.chosen)];
      var next = 0;
      final b = bench(country: 'SE');
      b.controller.regionsOfGroups((_) => regions[next++ % 2]);
      await b.start();
      b.outbox.sendChannel(slot, 'hej');
      b.outbox.sendChannel(slot, 'hopp');
      await pumpEventQueue();
      expect(sends(b), [sendScope('se-jkp'), 'group', scopeBack, sendScope('ost'), 'group', scopeBack]);
    });

    test('when the radio decides, the group\'s region still wins for its messages', () async {
      final b = bench(country: 'SE');
      b.controller.regionsOfGroups((_) => const GroupRegionInUse('se-jkp', GroupRegionWhy.name));
      b.onGet = [[28, ...padded('test', 31), ...scopeKey('test'), 1]];
      b.controller.letRadioDecide();
      await b.start();
      expect(b.controller.choice, const ScopeChoice('test', ScopeSource.radio));
      await sendInGroup(b);
      expect(sends(b), [sendScope('se-jkp'), 'group', scopeBack]);
    });
  });

  test('a controller that is put away sets nothing more', () async {
    final b = bench();
    await b.start();
    await b.controller.dispose();
    await b.hear(announcement('jkp'));
    expect(b.sets, isEmpty);
  });
}
