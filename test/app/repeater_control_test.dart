import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/repeater_control.dart';
import 'package:stafett/src/radio/contact.dart';

import '../radio/support.dart';
import 'app_state_test.dart' show bench;
import 'fake_repeater.dart';

Contact repeaterContact(int seed, {String name = 'SE-JKG-Hästskon'}) =>
    Contact.parse(Uint8List.fromList(contactFrame(seed: seed, name: name, type: 2, pathLength: 0)));

void main() {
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
