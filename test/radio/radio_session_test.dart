import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/device_info.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/radio/radio_session.dart';
import 'package:stafett/src/radio/self_info.dart';

import 'support.dart';

void main() {
  test('start asks what the device is, then who it is, then sets the clock, in that order', () async {
    final (link, session) = await started();
    expect(link.sent.map((f) => f[0]), [cmdDeviceQuery, cmdAppStart, cmdSetTime]);
    expect(link.sent[0].length, 2);
    expect(link.sent[1].length, greaterThanOrEqualTo(8), reason: 'the firmware ignores a shorter app start');
    expect(utf8.decode(link.sent[1].sublist(8)), contains('Stafett'));
    expect(session.isStarted, isTrue);
  });

  test('every field of the device info is read from its place', () async {
    final (_, session) = await started();
    final info = session.deviceInfo!;
    expect(info.firmwareVersionCode, 14);
    expect(info.maxContacts, 350, reason: 'the frame carries half');
    expect(info.maxChannels, 40);
    expect(info.buildDate, '14 Aug 2026');
    expect(info.model, 'Heltec V3');
    expect(info.version, 'v1.17.1');
    expect(info.repeats, isTrue);
    expect(info.pathHashMode, 2);
  });

  test('every field of the self info is read from its place', () async {
    final (_, session) = await started();
    final info = session.selfInfo!;
    expect(info.advertType, 1);
    expect(info.txPower, -2, reason: 'signed');
    expect(info.maxTxPower, 22);
    expect(info.publicKey, publicKey);
    expect(info.latitude, closeTo(57.782614, 1e-9));
    expect(info.longitude, closeTo(-14.1619, 1e-9));
    expect(info.multiAcks, 3);
    expect(info.advertLocationPolicy, 1);
    expect(info.telemetryModes, 0x25);
    expect(info.manualAddContacts, 1);
    expect(info.frequencyKhz, 869618);
    expect(info.bandwidthHz, 62500);
    expect(info.spreadingFactor, 8);
    expect(info.codingRate, 8);
    expect(info.name, 'Räven');
  });

  test('the public key of a self info cannot be changed', () {
    final info = SelfInfo.parse(Uint8List.fromList(selfInfoFrame()));
    expect(() => info.publicKey[0] = 0, throwsUnsupportedError);
  });

  test('the clock command carries the time it was given, in whole seconds, little endian', () async {
    final (link, session) = await started();
    expect(link.sent[2], [cmdSetTime, ...u32(phoneTime.millisecondsSinceEpoch ~/ 1000)]);
    expect(session.clockSet, isTrue);
  });

  test('a radio whose clock is ahead refuses the time, and the start still succeeds', () async {
    final (_, session) = await started({
      cmdSetTime: [[1, 6]],
    });
    expect(session.isStarted, isTrue);
    expect(session.clockSet, isFalse);
    expect(session.selfInfo!.name, 'Räven');
  });

  test('a device info from older firmware, without the two last bytes, is read and leaves them unknown', () {
    final info = DeviceInfo.parse(Uint8List.fromList(deviceInfoFrame().sublist(0, 80)));
    expect(info.version, 'v1.17.1');
    expect(info.repeats, isNull);
    expect(info.pathHashMode, isNull);
    final one = DeviceInfo.parse(Uint8List.fromList(deviceInfoFrame().sublist(0, 81)));
    expect(one.repeats, isTrue);
    expect(one.pathHashMode, isNull);
  });

  test('a device info with more bytes than known is read, and the extra bytes are ignored', () {
    final info = DeviceInfo.parse(Uint8List.fromList([...deviceInfoFrame(), 7, 7, 7]));
    expect(info.model, 'Heltec V3');
    expect(info.pathHashMode, 2);
  });

  test('a text field that fills its whole space is read without a zero at the end', () {
    final frame = deviceInfoFrame()..setRange(60, 80, utf8.encode('v1.17.1-abcdefghijkl'));
    expect(DeviceInfo.parse(Uint8List.fromList(frame)).version, 'v1.17.1-abcdefghijkl');
  });

  test('each text field ends where the next begins, also when it is full', () {
    final frame = deviceInfoFrame()
      ..setRange(8, 20, utf8.encode('14 Aug 2026x'))
      ..setRange(20, 60, utf8.encode('M' * 40));
    final info = DeviceInfo.parse(Uint8List.fromList(frame));
    expect(info.buildDate, '14 Aug 2026x');
    expect(info.model, 'M' * 40);
    expect(info.version, 'v1.17.1');
  });

  test('a device info one byte too short is refused, and the session is not started', () async {
    final link = ScriptedLink()
      ..onSend = radio({
        cmdDeviceQuery: [deviceInfoFrame().sublist(0, 79)],
      });
    await link.open();
    final session = sessionOn(link);
    await expectLater(
      session.start(),
      throwsA(isA<RadioBadFrame>().having((e) => e.length, 'length', 79).having((e) => e.needed, 'needed', 80)),
    );
    expect(session.isStarted, isFalse);
    expect(session.deviceInfo, isNull);
  });

  test('a self info one byte too short is refused, and the session is not started', () async {
    final link = ScriptedLink()
      ..onSend = radio({
        cmdAppStart: [selfInfoFrame().sublist(0, 57)],
      });
    await link.open();
    final session = sessionOn(link);
    await expectLater(
      session.start(),
      throwsA(isA<RadioBadFrame>().having((e) => e.length, 'length', 57).having((e) => e.needed, 'needed', 58)),
    );
    expect(session.isStarted, isFalse);
    expect(session.selfInfo, isNull);
    expect(link.sent.map((f) => f[0]), [cmdDeviceQuery, cmdAppStart], reason: 'the clock is not set after a bad answer');
  });

  test('a self info with no name is read, and a zero byte ends a name', () {
    expect(SelfInfo.parse(Uint8List.fromList(selfInfoFrame(name: ''))).name, '');
    expect(SelfInfo.parse(Uint8List.fromList([...selfInfoFrame(name: 'Ab'), 0, 9, 9])).name, 'Ab');
  });

  test('an error answer to a command fails the request with the radio\'s error code', () async {
    final (link, session) = await started();
    link.onSend = (_) => [[1, 2]];
    await expectLater(
      session.request(Uint8List.fromList([20]), expect: {12}),
      throwsA(isA<RadioRefused>().having((e) => e.errorCode, 'errorCode', 2).having((e) => e.command, 'command', 20)),
    );
    link.onSend = (_) => [[1]];
    await expectLater(
      session.request(Uint8List.fromList([20]), expect: {12}),
      throwsA(isA<RadioRefused>().having((e) => e.errorCode, 'errorCode', 0)),
    );
    expect(session.isStarted, isTrue, reason: 'a refusal does not end the session');
  });

  test('an error answer at the start fails the start', () async {
    final link = ScriptedLink()
      ..onSend = radio({
        cmdDeviceQuery: [[1, 1]],
      });
    await link.open();
    final session = sessionOn(link);
    await expectLater(session.start(), throwsA(isA<RadioRefused>()));
    expect(session.isStarted, isFalse);
  });

  test('a request gets the frame with the code it expects, whole', () async {
    final (link, session) = await started();
    link.onSend = (_) => [[12, 1, 2, 3]];
    expect(await session.request(Uint8List.fromList([20]), expect: {12}), [12, 1, 2, 3]);
    expect(link.sent.last, [20]);
  });

  test('a frame with another code than the one expected is not the answer', () async {
    final (link, session) = await started();
    link.onSend = (_) => [[9, 0, 0, 0, 0], [], [12, 7]];
    expect(await session.request(Uint8List.fromList([20]), expect: {12}), [12, 7]);
  });

  test('a radio that does not answer fails the request with a timeout, and the next request works', () async {
    final (link, session) = await started();
    link.onSend = (_) => const [];
    await expectLater(
      session.request(Uint8List.fromList([20]), expect: {12}),
      throwsA(
        isA<RadioTimeout>()
            .having((e) => e.command, 'command', 20)
            .having((e) => e.after, 'after', const Duration(milliseconds: 40)),
      ),
    );
    expect(session.isStarted, isTrue);
    link.onSend = (_) => [[12]];
    expect(await session.request(Uint8List.fromList([20]), expect: {12}), [12]);
  });

  test('a write that never ends is given up with its answer, and the next request works', () async {
    final link = StuckLink()..onSend = radio();
    await link.open();
    final session = sessionOn(link);
    await session.start();
    link.stuck = true;
    await expectLater(session.request(Uint8List.fromList([20]), expect: {12}), throwsA(isA<RadioTimeout>()));
    link
      ..stuck = false
      ..onSend = (_) => [[12]];
    expect(await session.request(Uint8List.fromList([20]), expect: {12}), [12]);
  });

  test('a write that never ends though the answer came is not waited for either', () async {
    final link = StuckLink()..onSend = radio();
    await link.open();
    final session = sessionOn(link);
    await session.start();
    link.stuck = true;
    final asked = session.request(Uint8List.fromList([20]), expect: {12});
    await pumpEventQueue();
    link.fromRadio([12]);
    expect(await asked, [12]);
    link
      ..stuck = false
      ..onSend = (_) => [[13]];
    expect(await session.request(Uint8List.fromList([21]), expect: {13}), [13]);
  });

  test('a link that goes during a write that never ends ends the request at once', () async {
    final link = StuckLink()..onSend = radio();
    await link.open();
    final session = RadioSession(link, now: () => phoneTime, timeout: const Duration(minutes: 1));
    await session.start();
    link.stuck = true;
    final asked = expectLater(session.request(Uint8List.fromList([20]), expect: {12}), throwsA(isA<RadioLinkLost>()));
    await pumpEventQueue();
    link.drop();
    await asked;
  });

  test('an answer that comes before the write has ended waits for it: no command goes in the middle of another', () async {
    final link = StuckLink()..onSend = radio();
    await link.open();
    final session = RadioSession(link, now: () => phoneTime, timeout: const Duration(minutes: 1));
    await session.start();
    link.stuck = true;
    final before = link.sent.length;
    var first = false;
    final one = session.request(Uint8List.fromList([20]), expect: {12}).then((_) => first = true);
    await pumpEventQueue();
    link.fromRadio([12]);
    link.onSend = (_) => [[13]];
    final two = session.request(Uint8List.fromList([21]), expect: {13});
    await pumpEventQueue();
    expect([first, link.sent.length - before], [false, 1]);
    link.free();
    await one;
    expect(await two, [13]);
  });

  test('a start with no answer times out and leaves the session not started', () async {
    final link = ScriptedLink();
    await link.open();
    final session = sessionOn(link);
    await expectLater(session.start(), throwsA(isA<RadioTimeout>().having((e) => e.command, 'command', cmdDeviceQuery)));
    expect(session.isStarted, isFalse);
  });

  test('a request waits five seconds for its answer when nothing else is said', () {
    expect(RadioSession.defaultTimeout, const Duration(seconds: 5));
    expect(RadioSession(ScriptedLink(), now: () => phoneTime).timeout, const Duration(seconds: 5));
  });

  test('an answer that comes before the time is up is taken, and the timeout does not fire later', () async {
    final (link, session) = await started();
    link.onSend = (_) => const [];
    final answer = session.request(Uint8List.fromList([20]), expect: {12});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    link.fromRadio([12, 5]);
    expect(await answer, [12, 5]);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(session.isStarted, isTrue);
  });

  test('a link that drops during a request fails it at once, and the session is not started until start again', () async {
    final (link, session) = await started();
    final slow = RadioSession(link, now: () => phoneTime, timeout: const Duration(minutes: 1));
    await slow.start();
    link.onSend = (_) => const [];
    final watch = Stopwatch()..start();
    final answer = slow.request(Uint8List.fromList([20]), expect: {12});
    await pumpEventQueue();
    link.drop();
    await expectLater(answer, throwsA(isA<RadioLinkLost>()));
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(slow.isStarted, isFalse);
    expect(slow.selfInfo, isNull);
    expect(slow.deviceInfo, isNull);
    expect(slow.clockSet, isFalse);

    await link.open();
    await pumpEventQueue();
    expect(slow.isStarted, isFalse, reason: 'a link that is back is not a started session');
    expect(session.isStarted, isFalse);
    await expectLater(slow.request(Uint8List.fromList([20]), expect: {12}), throwsA(isA<RadioNotStarted>()));
    link.onSend = radio();
    await slow.start();
    expect(slow.isStarted, isTrue);
    expect(slow.selfInfo!.name, 'Räven');
  });

  test('a request before start is refused and nothing is sent', () async {
    final link = ScriptedLink()..onSend = radio();
    await link.open();
    final session = sessionOn(link);
    await expectLater(session.request(Uint8List.fromList([20]), expect: {12}), throwsA(isA<RadioNotStarted>()));
    await expectLater(session.setName('Ny'), throwsA(isA<RadioNotStarted>()));
    expect(link.sent, isEmpty);
  });

  test('a start on a link that is off fails as a lost link', () async {
    final link = ScriptedLink()..onSend = radio();
    final session = sessionOn(link);
    await expectLater(session.start(), throwsA(isA<RadioLinkLost>()));
    expect(session.isStarted, isFalse);
  });

  test('a push between a command and its answer is not the answer, and comes out on pushes', () async {
    final (link, session) = await started();
    final pushes = <List<int>>[];
    session.pushes.listen(pushes.add);
    link.onSend = (_) => [[0x83], [0x80, 12, 1], [12, 9]];
    expect(await session.request(Uint8List.fromList([20]), expect: {12, 0x83, 0x80}), [12, 9]);
    await pumpEventQueue();
    expect(pushes, [[0x83], [0x80, 12, 1]]);
  });

  test('a push with no request waiting comes out on pushes, and a frame below 0x80 does not', () async {
    final (link, session) = await started();
    final pushes = <List<int>>[];
    session.pushes.listen(pushes.add);
    link.fromRadio([0x7F, 1]);
    link.fromRadio([0x80, 1]);
    link.fromRadio([0x88, 2]);
    link.fromRadio([0]);
    await pumpEventQueue();
    expect(pushes, [[0x80, 1], [0x88, 2]]);
  });

  test('an answer nobody waited for is not taken by the next request', () async {
    final (link, session) = await started();
    link.fromRadio([12, 1]);
    await pumpEventQueue();
    link.onSend = (_) => [[12, 2]];
    expect(await session.request(Uint8List.fromList([20]), expect: {12}), [12, 2]);
  });

  test('two requests made together go out one at a time, each after the answer to the one before', () async {
    final (link, session) = await started();
    link.onSend = (_) => const [];
    final first = session.request(Uint8List.fromList([20]), expect: {12});
    final second = session.request(Uint8List.fromList([21]), expect: {12});
    await pumpEventQueue();
    expect(link.sent.skip(3).map((f) => f[0]), [20], reason: 'the second waits');
    link.fromRadio([12, 1]);
    expect(await first, [12, 1]);
    await pumpEventQueue();
    expect(link.sent.skip(3).map((f) => f[0]), [20, 21]);
    link.fromRadio([12, 2]);
    expect(await second, [12, 2]);
  });

  test('a request that fails does not block the one after it', () async {
    final (link, session) = await started();
    link.onSend = (f) => f[0] == 20 ? [[1, 4]] : [[12]];
    final first = session.request(Uint8List.fromList([20]), expect: {12});
    final second = session.request(Uint8List.fromList([21]), expect: {12});
    await expectLater(first, throwsA(isA<RadioRefused>()));
    expect(await second, [12]);
  });

  test('a new name is sent as command 8 and is the session\'s name once the radio says OK', () async {
    final (link, session) = await started();
    link.onSend = (_) => const [];
    final done = session.setName('  Björn  ');
    await pumpEventQueue();
    expect(link.sent.last, [cmdSetName, ...utf8.encode('Björn')], reason: 'spaces around the name are dropped');
    expect(session.selfInfo!.name, 'Räven', reason: 'not before the radio answers');
    link.fromRadio(ok);
    await done;
    expect(session.selfInfo!.name, 'Björn');
    expect(session.selfInfo!.publicKey, publicKey, reason: 'the rest is as it was');
    expect(session.selfInfo!.frequencyKhz, 869618);
  });

  test('an empty name, or one of only spaces, is refused and nothing is sent', () async {
    final (link, session) = await started();
    await expectLater(session.setName(''), throwsArgumentError);
    await expectLater(session.setName('   '), throwsArgumentError);
    expect(link.sent.length, 3);
    expect(session.selfInfo!.name, 'Räven');
  });

  test('a name of 31 bytes is sent whole, and a longer one is cut to 31 bytes', () async {
    final (link, session) = await started();
    expect(RadioSession.maxNameBytes, 31);
    final fits = 'a' * 31;
    await session.setName(fits);
    expect(link.sent.last.length, 32);
    expect(session.selfInfo!.name, fits);
    await session.setName('b' * 40);
    expect(link.sent.last, [cmdSetName, ...List.filled(31, 0x62)]);
    expect(session.selfInfo!.name, 'b' * 31);
  });

  test('a long name is cut at a whole letter, and the session has the name as it was sent', () async {
    final (link, session) = await started();
    await session.setName('${'a' * 30}ö');
    expect(link.sent.last.length, 31, reason: 'the two bytes of ö do not fit after 30');
    expect(session.selfInfo!.name, 'a' * 30);
  });

  test('a name the radio refuses stays as it was', () async {
    final (link, session) = await started({
      cmdSetName: [[1, 6]],
    });
    await expectLater(session.setName('Ny'), throwsA(isA<RadioRefused>().having((e) => e.command, 'command', cmdSetName)));
    expect(link.sent.last[0], cmdSetName);
    expect(session.selfInfo!.name, 'Räven');
  });

  test('a session that is put away fails its waiting request and hears the link no more', () async {
    final (link, session) = await started();
    link.onSend = (_) => const [];
    final answer = session.request(Uint8List.fromList([20]), expect: {12});
    await pumpEventQueue();
    final gone = expectLater(answer, throwsA(isA<RadioLinkLost>()));
    await session.dispose();
    await gone;
    expect(session.isStarted, isFalse);
    link.fromRadio([0x80]);
    await pumpEventQueue();
    expect(link.state, LinkState.connected, reason: 'the link is not the session\'s to close');
  });

  test('each failure says what it is in words', () {
    expect(const RadioTimeout(22, Duration(seconds: 5)).toString(), 'RadioTimeout(command 22, after 5000 ms)');
    expect(const RadioRefused(8, 6).toString(), 'RadioRefused(command 8, error 6)');
    expect(const RadioBadFrame('self info', 3, 58).toString(), 'RadioBadFrame(self info: 3 bytes, needs 58)');
    expect(const RadioLinkLost().toString(), 'RadioLinkLost');
    expect(const RadioNotStarted().toString(), 'RadioNotStarted');
  });
}

/// A link whose writes can hang, as a cable's can.
class StuckLink extends ScriptedLink {
  bool stuck = false;
  final Completer<void> _write = Completer<void>();

  void free() {
    stuck = false;
    _write.complete();
  }

  @override
  Future<void> send(Uint8List frame) async {
    if (!stuck) return super.send(frame);
    sent.add(frame);
    await _write.future;
  }
}
