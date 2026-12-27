import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/connector/meshcore_protocol.dart' show buildDeviceQueryFrame;
import 'package:stafett/src/link/ble_faults.dart';
import 'package:stafett/src/link/ble_link.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';

import 'fake_ble_radio.dart';

class Bench {
  Bench() {
    link = BleLink(
      'R1',
      radio: phone,
      timer: timers.call,
      pause: (wait) async {
        pauses.add(wait);
        await onPause?.call();
      },
      pairingTimer: pairingTimers.call,
    );
    link.states.listen(states.add);
    link.pairingChanges.listen(pairings.add);
    link.frames.listen(frames.add);
  }

  final FakeBleRadio phone = FakeBleRadio();
  final FakeTimers timers = FakeTimers();

  /// The limit on a first pairing, apart from the reconnect waits.
  final FakeTimers pairingTimers = FakeTimers();
  late final BleLink link;
  final List<bool> pairings = [];

  /// The pauses [BleLink.open] took before a second try, and what happens during one.
  final List<Duration> pauses = [];
  Future<void> Function()? onPause;
  final List<LinkState> states = [];
  final List<Uint8List> frames = [];

  FakeBleDevice get radio => phone.radio('R1');

  /// Lets the waiting reconnect timer run out and the try finish.
  Future<void> fire() async {
    timers.fire();
    await pumpEventQueue();
  }
}

Matcher throwsFault(LinkFault fault) => throwsA(isA<LinkException>().having((e) => e.fault, 'fault', fault));

const link8 = BleFailure(BleFailureKind.link, code: 8);
const link133 = BleFailure(BleFailureKind.link, code: 133);

void main() {
  group('connecting', () {
    test('open connects, asks for the MTU, discovers and subscribes, in that order, and leaves a search alone', () async {
      final b = Bench()..radio.isBonded = true;
      await b.link.open();
      await pumpEventQueue();
      expect(b.phone.calls, ['connect', 'requestMtu', 'discover', 'subscribe']);
      expect(b.states, [LinkState.connecting, LinkState.connected]);
      expect(b.link.fault, isNull);
      expect(b.link.faultWords, isNull);
      expect(b.radio.askedMtu, 185);
      expect(b.radio.connectTimeout, const Duration(seconds: 15));
      expect(b.radio.discoverTimeout, isNull, reason: 'the phone\'s own limit');
      expect(b.radio.subscribeTimeout, isNull);
      expect(b.pairingTimers.asked, isEmpty);
      expect(b.pairings, isEmpty, reason: 'a radio the phone has paired with asks for no PIN');
    });

    test('a first pairing: each step may take 60 s, the link says it pairs, and a pairing made connects', () async {
      final b = Bench();
      b.radio.connectGate = Completer<void>();
      final opening = b.link.open();
      await pumpEventQueue();
      expect(b.link.pairing, isTrue);
      expect(b.radio.connectTimeout, const Duration(seconds: 60));
      expect(b.pairingTimers.asked, [const Duration(seconds: 60)]);
      expect(b.pairingTimers.waiting, 1);
      b.radio.paired(true);
      expect(b.link.pairing, isFalse, reason: 'the PIN is typed: nothing more to ask for');
      b.radio.connectGate!.complete();
      await opening;
      expect(b.link.state, LinkState.connected);
      expect(b.radio.discoverTimeout, const Duration(seconds: 60));
      expect(b.radio.subscribeTimeout, const Duration(seconds: 60));
      expect(b.pairingTimers.waiting, 0);
      expect(b.pairings, [true, false]);
      expect(b.timers.asked, isEmpty);
    });

    // The Pixel 6, 2026-12-26: LouMob3 let the app subscribe unpaired and asked for the PIN at the first
    // command, where the wait was 5 s. "The radio connected but did not answer", with the question still open.
    test('a radio that asks for the PIN at the first write is waited for there too', () async {
      final b = Bench();
      b.radio.writeGate = Completer<void>();
      final opening = b.link.open();
      await pumpEventQueue();
      expect(b.phone.calls.last, 'write');
      expect(b.link.state, LinkState.connecting, reason: 'not connected before the PIN is typed');
      expect(b.link.pairing, isTrue);
      expect(b.radio.writeTimeout, const Duration(seconds: 60));
      b.radio.paired(true);
      b.radio.writeGate!.complete();
      await opening;
      expect(b.link.state, LinkState.connected);
      expect(b.radio.written, [
        buildDeviceQueryFrame(),
      ], reason: 'the query for the version, which changes nothing in the radio');
      expect(b.pairingTimers.waiting, 0);
    });

    test('a radio paired at the subscription gets no extra write', () async {
      final b = Bench();
      b.radio.duringSubscribe = () => b.radio.paired(true);
      await b.link.open();
      expect(b.phone.calls, isNot(contains('write')));
    });

    // A wrong PIN: the phone tells of the pairing, or the write fails first, with or without a name, or
    // the radio hangs up (19) and the phone says so only after the write.
    for (final (name, error, code) in <(String, BleFailure?, int?)>[
      ('the pairing', null, null),
      ('a write not allowed', const BleFailure(BleFailureKind.pairing), null),
      ('a write with a status the package has no name for', const BleFailure(BleFailureKind.other, text: 'x'), null),
      ('a link that ended, without a reason', const BleFailure(BleFailureKind.link), null),
      ('a link that the radio ended, told late', const BleFailure(BleFailureKind.link), 19),
    ]) {
      test('a wrong PIN at the first write is a refused pairing and not tried again: $name', () async {
        final b = Bench();
        b.radio
          ..writeGate = Completer<void>()
          ..writeError = error;
        if (code != null) b.onPause = () async => b.radio.drop(code);
        final failed = expectLater(b.link.open(), throwsFault(LinkFault.pairingRefused));
        await pumpEventQueue();
        error == null ? b.radio.paired(false) : b.radio.writeGate!.complete();
        await failed;
        expect(b.link.pairing, isFalse);
        expect(b.phone.calls.last, 'disconnect');
        expect(b.timers.asked, isEmpty, reason: 'each try would ask for the PIN again');
      });
    }

    // Each story is told in the orders the phone may choose: the write first, or the pairing first.
    for (final pairingFirst in [false, true]) {
      final order = pairingFirst ? 'the failed pairing told first' : 'the failed write told first';

      Future<Bench> fails(void Function(Bench) then, Matcher fault) async {
        final b = Bench();
        b.radio
          ..writeGate = Completer<void>()
          ..writeError = const BleFailure(BleFailureKind.link);
        b.onPause = () async => then(b);
        final failed = expectLater(b.link.open(), fault);
        await pumpEventQueue();
        pairingFirst ? b.radio.paired(false) : b.radio.writeGate!.complete();
        await failed;
        return b;
      }

      for (final code in [8, 62]) {
        test('a radio out of reach at the first write ($code) is out of reach, not refused: $order', () async {
          await fails((b) => b.radio.drop(code), throwsFault(LinkFault.outOfRange));
        });
      }

      test('a radio switched off at the first write is gone, not refused: $order', () async {
        await fails((b) => b.radio.drop(21), throwsFault(LinkFault.radioGone));
      });

      // The phone may end the link (22) before it says that Bluetooth is off.
      for (final code in [null, 22]) {
        test('Bluetooth switched off at the first write (link ended: $code) is said as that: $order', () async {
          await fails((b) {
            b.phone.adapterNow = BleAdapter.off;
            if (code != null) b.radio.drop(code);
          }, throwsFault(LinkFault.bluetoothOff));
        });
      }

      for (final code in [5, 6, 19, 22]) {
        test('a link that ended ($code) after the right PIN is gone, not refused: $order', () async {
          await fails((b) {
            b.radio.isBonded = true;
            b.radio.drop(code);
          }, throwsFault(LinkFault.radioGone));
        });
      }

      test('a try closed while the reason is looked for leaves the next one asking for the PIN: $order', () async {
        final pause = Completer<void>();
        final b = Bench();
        b.radio
          ..writeGate = Completer<void>()
          ..writeError = const BleFailure(BleFailureKind.link);
        b.onPause = () => pause.future;
        final failed = expectLater(b.link.open(), throwsA(isA<LinkException>()));
        await pumpEventQueue();
        pairingFirst ? b.radio.paired(false) : b.radio.writeGate!.complete();
        await pumpEventQueue();
        await b.link.close();
        expect(b.link.pairing, isFalse);
        b.radio
          ..writeGate = Completer<void>()
          ..writeError = null;
        final next = b.link.open();
        await pumpEventQueue();
        pause.complete();
        await failed;
        expect(b.link.pairing, isTrue, reason: 'the old try ends without a word about the new one');
        b.radio.paired(true);
        b.radio.writeGate!.complete();
        await next;
        expect(b.link.state, LinkState.connected);
      });

      test('close while the reason is looked for ends the open without a fault: $order', () async {
        final b = await fails((b) => unawaited(b.link.close()), throwsA(isA<LinkException>()));
        expect(b.link.state, LinkState.off);
        expect(b.link.fault, isNull);
      });
    }

    test('a write that failed although the pairing was made connects', () async {
      final b = Bench();
      b.radio.writeError = const BleFailure(BleFailureKind.pairing);
      b.onPause = () async => b.radio.isBonded = true;
      await b.link.open();
      expect(b.link.state, LinkState.connected);
      expect(b.link.pairing, isFalse);
    });

    test('a failure before the first write is told at once, as it was', () async {
      final b = Bench();
      b.radio.subscribeError = const BleFailure(BleFailureKind.pairing);
      await expectLater(b.link.open(), throwsFault(LinkFault.pairingRefused));
      expect(b.pauses, isEmpty);
    });

    test('close at the first write ends the open at once, without a fault', () async {
      final b = Bench();
      b.radio.writeGate = Completer<void>();
      final failed = expectLater(b.link.open(), throwsA(isA<LinkException>()));
      await pumpEventQueue();
      await b.link.close();
      await failed;
      b.radio.writeGate!.complete();
      await pumpEventQueue();
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, isNull);
    });

    test('a try that began with a pairing makes no extra write, whatever the phone says later', () async {
      final b = Bench()..radio.isBonded = true;
      b.radio.duringSubscribe = () => b.radio.isBonded = false;
      await b.link.open();
      expect(b.radio.written, isEmpty);
    });

    test('no PIN within 60 s at the first write is a refused pairing, and a late one changes nothing', () async {
      final b = Bench();
      b.radio.writeGate = Completer<void>();
      final failed = expectLater(b.link.open(), throwsFault(LinkFault.pairingRefused));
      await pumpEventQueue();
      b.pairingTimers.fire();
      await failed;
      b.radio.writeGate!.complete();
      await pumpEventQueue();
      expect(b.link.state, LinkState.off);
    });

    test('a pairing the phone reports as failed ends the try at once as a refused pairing, not retried', () async {
      final b = Bench();
      b.radio.connectGate = Completer<void>();
      final failed = expectLater(b.link.open(), throwsFault(LinkFault.pairingRefused));
      await pumpEventQueue();
      b.radio.paired(false);
      await failed;
      expect(b.link.fault, LinkFault.pairingRefused);
      expect(b.link.pairing, isFalse);
      expect(b.pairingTimers.waiting, 0);
      expect(b.phone.calls, contains('disconnect'));
      b.radio.connectGate!.complete();
      await pumpEventQueue();
      expect(b.states, [LinkState.connecting, LinkState.off]);
      expect(b.radio.connectionListeners, isEmpty, reason: 'the late connect is left alone');
      expect(b.phone.calls, isNot(contains('requestMtu')));
      expect(b.timers.asked, isEmpty);
      expect(b.pauses, isEmpty);
    });

    test('a pairing not made within 60 s is a refused pairing too, in words', () async {
      final b = Bench();
      b.radio.connectGate = Completer<void>();
      final failed = expectLater(b.link.open(), throwsFault(LinkFault.pairingRefused));
      await pumpEventQueue();
      b.pairingTimers.fire();
      await failed;
      expect(b.link.faultWords, pairingRefusedWords);
      expect(b.link.pairing, isFalse);
      expect(b.pairings, [true, false]);
      b.radio.connectGate!.complete();
      await pumpEventQueue();
      expect(b.link.state, LinkState.off);
    });

    test('close while pairing ends the open at once, without a fault', () async {
      final b = Bench();
      b.radio.connectGate = Completer<void>();
      final failed = expectLater(b.link.open(), throwsA(isA<LinkException>()));
      await pumpEventQueue();
      await b.link.close();
      await failed;
      expect(b.link.fault, isNull);
      expect(b.link.pairing, isFalse);
      expect(b.pairingTimers.waiting, 0);
      b.radio.connectGate!.complete();
    });

    test('Bluetooth switched off while pairing ends the open at once with that fault', () async {
      final b = Bench();
      b.radio.connectGate = Completer<void>();
      final failed = expectLater(b.link.open(), throwsFault(LinkFault.bluetoothOff));
      await pumpEventQueue();
      b.phone.switchAdapter(BleAdapter.off);
      await failed;
      expect(b.link.pairing, isFalse);
      expect(b.pairingTimers.waiting, 0);
      b.radio.connectGate!.complete();
    });

    test('a search the owner has running goes on when a link connects', () async {
      final b = Bench();
      await BleScanner(b.phone).start();
      expect(b.phone.scanning, isTrue);
      b.radio.connectGate = Completer<void>();
      final opening = b.link.open();
      await pumpEventQueue();
      expect(b.link.state, LinkState.connecting);
      b.radio.connectGate!.complete();
      await opening;
      expect(b.phone.scanning, isTrue);
    });

    test('a second open while connected does nothing', () async {
      final b = Bench();
      await b.link.open();
      await b.link.open();
      expect(b.phone.calls.where((c) => c == 'connect'), hasLength(1));
      expect(b.radio.notificationListeners, hasLength(1));
    });

    test('a refused MTU request is not a fault: the link keeps the size it has', () async {
      final b = Bench();
      b.radio
        ..mtuError = const BleFailure(BleFailureKind.gatt, code: 4)
        ..mtu = 23;
      await b.link.open();
      expect(b.link.state, LinkState.connected);
      expect(b.link.maxFrame, 20);
    });

    test('with Bluetooth off nothing is tried, and the fault says so', () async {
      final b = Bench()..phone.adapterNow = BleAdapter.off;
      await expectLater(b.link.open(), throwsFault(LinkFault.bluetoothOff));
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, LinkFault.bluetoothOff);
      expect(b.link.faultWords, 'Bluetooth is switched off on the phone.');
      expect(b.phone.calls, isNot(contains('connect')));
      expect(b.timers.asked, isEmpty);
    });

    test('without the permission nothing is tried, and the fault says so', () async {
      final b = Bench()..phone.adapterNow = BleAdapter.unauthorized;
      await expectLater(b.link.open(), throwsFault(LinkFault.permissionMissing));
      expect(b.link.fault, LinkFault.permissionMissing);
      expect(b.phone.calls, isNot(contains('connect')));
    });

    test('a radio that is not there: off, out of range, the words in the exception, no retry by itself', () async {
      final b = Bench()..radio.connectError = link133;
      await expectLater(
        b.link.open(),
        throwsA(
          isA<LinkException>()
              .having((e) => e.fault, 'fault', LinkFault.outOfRange)
              .having((e) => e.detail, 'detail', contains('not found')),
        ),
      );
      await pumpEventQueue();
      expect(b.states, [LinkState.connecting, LinkState.off]);
      expect(b.link.fault, LinkFault.outOfRange);
      expect(b.link.faultWords, contains('not found'));
      expect(b.phone.calls.last, 'disconnect');
      expect(b.timers.asked, isEmpty);
    });

    test('a first try that fails with 147 or 133 is tried once more after 2 s, connecting all the while', () async {
      for (final code in [147, 133]) {
        final b = Bench()..radio.connectError = BleFailure(BleFailureKind.link, code: code);
        b.onPause = () async => b.radio.connectError = null;
        await b.link.open();
        await pumpEventQueue();
        expect(b.link.state, LinkState.connected, reason: 'code $code');
        expect(b.pauses, [const Duration(seconds: 2)]);
        expect(b.states, [LinkState.connecting, LinkState.connected], reason: 'no off between the tries');
        expect(b.phone.calls.where((c) => c == 'connect'), hasLength(2));
        expect(b.timers.asked, isEmpty);
      }
    });

    test('the second try is the last: it fails with its own fault, and other codes are not tried again', () async {
      final b = Bench()..radio.connectError = const BleFailure(BleFailureKind.gatt, code: 147);
      await expectLater(b.link.open(), throwsFault(LinkFault.other));
      expect(b.phone.calls.where((c) => c == 'connect'), hasLength(2));
      expect(b.pauses, hasLength(1));
      final other = Bench()..radio.connectError = const BleFailure(BleFailureKind.link, code: 59);
      await expectLater(other.link.open(), throwsFault(LinkFault.other));
      expect(other.phone.calls.where((c) => c == 'connect'), hasLength(1));
      expect(other.pauses, isEmpty);
    });

    test('close during the pause ends the open without a second try', () async {
      final b = Bench()..radio.connectError = link133;
      b.onPause = () => b.link.close();
      await expectLater(b.link.open(), throwsA(isA<LinkException>()));
      expect(b.phone.calls.where((c) => c == 'connect'), hasLength(1));
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, isNull);
    });

    test('a connect that times out is a radio out of range', () async {
      final b = Bench()..radio.connectError = const BleFailure(BleFailureKind.timeout);
      await expectLater(b.link.open(), throwsFault(LinkFault.outOfRange));
    });

    test('a refusal at subscribe is a wrong PIN when the phone had no pairing', () async {
      final b = Bench()..radio.subscribeError = const BleFailure(BleFailureKind.gatt, code: 5);
      await expectLater(b.link.open(), throwsFault(LinkFault.pairingRefused));
      expect(b.link.fault, LinkFault.pairingRefused);
      expect(b.radio.notificationListeners, isEmpty);
      expect(b.radio.connectionListeners, isEmpty);
      expect(b.radio.connected, isFalse);
    });

    test('the same refusal is a stale bond when the phone had a pairing', () async {
      final b = Bench();
      b.radio
        ..isBonded = true
        ..subscribeError = const BleFailure(BleFailureKind.gatt, code: 15);
      await expectLater(b.link.open(), throwsFault(LinkFault.staleBond));
      expect(b.link.faultWords, contains('Remove the radio from the phone\'s Bluetooth settings and pair again.'));
    });

    test('a device without the MeshCore service is refused in words', () async {
      final b = Bench()..radio.discoverError = const BleFailure(BleFailureKind.notMeshCore);
      await expectLater(b.link.open(), throwsFault(LinkFault.other));
      expect(b.link.faultWords, contains('MeshCore'));
      expect(b.phone.calls, isNot(contains('subscribe')));
    });

    test('a drop while the phone asks for the PIN fails the open with the drop\'s reason', () async {
      final b = Bench();
      b.radio
        ..isBonded = true
        ..duringSubscribe = () => b.radio.drop(22);
      await expectLater(b.link.open(), throwsFault(LinkFault.staleBond));
      expect(b.link.state, LinkState.off);
      expect(b.timers.asked, isEmpty);
    });

    test('an operation that fails because the link dropped takes the drop\'s reason', () async {
      final b = Bench();
      b.radio
        ..duringSubscribe = (() => b.radio.drop(8))
        ..subscribeError = const BleFailure(BleFailureKind.link);
      await expectLater(b.link.open(), throwsFault(LinkFault.outOfRange));
    });

    test('an unknown code keeps its number', () async {
      final b = Bench()..radio.connectError = const BleFailure(BleFailureKind.link, code: 59);
      await expectLater(
        b.link.open(),
        throwsA(
          isA<LinkException>()
              .having((e) => e.detail, 'detail', 'Bluetooth failed (code 59).')
              .having((e) => e.about, 'about', const FaultDetail.bluetooth(code: 59)),
        ),
      );
    });

    test('close during a connect: off without a fault, nothing left listening, and no later change', () async {
      final b = Bench();
      b.radio.connectGate = Completer<void>();
      final opening = b.link.open();
      final failed = expectLater(opening, throwsA(isA<LinkException>()));
      await pumpEventQueue();
      await b.link.close();
      b.radio.connectGate!.complete();
      await failed;
      await pumpEventQueue();
      expect(b.states, [LinkState.connecting, LinkState.off]);
      expect(b.link.fault, isNull);
      expect(b.radio.notificationListeners, isEmpty);
      expect(b.radio.connectionListeners, isEmpty);
      expect(b.phone.adapterListeners, isEmpty);
      expect(b.phone.calls, isNot(contains('discover')));
    });
  });

  group('frames', () {
    test('one notification is one frame, as it came', () async {
      final b = Bench();
      await b.link.open();
      b.radio.notify([5, 1, 2, 3]);
      b.radio.notify([6]);
      await pumpEventQueue();
      expect(b.frames, [
        [5, 1, 2, 3],
        [6],
      ]);
    });

    test('an empty notification is no frame', () async {
      final b = Bench();
      await b.link.open();
      b.radio.notify([]);
      await pumpEventQueue();
      expect(b.frames, isEmpty);
    });

    test('one frame is one write, unchanged', () async {
      final b = Bench()..radio.isBonded = true;
      await b.link.open();
      final frame = Uint8List.fromList(List.generate(182, (i) => i));
      await b.link.send(frame);
      expect(b.radio.written, [frame]);
    });

    test('a frame longer than the MTU allows is refused, not cut', () async {
      final b = Bench()..radio.isBonded = true;
      await b.link.open();
      expect(b.link.maxFrame, 182);
      await expectLater(
        b.link.send(Uint8List(183)),
        throwsA(isA<LinkException>().having((e) => e.detail, 'detail', contains('183'))),
      );
      expect(b.radio.written, isEmpty);
      expect(b.link.state, LinkState.connected);
    });

    test('sending while off is refused', () async {
      final b = Bench();
      await expectLater(b.link.send(Uint8List.fromList([1])), throwsFault(LinkFault.radioGone));
      expect(b.radio.written, isEmpty);
    });

    test('a write the phone refuses on a live connection is thrown in words and leaves the state alone', () async {
      final b = Bench();
      await b.link.open();
      b.radio.writeError = const BleFailure(BleFailureKind.gatt, code: 133);
      await expectLater(b.link.send(Uint8List.fromList([1])), throwsFault(LinkFault.outOfRange));
      expect(b.link.state, LinkState.connected);
    });

    test('a write that finds the connection gone is a drop even without its event: off, out of range, retried', () async {
      final b = Bench();
      await b.link.open();
      b.radio.writeError = link8;
      await expectLater(b.link.send(Uint8List.fromList([1])), throwsFault(LinkFault.outOfRange));
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, LinkFault.outOfRange);
      expect(b.timers.asked, [const Duration(seconds: 1)]);
      expect(b.radio.connectionListeners, isEmpty);
    });
  });

  group('a drop and the way back', () {
    test('a drop turns the link off with the reason and tries again after 1 s', () async {
      final b = Bench();
      await b.link.open();
      b.radio.drop(19);
      await pumpEventQueue();
      expect(b.states, [LinkState.connecting, LinkState.connected, LinkState.off]);
      expect(b.link.fault, LinkFault.radioGone);
      expect(b.link.faultWords, 'The radio dropped the link.');
      expect(b.timers.asked, [const Duration(seconds: 1)]);
      expect(b.link.reconnecting, isTrue);
      expect(b.radio.notificationListeners, isEmpty);
      expect(b.radio.connectionListeners, isEmpty);
    });

    test('a supervision timeout says out of range, and is retried too', () async {
      final b = Bench();
      await b.link.open();
      b.radio.drop(8);
      await pumpEventQueue();
      expect(b.link.fault, LinkFault.outOfRange);
      expect(b.timers.waiting, 1);
    });

    test('the waits are 1, 2, 5, 10, 30 s and then 30 s each time', () async {
      final b = Bench();
      await b.link.open();
      b.radio.connectError = link133;
      b.radio.drop(8);
      await pumpEventQueue();
      for (var i = 0; i < 7; i++) {
        await b.fire();
      }
      expect(b.timers.asked.map((d) => d.inSeconds), [1, 2, 5, 10, 30, 30, 30, 30]);
      expect(b.timers.waiting, 1);
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, LinkFault.outOfRange);
    });

    test('a try shows as connecting, and a reconnect leaves one subscription and one frame per notification', () async {
      final b = Bench()..radio.isBonded = true;
      await b.link.open();
      b.radio.drop(19);
      await pumpEventQueue();
      await b.fire();
      expect(b.states, [LinkState.connecting, LinkState.connected, LinkState.off, LinkState.connecting, LinkState.connected]);
      expect(b.link.fault, isNull);
      expect(b.link.reconnecting, isFalse);
      expect(b.timers.waiting, 0);
      expect(b.radio.notificationListeners, hasLength(1));
      expect(b.radio.connectionListeners, hasLength(1));
      expect(b.phone.adapterListeners, hasLength(1));
      b.radio.notify([7, 7]);
      await pumpEventQueue();
      expect(b.frames, [
        [7, 7],
      ]);
      await b.link.send(Uint8List.fromList([1]));
      expect(b.radio.written, hasLength(1));
    });

    test('after a reconnect the waits start from 1 s again', () async {
      final b = Bench();
      await b.link.open();
      b.radio.connectError = link133;
      b.radio.drop(19);
      await pumpEventQueue();
      await b.fire();
      await b.fire();
      b.radio.connectError = null;
      await b.fire();
      expect(b.link.state, LinkState.connected);
      b.radio.drop(19);
      await pumpEventQueue();
      expect(b.timers.asked.map((d) => d.inSeconds), [1, 2, 5, 1]);
    });

    test('close stops the retries', () async {
      final b = Bench();
      await b.link.open();
      b.radio.drop(19);
      await pumpEventQueue();
      await b.link.close();
      expect(b.timers.waiting, 0);
      expect(b.link.reconnecting, isFalse);
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, isNull);
      expect(b.link.faultWords, isNull);
      expect(b.phone.adapterListeners, isEmpty);
    });

    test('close on a connected link disconnects, without a fault or a retry', () async {
      final b = Bench();
      await b.link.open();
      await b.link.close();
      b.radio.drop(22);
      await pumpEventQueue();
      expect(b.states, [LinkState.connecting, LinkState.connected, LinkState.off]);
      expect(b.link.fault, isNull);
      expect(b.radio.connected, isFalse);
      expect(b.phone.calls.last, 'disconnect');
      expect(b.timers.asked, isEmpty);
      expect(b.radio.notificationListeners, isEmpty);
      expect(b.radio.connectionListeners, isEmpty);
    });

    test('close during a retry leaves the link off for good', () async {
      final b = Bench();
      await b.link.open();
      b.radio.drop(19);
      await pumpEventQueue();
      b.radio.connectGate = Completer<void>();
      b.timers.fire();
      await pumpEventQueue();
      expect(b.link.state, LinkState.connecting);
      await b.link.close();
      b.radio.connectError = link133;
      b.radio.connectGate!.complete();
      await pumpEventQueue();
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, isNull);
      expect(b.timers.waiting, 0);
    });

    test('Bluetooth switched off while connected: that fault, and no retry', () async {
      final b = Bench();
      await b.link.open();
      b.phone.switchAdapter(BleAdapter.off);
      b.radio.drop(22);
      await pumpEventQueue();
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, LinkFault.bluetoothOff);
      expect(b.link.faultWords, 'Bluetooth is switched off on the phone.');
      expect(b.timers.waiting, 0);
    });

    test('Bluetooth switched off during a connect fails the open with that fault', () async {
      final b = Bench();
      b.radio.connectGate = Completer<void>();
      final failed = expectLater(b.link.open(), throwsFault(LinkFault.bluetoothOff));
      await pumpEventQueue();
      b.phone.switchAdapter(BleAdapter.off);
      b.radio.connectGate!.complete();
      await failed;
      await pumpEventQueue();
      expect(b.states, [LinkState.connecting, LinkState.off]);
      expect(b.link.fault, LinkFault.bluetoothOff);
      expect(b.radio.connectionListeners, isEmpty);
    });

    test('Bluetooth switched off while a retry waits stops the retries', () async {
      final b = Bench();
      await b.link.open();
      b.radio.drop(22);
      await pumpEventQueue();
      expect(b.timers.waiting, 1);
      b.states.clear();
      b.phone.switchAdapter(BleAdapter.off);
      await pumpEventQueue();
      expect(b.timers.waiting, 0);
      expect(b.link.reconnecting, isFalse);
      expect(b.link.fault, LinkFault.bluetoothOff);
      expect(b.states, [LinkState.off], reason: 'the reason is another one, and is told');
      b.phone.switchAdapter(BleAdapter.off);
      await pumpEventQueue();
      expect(b.states, hasLength(1), reason: 'the same once more is not');
    });

    test('a retry that finds Bluetooth off stops the retries', () async {
      final b = Bench();
      await b.link.open();
      b.radio.drop(19);
      await pumpEventQueue();
      b.phone.adapterNow = BleAdapter.off;
      await b.fire();
      expect(b.link.fault, LinkFault.bluetoothOff);
      expect(b.timers.waiting, 0);
    });

    test('a retry that ends in a pairing fault stops the retries', () async {
      final b = Bench();
      await b.link.open();
      b.radio.drop(19);
      await pumpEventQueue();
      b.radio
        ..isBonded = true
        ..subscribeError = const BleFailure(BleFailureKind.gatt, code: 5);
      await b.fire();
      expect(b.link.state, LinkState.off);
      expect(b.link.fault, LinkFault.staleBond);
      expect(b.timers.waiting, 0);
      expect(b.timers.asked, hasLength(1));
    });

    test('a drop for a pairing reason is not retried', () async {
      final b = Bench();
      await b.link.open();
      b.radio.drop(5);
      await pumpEventQueue();
      expect(b.link.fault, LinkFault.pairingRefused);
      expect(b.timers.asked, isEmpty);
    });

    test('Bluetooth coming back on, or a change on a closed link, changes nothing', () async {
      final b = Bench();
      await b.link.open();
      b.phone.switchAdapter(BleAdapter.on);
      await pumpEventQueue();
      expect(b.link.state, LinkState.connected);
      b.radio.connectError = link133;
      b.radio.drop(19);
      await pumpEventQueue();
      b.phone.adapterNow = BleAdapter.unauthorized;
      await b.fire();
      expect(b.link.fault, LinkFault.permissionMissing);
      b.phone.switchAdapter(BleAdapter.off);
      await pumpEventQueue();
      expect(b.link.fault, LinkFault.permissionMissing);
    });

    test('open by hand during the wait replaces the retry and starts the waits over', () async {
      final b = Bench();
      await b.link.open();
      b.radio.connectError = link133;
      b.radio.drop(19);
      await pumpEventQueue();
      await b.fire();
      expect(b.timers.asked.map((d) => d.inSeconds), [1, 2]);
      b.radio.connectError = null;
      await b.link.open();
      expect(b.timers.waiting, 0);
      expect(b.link.state, LinkState.connected);
      b.radio.drop(19);
      await pumpEventQueue();
      expect(b.timers.asked.map((d) => d.inSeconds), [1, 2, 1]);
    });
  });

  group('scanning', () {
    test('found radios come through with name, id and signal', () async {
      final phone = FakeBleRadio();
      final scanner = BleScanner(phone);
      final seen = <FoundRadio>[];
      scanner.found.listen(seen.add);
      await scanner.start();
      expect(phone.scanTimeout, const Duration(seconds: 10));
      phone.see(const FoundRadio(id: 'AA:BB', name: 'MeshCore-Lou', signal: -61));
      await pumpEventQueue();
      expect(seen.single.id, 'AA:BB');
      expect(seen.single.name, 'MeshCore-Lou');
      expect(seen.single.signal, -61);
      await scanner.stop();
      expect(phone.scanning, isFalse);
    });

    test('with Bluetooth off the scan is not started, and says why', () async {
      final phone = FakeBleRadio()..adapterNow = BleAdapter.off;
      await expectLater(BleScanner(phone).start(), throwsFault(LinkFault.bluetoothOff));
      expect(phone.calls, isEmpty);
    });

    test('a scan the phone refuses for the permission says so', () async {
      final phone = FakeBleRadio()..scanError = const BleFailure(BleFailureKind.permission);
      await expectLater(
        BleScanner(phone).start(),
        throwsA(
          isA<LinkException>()
              .having((e) => e.fault, 'fault', LinkFault.permissionMissing)
              .having((e) => e.detail, 'detail', contains('not allowed')),
        ),
      );
    });
  });
}
