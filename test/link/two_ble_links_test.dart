import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/radios.dart';
import 'package:stafett/src/link/ble_link.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/connect_turns.dart';
import 'package:stafett/src/link/link.dart';

import 'fake_ble_radio.dart';

/// One phone with two radios it has paired with, and the app's link to each.
class Two {
  Two() {
    for (final radio in [one, two]) {
      radio.isBonded = true;
    }
  }

  final FakeBleRadio phone = FakeBleRadio();
  final FakeTimers timers = FakeTimers();
  final ConnectTurns turns = ConnectTurns();
  Completer<void>? pause;

  FakeBleDevice get one => phone.radio('R1');
  FakeBleDevice get two => phone.radio('R2');

  late final BleLink a = _link('R1');
  late final BleLink b = _link('R2');

  BleLink _link(String id) => BleLink(id, radio: phone, timer: timers.call, turns: turns, pause: (_) async => pause?.future);
}

const link133 = BleFailure(BleFailureKind.link, code: 133);

Matcher throwsFault(LinkFault fault) => throwsA(isA<LinkException>().having((e) => e.fault, 'fault', fault));

void main() {
  test('two radios connect one after the other, in the order asked for', () async {
    final t = Two();
    t.one.connectGate = Completer();
    final first = t.a.open(), second = t.b.open();
    await pumpEventQueue();
    expect(t.phone.calls, ['connect'], reason: 'the second waits, whatever the first is waiting for');
    expect([t.a.state, t.b.state], [LinkState.connecting, LinkState.connecting]);
    expect(t.two.connected, isFalse);
    t.one.connectGate!.complete();
    await Future.wait([first, second]);
    expect(t.phone.calls, ['connect', 'requestMtu', 'discover', 'subscribe', 'connect', 'requestMtu', 'discover', 'subscribe']);
    expect([t.a.state, t.b.state], [LinkState.connected, LinkState.connected]);
  });

  test('a drop of one leaves the other alone, and it connects again by itself', () async {
    final t = Two();
    await Future.wait([t.a.open(), t.b.open()]);
    final states = <LinkState>[], frames = <List<int>>[];
    t.b.states.listen(states.add);
    t.b.frames.listen(frames.add);
    t.one.drop(8);
    await pumpEventQueue();
    expect(t.a.state, LinkState.off);
    t.two.notify([1, 2]);
    await t.b.send(Uint8List.fromList([7]));
    t.timers.fire();
    await pumpEventQueue();
    expect(t.a.state, LinkState.connected);
    expect(states, isEmpty);
    expect(frames, [[1, 2]]);
    expect(t.two.written, [[7]]);
  });

  test('a radio that cannot be reached gives its turn to the next', () async {
    final t = Two();
    t.one.connectError = const BleFailure(BleFailureKind.timeout);
    final first = expectLater(t.a.open(), throwsA(isA<LinkException>()));
    await t.b.open();
    await first;
    expect([t.a.state, t.b.state], [LinkState.off, LinkState.connected]);
  });

  test('the other radio connects during the pause before a second try', () async {
    final t = Two()..pause = Completer();
    t.one.connectError = link133;
    final first = t.a.open(), second = t.b.open();
    await second;
    expect(t.a.state, LinkState.connecting);
    t.one.connectError = null;
    t.pause!.complete();
    await first;
    expect(t.a.state, LinkState.connected);
  });

  test('one closed while it waits is not connected, and does not hold up the ones after it', () async {
    final t = Two();
    t.one.connectGate = Completer();
    final first = t.a.open();
    final second = expectLater(t.b.open(), throwsA(isA<LinkException>()));
    await pumpEventQueue();
    await t.b.close();
    await second;
    expect(t.b.state, LinkState.off);
    final again = t.b.open();
    t.one.connectGate!.complete();
    await Future.wait([first, again]);
    expect(t.phone.calls.where((call) => call == 'connect'), hasLength(2));
    expect([t.a.state, t.b.state], [LinkState.connected, LinkState.connected]);
  });

  test('one closed while the phone still tries gives its turn away at once', () async {
    final t = Two();
    t.one.connectGate = Completer();
    final first = expectLater(t.a.open(), throwsA(isA<LinkException>()));
    final second = t.b.open();
    await pumpEventQueue();
    await t.a.close();
    await second;
    expect(t.b.state, LinkState.connected);
    // The phone ends the first call late: that changes nothing for the other radio.
    t.one.connectGate!.complete();
    await first;
    expect([t.a.state, t.b.state], [LinkState.off, LinkState.connected]);
  });

  test('a try Bluetooth ended gives its turn away, also when the phone never ends its call', () async {
    final t = Two();
    t.one.connectGate = Completer();
    unawaited(t.a.open().catchError((Object _) {}));
    await pumpEventQueue();
    t.phone.switchAdapter(BleAdapter.off);
    await pumpEventQueue();
    t.phone.switchAdapter(BleAdapter.on);
    await t.b.open();
    expect(t.b.state, LinkState.connected);
  });

  test('Bluetooth switched off ends both, the one that waits too, and switched on again connects both', () async {
    final t = Two();
    t.one.connectGate = Completer();
    final first = expectLater(t.a.open(), throwsFault(LinkFault.bluetoothOff));
    final second = expectLater(t.b.open(), throwsFault(LinkFault.bluetoothOff));
    await pumpEventQueue();
    t.phone.switchAdapter(BleAdapter.off);
    t.one.connectGate!.complete();
    await Future.wait([first, second]);
    expect([t.a.fault, t.b.fault], [LinkFault.bluetoothOff, LinkFault.bluetoothOff]);
    t.phone.switchAdapter(BleAdapter.on);
    await t.a.open();
    await t.b.open();
    expect([t.a.state, t.b.state], [LinkState.connected, LinkState.connected]);
  });

  test('the links the app makes for its radios wait for each other', () async {
    final t = Two();
    t.one.connectGate = Completer();
    final radios = Radios(bluetooth: t.phone, usbPorts: () async => const [], usbLink: (_) => throw UnimplementedError(), timer: t.timers.call);
    final links = [for (final id in ['R1', 'R2']) radios.linkFor(KeptRadio(RadioKind.bluetooth, id))];
    final opened = [for (final link in links) link.open()];
    await pumpEventQueue();
    expect(t.phone.calls, ['connect']);
    t.one.connectGate!.complete();
    await Future.wait(opened);
    expect(links.map((link) => link.state), everyElement(LinkState.connected));
  });

  test('a turn ended twice lets one through, not two', () async {
    final turns = ConnectTurns();
    final first = turns.ask(), second = turns.ask(), third = turns.ask();
    expect(await first.come, isTrue);
    first
      ..end()
      ..end();
    expect(await second.come, isTrue);
    expect(third.waiting, isTrue);
    third.end();
    expect(await third.come, isFalse);
    second.end();
    expect(turns.ask().waiting, isFalse);
  });
}
