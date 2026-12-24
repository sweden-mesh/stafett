import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/firstrun/nearby_hello.dart';

import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show setScope;
import 'setup_advert_test.dart' show Setup;
import 'support.dart';

/// Waits for [asked] while the time passes: for a silent radio's answer, and for the pause the app
/// makes after a silence before it asks the radio anything again.
Future<HelloOutcome> _inTime(Setup s, Future<HelloOutcome> asked) async {
  HelloOutcome? told;
  asked.then((t) => told = t).ignore();
  for (var i = 0; told == null && i < 20; i++) {
    await pumpEventQueue();
    s.timers.elapse(const Duration(seconds: 5));
  }
  return told ?? (throw StateError('no outcome in 100 s'));
}

void main() {
  group('"Tell people nearby I am here"', () {
    NearbyHello hello(Setup s, {bool enabled = true}) => NearbyHello(enabled: enabled);

    test('is not sent while the switch is off', () async {
      final s = await Setup.open();
      expect(await hello(s, enabled: false).send(s.app), HelloOutcome.switchedOff);
      await s.settle();
      expect(s.adverts, 0);
    });

    test('is one advert with no hop and no scope: command 7 with 0, and nothing around it', () async {
      final s = await Setup.open();
      final before = s.onAir.length;
      expect(await hello(s).send(s.app), HelloOutcome.sent);
      await s.settle();
      expect(s.onAir.sublist(before), [
        [cmdSelfAdvert, 0],
      ], reason: '0 reaches direct neighbours only; 1 would be a flood');
    });

    test('has no waiting time: every tap sends one', () async {
      final s = await Setup.open();
      final h = hello(s);
      for (var i = 0; i < 3; i++) {
        expect(await h.send(s.app), HelloOutcome.sent);
      }
      expect(s.adverts, 3);
    });

    test('a radio that refuses: refused, not silent, and the next tap may try at once', () async {
      final s = await Setup.open(radio: SetupRadio()..refuseAdvert = true);
      final h = hello(s);
      expect(await h.send(s.app), HelloOutcome.refused);
      s.radio.refuseAdvert = false;
      expect(await h.send(s.app), HelloOutcome.sent);
    });

    test('a radio that says nothing may have sent it: unsure, and the next tap may try', () async {
      final s = await Setup.open(radio: SetupRadio()..advertUnanswered = true);
      final h = hello(s);
      expect(await _inTime(s, h.send(s.app)), HelloOutcome.unsure);
      s.radio.advertUnanswered = false;
      expect(await _inTime(s, h.send(s.app)), HelloOutcome.sent);
    });

    test('a connection that goes off before the answer: unsure', () async {
      final s = await Setup.open(radio: SetupRadio()..advertUnanswered = true);
      final told = hello(s).send(s.app);
      await pumpEventQueue();
      s.link.drop();
      expect(await told, HelloOutcome.unsure);
      expect(s.adverts, 1);
    });

    test('a radio that is not started: failed, and nothing is sent', () async {
      final s = await Setup.open(connect: false);
      expect(await hello(s).send(s.app), HelloOutcome.failed);
      expect(s.adverts, 0);
    });

    test('a second tap while the first is going out gets its outcome, and one advert goes out', () async {
      final s = await Setup.open();
      final h = hello(s);
      expect(await Future.wait([h.send(s.app), h.send(s.app)]), [HelloOutcome.sent, HelloOutcome.sent]);
      expect(s.adverts, 1);
    });
  });

  group('"Tell people far away I am here"', () {
    NearbyHello hello(Setup s, {bool enabled = true}) => NearbyHello(enabled: enabled);

    test('is not sent while the switch is off, and the scope is left alone', () async {
      final s = await Setup.open();
      final before = s.onAir.length;
      expect(await hello(s, enabled: false).sendToAll(s.app), HelloOutcome.switchedOff);
      await s.settle();
      expect(s.onAir.length, before);
    });

    test('is one flood with the country\'s scope, and the radio gets the scope in use back', () async {
      final s = await Setup.open();
      s.app.scope.chooseScope('se-jkp');
      await s.settle();
      final before = s.onAir.length;
      expect(await hello(s).sendToAll(s.app), HelloOutcome.sent);
      await s.settle();
      expect(s.onAir.sublist(before), [
        setScope('se'),
        [cmdSelfAdvert, 1],
        setScope('se-jkp'),
      ], reason: 'a county\'s scope would not reach the whole mesh; 1 is a flood');
    });

    test('takes the country\'s scope also when a county\'s was learned from the relays nearby', () async {
      final s = await Setup.open();
      s.app.scope.restoreLearned('se-jkp', phoneTime.millisecondsSinceEpoch ~/ 1000);
      await s.settle();
      expect(s.app.scope.automaticScope, 'se-jkp', reason: 'it is the one in use');
      final before = s.onAir.length;
      expect(await hello(s).sendToAll(s.app), HelloOutcome.sent);
      expect(s.onAir.sublist(before, before + 2), [
        setScope('se'),
        [cmdSelfAdvert, 1],
      ]);
    });

    test('goes out with no scope where the country table has none', () async {
      final s = await Setup.open(country: 'US');
      final before = s.onAir.length;
      expect(await hello(s).sendToAll(s.app), HelloOutcome.sent);
      expect(s.radio.scope, isNull);
      expect(s.onAir.sublist(before), [
        [cmdSelfAdvert, 1],
      ], reason: 'the radio holds none already and is left as it is');
    });

    test('has no waiting time, and goes beside a nearby one', () async {
      final s = await Setup.open();
      final h = hello(s);
      expect(await h.sendToAll(s.app), HelloOutcome.sent);
      expect(await h.sendToAll(s.app), HelloOutcome.sent);
      expect(s.adverts, 2);
      expect(await Future.wait([h.send(s.app), h.sendToAll(s.app)]), [HelloOutcome.sent, HelloOutcome.sent]);
      expect(s.adverts, 4, reason: 'the one does not stand in for the other');
    });

    test('a second tap while the first is going out gets its outcome, and one advert goes out', () async {
      final s = await Setup.open();
      final h = hello(s);
      final both = [h.sendToAll(s.app), h.sendToAll(s.app)];
      expect(await Future.wait(both), [HelloOutcome.sent, HelloOutcome.sent]);
      expect(s.adverts, 1);
    });

    test('a radio that does not take the scope: refused, no advert, and the next tap may try', () async {
      final s = await Setup.open(radio: SetupRadio()..refuseScope = true);
      final h = hello(s);
      expect(await h.sendToAll(s.app), HelloOutcome.refused);
      expect(s.adverts, 0);
      s.radio.refuseScope = false;
      expect(await h.sendToAll(s.app), HelloOutcome.sent);
    });

    test('a radio that says nothing to the advert: unsure; to the scope: failed, for no advert was asked for', () async {
      final s = await Setup.open(radio: SetupRadio()..advertUnanswered = true);
      expect(await _inTime(s, hello(s).sendToAll(s.app)), HelloOutcome.unsure);
      final adverts = s.adverts;
      s.link.onSend = (_) => const [];
      expect(await _inTime(s, hello(s).sendToAll(s.app)), HelloOutcome.failed);
      expect(s.adverts, adverts);
    });

    test('a radio that refuses the advert: refused, and it gets the scope in use back', () async {
      final s = await Setup.open(radio: SetupRadio()..refuseAdvert = true);
      s.app.scope.chooseScope('se-jkp');
      await s.settle();
      expect(await hello(s).sendToAll(s.app), HelloOutcome.refused);
      await s.settle();
      expect(s.radio.scope, 'se-jkp');
    });

    test('a radio that is not started: failed, and nothing is sent', () async {
      final s = await Setup.open(connect: false);
      expect(await hello(s).sendToAll(s.app), HelloOutcome.failed);
      expect(s.link.sent, isEmpty);
    });
  });
}
