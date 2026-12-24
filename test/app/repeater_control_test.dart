import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/repeater_control.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/radio/contact.dart';

import '../radio/support.dart';
import 'app_state_test.dart' show bench;
import 'fake_repeater.dart';

Contact repeaterContact(int seed, {String name = 'SE-JKG-Ängsmark'}) =>
    Contact.parse(Uint8List.fromList(contactFrame(seed: seed, name: name, type: 2, pathLength: 0)));

void main() {
  moreTests();
  outOfReachTests();
  group('login', () {
    test('the admin password: owner; the command is 26 with the whole key and the password', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      final far = FakeRepeater(mast.publicKey);
      b.radio.before = far.answer;
      expect(await b.app.remote.login(mast, 'hemligt'), LoginResult.owner);
      final sent = b.link.sent.last;
      expect(sent[0], 26);
      expect(sent.sublist(1, 33), mast.publicKey);
      expect(far.logins, ['hemligt']);
    });

    test('a wrong password, and a guest\'s, are refused', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      final far = FakeRepeater(mast.publicKey, guestPassword: 'gäst');
      b.radio.before = far.answer;
      expect(await b.app.remote.login(mast, 'fel'), LoginResult.refused);
      expect(await b.app.remote.login(mast, 'gäst'), LoginResult.refused);
    });

    test('an answer about another repeater is not this one\'s', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      final other = FakeRepeater(repeaterContact(80).publicKey);
      // The radio relays this login, and a push for another repeater comes back.
      b.radio.before = (f) => f[0] == 26 ? [[6, 0, 1, 2, 3, 4, ...u32(1000)], [0x85, 1, ...other.prefix, 0, 0, 0, 0, 3, 1]] : null;
      final result = b.app.remote.login(mast, 'hemligt');
      await pumpEventQueue();
      b.timers.elapse(const Duration(seconds: 11));
      expect(await result, LoginResult.noAnswer);
    });

    test('no answer: noAnswer once the radio\'s estimate and 10 s have passed, not before', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      final far = FakeRepeater(mast.publicKey)..silent = true;
      b.radio.before = far.answer;
      var done = false;
      final result = b.app.remote.login(mast, 'hemligt').whenComplete(() => done = true);
      await pumpEventQueue();
      b.timers.elapse(const Duration(seconds: 12, milliseconds: 900));
      await pumpEventQueue();
      expect(done, isFalse);
      b.timers.elapse(const Duration(milliseconds: 200));
      expect(await result, LoginResult.noAnswer);
    });

    test('a radio that refuses to send it: noAnswer', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      b.radio.before = (f) => f[0] == 26 ? [[1, 2]] : null;
      expect(await b.app.remote.login(mast, 'hemligt'), LoginResult.noAnswer);
    });
  });
}

void outOfReachTests() {
  group('out of reach (NEWCOMER-APP-33)', () {
    test('no link: a login fails at once as out of reach, and nothing is sent', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      b.radio.before = FakeRepeater(mast.publicKey).answer;
      b.link.drop(LinkFault.outOfRange);
      await pumpEventQueue();
      final before = b.link.sent.length;
      expect(await b.app.remote.login(mast, 'hemligt'), LoginResult.outOfReach);
      expect(b.link.sent.length, before);
    });

    test('the link going off during the wait ends a login then, as out of reach', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      b.radio.before = (FakeRepeater(mast.publicKey)..silent = true).answer;
      var result = LoginResult.owner;
      var done = false;
      unawaited(b.app.remote.login(mast, 'hemligt').then((r) {
        result = r;
        done = true;
      }));
      await pumpEventQueue();
      expect(done, isFalse);
      b.link.drop(LinkFault.outOfRange);
      await pumpEventQueue();
      expect(done, isTrue);
      expect(result, LoginResult.outOfReach);
    });

    test('a radio that never takes the request is out of reach, not "no answer"', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      b.radio.before = (f) => f[0] == 26 ? const [] : null;
      final result = b.app.remote.login(mast, 'hemligt');
      await pumpEventQueue();
      b.timers.elapse(const Duration(seconds: 6));
      expect(await result, LoginResult.outOfReach);
    });

    test('status and a command line: null with outOfReach when the link goes, null without it when the repeater is silent', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      b.radio.before = (FakeRepeater(mast.publicKey)..silent = true).answer;
      final silent = b.app.remote.status(mast);
      await pumpEventQueue();
      b.timers.elapse(const Duration(seconds: 14));
      expect(await silent, isNull);
      expect(b.app.remote.outOfReach, isFalse);

      final line = b.app.remote.command(mast, 'ver');
      await pumpEventQueue();
      b.link.drop(LinkFault.outOfRange);
      await pumpEventQueue();
      expect(await line, isNull);
      expect(b.app.remote.outOfReach, isTrue);
      expect(await b.app.remote.status(mast), isNull, reason: 'no link: at once, with no time passing');
      expect(b.app.remote.outOfReach, isTrue);
    });

    test('the link going off during a status wait ends it then', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      b.radio.before = (FakeRepeater(mast.publicKey)..silent = true).answer;
      var done = false;
      final result = b.app.remote.status(mast).whenComplete(() => done = true);
      await pumpEventQueue();
      b.link.drop(LinkFault.outOfRange);
      await pumpEventQueue();
      expect(done, isTrue);
      expect(await result, isNull);
      expect(b.app.remote.outOfReach, isTrue);
    });
  });
}

void moreTests() {
  group('status', () {
    test('command 27 with the key; the push read as RepeaterStats', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      final far = FakeRepeater(mast.publicKey);
      b.radio.before = far.answer;
      final status = (await b.app.remote.status(mast))!;
      expect(b.link.sent.last.sublist(0, 33), [27, ...mast.publicKey]);
      expect(status.batteryMv, 4120);
      expect(status.noiseFloor, -112);
      expect(status.lastRssi, -98);
      expect(status.packetsHeard, 18342);
      expect(status.packetsSent, 4117);
      expect(status.airtimeSent, const Duration(seconds: 4320));
      expect(status.uptime, const Duration(days: 6, hours: 3));
      expect(status.errors, 2);
      expect(status.lastSnr, 6.25);
      expect(status.airtimeHeard, const Duration(seconds: 34800));
    });

    test('an older repeater\'s shorter status leaves the rest unknown', () {
      final status = RepeaterStatus.parse(Uint8List.fromList(statsBytes().sublist(0, 24)));
      expect(status.errors, isNull);
      expect(status.lastSnr, isNull);
      expect(status.airtimeHeard, isNull);
    });

    test('no answer: null after the wait', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      b.radio.before = (FakeRepeater(mast.publicKey)..silent = true).answer;
      final result = b.app.remote.status(mast);
      await pumpEventQueue();
      b.timers.elapse(const Duration(seconds: 14));
      expect(await result, isNull);
    });
  });

  group('command line and neighbours', () {
    test('a line goes as CLI data to the key\'s first 6 bytes, with a time that is not 0, and its answer comes back', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      final far = FakeRepeater(mast.publicKey, waiting: b.radio.waiting)..console['ver'] = 'v1.11.0 (Build: 1 Dec 2026)';
      b.radio.before = far.answer;
      expect(await b.app.remote.command(mast, 'ver'), 'v1.11.0 (Build: 1 Dec 2026)');
      final frame = b.link.sent.firstWhere((f) => f[0] == 2);
      expect(frame[1], 1, reason: 'CLI data');
      expect(frame.sublist(7, 13), mast.publicKey.sublist(0, 6));
      expect(ByteData.sublistView(frame).getUint32(3, Endian.little), isNot(0));
      expect(b.app.inbox.dropped, 0);
    });

    test('neighbours, strongest first, the SNR in quarter dB; -none- is none', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      final far = FakeRepeater(mast.publicKey, waiting: b.radio.waiting)
        ..console['neighbors'] = 'e6b1e07c:18000:-36\nf415473d:120:45\nbad line\ncd28d864:1860:-11';
      b.radio.before = far.answer;
      final all = (await b.app.remote.neighbours(mast))!;
      expect(all.map((n) => n.keyStart), ['f415473d', 'cd28d864', 'e6b1e07c']);
      expect(all.first.snr, 11.25);
      expect(all.first.heardAgo, const Duration(minutes: 2));
      far.console['neighbors'] = '-none-';
      expect(await b.app.remote.neighbours(mast), isEmpty);
    });

    test('no answer on the command line: null', () async {
      final b = await bench();
      final mast = repeaterContact(40);
      b.radio.before = (FakeRepeater(mast.publicKey)..silent = true).answer;
      final result = b.app.remote.command(mast, 'ver');
      await pumpEventQueue();
      b.timers.elapse(const Duration(seconds: 14));
      expect(await result, isNull);
    });
  });
}
