import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/background/phone/widgets_lifecycle.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/start_connect.dart';
import 'package:stafett/src/link/ble_link.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/chosen_link.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/no_link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/link/usb_link.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../firstrun/support.dart' show Rig, boxId, boxName;
import '../link/ble_link_test.dart' as ble show Bench, link133, throwsFault;
import '../radio/support.dart';
import 'support.dart';

/// The app on a cable's link, connected, with the start-up tries running on the test's timers.
Future<(Back, StartConnect, List<LinkState>)> onCable({ChatStore? store}) async {
  final back = await Back.open(store: store);
  final starter = StartConnect(back.app, timer: back.b.timers.call)..start();
  final states = <LinkState>[];
  back.b.link.states.listen(states.add);
  return (back, starter, states);
}

/// A store that takes its time to save a setting.
class SlowSettings extends MemoryChatStore {
  @override
  Future<void> putSetting(String key, String? value) async {
    await pumpEventQueue();
    return super.putSetting(key, value);
  }
}

int opens(List<LinkState> states) => states.where((s) => s == LinkState.connecting).length;

void main() {
  group('which link is opened again from outside', () {
    test('one that is off by a fault the person need not mend, and does not reconnect by itself', () {
      bool reopens(LinkState state, LinkFault? fault, {bool itself = false}) =>
          StartConnect.reopens(state, fault, reconnectsItself: itself);
      for (final fault in [LinkFault.radioGone, LinkFault.outOfRange, LinkFault.other]) {
        expect(reopens(LinkState.off, fault), isTrue, reason: fault.name);
        expect(reopens(LinkState.off, fault, itself: true), isFalse, reason: fault.name);
        expect(reopens(LinkState.connecting, fault), isFalse);
        expect(reopens(LinkState.connected, fault), isFalse);
      }
      for (final fault in [LinkFault.bluetoothOff, LinkFault.staleBond, LinkFault.pairingRefused, LinkFault.permissionMissing]) {
        expect(reopens(LinkState.off, fault), isFalse, reason: fault.name);
      }
      expect(reopens(LinkState.off, null), isFalse, reason: 'closed on purpose');
    });

    test('a Bluetooth link reconnects by itself; a cable\'s, a scripted one and none do not', () async {
      expect(BleLink('R1', radio: ble.Bench().phone).reconnectsItself, isTrue);
      expect(ScriptedLink().reconnectsItself, isFalse);
      expect(NoLink().reconnectsItself, isFalse);
      final chosen = ChosenLink();
      expect(chosen.reconnectsItself, isFalse);
      await chosen.choose(BleLink('R1', radio: ble.Bench().phone));
      expect(chosen.reconnectsItself, isTrue);
      await chosen.choose(ScriptedLink());
      expect(chosen.reconnectsItself, isFalse);
    });

    test('every choice of a radio, or of none, is said once', () async {
      final chosen = ChosenLink();
      var said = 0;
      chosen.choices.listen((_) => said++);
      await chosen.choose(ScriptedLink());
      await pumpEventQueue();
      expect(said, 1);
      await chosen.choose(null);
      await pumpEventQueue();
      expect(said, 2);
    });
  });

  group('a radio on the cable that drops', () {
    test('is opened again at once, then after 1, 2, 5, 10, 30 and 30 seconds, for as long as it is away', () async {
      final (back, starter, states) = await onCable();
      back.b.link.refuseOpen = LinkFault.other;
      await back.drop();
      expect(opens(states), 1);
      expect(starter.trying, isTrue);
      var tries = 1;
      for (final wait in [1, 2, 5, 10, 30, 30, 30, 30, 30, 30, 30, 30]) {
        await back.pass(Duration(seconds: wait) - const Duration(milliseconds: 1));
        expect(opens(states), tries, reason: 'not before $wait s');
        await back.pass(const Duration(milliseconds: 1));
        expect(opens(states), ++tries, reason: 'after $wait s');
      }
      expect(starter.trying, isTrue, reason: 'there is no last try');
    });

    test('is connected and started again when it is back, and the next drop starts from 1 second', () async {
      final (back, starter, states) = await onCable();
      back.b.link.refuseOpen = LinkFault.other;
      await back.drop();
      await back.pass(const Duration(seconds: 3));
      final before = back.b.count(cmdAppStart);
      back.b.link.refuseOpen = null;
      await back.pass(const Duration(seconds: 5));
      expect(back.app.status.link, LinkState.connected);
      expect(back.app.status.isStarted, isTrue);
      expect(back.b.count(cmdAppStart), before + 1);
      expect(starter.trying, isFalse);
      final tries = opens(states);
      await back.pass(const Duration(minutes: 5));
      expect(opens(states), tries, reason: 'a link that is up is left alone');
      back.b.link.refuseOpen = LinkFault.other;
      await back.drop();
      await back.pass(const Duration(seconds: 1));
      expect(opens(states), tries + 2, reason: 'at once, and after 1 s');
    });

    test('keeps being tried with the app in the background, and its messages are notified when it is back', () async {
      final (back, _, states) = await onCable();
      back.lifecycle.toBack();
      back.b.link.refuseOpen = LinkFault.other;
      await back.drop();
      for (var second = 0; second < 180; second++) {
        await back.pass(const Duration(seconds: 1));
      }
      expect(opens(states), 10, reason: 'at 0, 1, 3, 8, 18 and 48 s, and every 30 s after: 78, 108, 138, 168');
      expect(back.notifier.radioGone, isNotNull);
      back.b.link.refuseOpen = null;
      await back.pass(const Duration(seconds: 30));
      expect(back.app.status.isStarted, isTrue);
      expect(back.notifier.radioGone, isNull);
      expect(back.notifier.service!.title, 'Connected to your radio.');
      await back.receive(directFrame(seed: 1, text: 'still there'));
      expect(back.notifier.messages.values.single.text, 'still there');
    });

    test('by a fault the person has to mend is not opened again', () async {
      final (back, starter, states) = await onCable();
      back.b.link.drop(LinkFault.permissionMissing);
      await back.settle();
      await back.pass(const Duration(minutes: 5));
      expect(opens(states), 0);
      expect(starter.trying, isFalse);
    });

    test('a link closed on purpose is not opened again', () async {
      final (back, starter, states) = await onCable();
      await back.chosen.close();
      await back.pass(const Duration(minutes: 5));
      expect(opens(states), 0);
      expect(starter.trying, isFalse);
    });

    test('is not tried again after a tap on "Disconnect" in the notification, and is after "Connect"', () async {
      final (back, starter, states) = await onCable();
      back.b.link.refuseOpen = LinkFault.other;
      await back.drop();
      expect(starter.trying, isTrue);
      final before = opens(states);
      back.notifier.tapDisconnect();
      await back.settle();
      back.b.link.refuseOpen = null;
      await back.pass(const Duration(minutes: 5));
      expect(opens(states), before);
      expect(back.app.heldByYou, isTrue);
      expect(starter.trying, isFalse);
      starter.start();
      await back.settle();
      expect(back.app.status.link, LinkState.connected);
      expect(back.app.heldByYou, isFalse);
    });

    test('is opened by "Connect" at once after "Disconnect" in the notification, while the last try still waits', () async {
      final (back, starter, _) = await onCable();
      back.b.link.refuseOpen = LinkFault.other;
      await back.drop();
      back.notifier.tapDisconnect();
      await back.settle();
      expect(starter.trying, isTrue, reason: 'the wait is not over');
      back.b.link.refuseOpen = null;
      starter.start();
      await back.settle();
      expect(back.app.status.link, LinkState.connected);
      expect(back.app.heldByYou, isFalse);
      expect(starter.trying, isFalse);
    });

    test('is not opened when it drops just after "Disconnect", before the link was closed', () async {
      final (back, starter, states) = await onCable(store: SlowSettings());
      final done = back.app.disconnect();
      back.b.link.drop();
      await done;
      await back.settle();
      await back.pass(const Duration(minutes: 5));
      expect(opens(states), 0);
      expect(starter.trying, isFalse);
    });

    test('after stop, nothing is opened; start watches again without opening a link that is up', () async {
      final (back, starter, states) = await onCable();
      starter.stop();
      await back.drop();
      await back.pass(const Duration(minutes: 5));
      expect(opens(states), 0);
      expect(await back.app.connect(), isTrue);
      await back.settle();
      states.clear();
      starter.start();
      await back.pass(const Duration(minutes: 1));
      expect(opens(states), 0, reason: 'the link was up');
      await back.drop();
      expect(opens(states), 1);
    });

    test('the port: the remembered one when it is there, else the only one there is', () {
      expect(portToOpen('/dev/bus/usb/001/004', ['/dev/bus/usb/001/004']), '/dev/bus/usb/001/004');
      expect(portToOpen('/dev/bus/usb/001/004', ['/dev/bus/usb/001/007']), '/dev/bus/usb/001/007');
      expect(portToOpen('/dev/bus/usb/001/004', []), '/dev/bus/usb/001/004');
      expect(portToOpen('/dev/bus/usb/001/004', ['/dev/bus/usb/001/007', '/dev/bus/usb/001/008']), '/dev/bus/usb/001/004');
      expect(portToOpen('/dev/bus/usb/001/004', ['/dev/bus/usb/001/008', '/dev/bus/usb/001/004']), '/dev/bus/usb/001/004');
      expect(portToOpen('/dev/bus/usb/001/004', ['/dev/bus/usb/001/007', '/dev/bus/usb/001/004']), '/dev/bus/usb/001/004');
    });
  });

  group('a Bluetooth radio that drops', () {
    test('is left to its own tries: nothing opens it a second time from outside', () async {
      final rig = await Rig.open(kept: const KeptRadio(RadioKind.bluetooth, boxId, name: boxName));
      final starter = StartConnect(rig.app, timer: rig.timers.call)..start();
      await pumpEventQueue();
      await rig.app.settled;
      expect(rig.app.status.isStarted, isTrue);
      int connects() => rig.ble.calls.where((c) => c == 'connect').length;
      expect(connects(), 1);
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      rig.box.drop(8);
      await pumpEventQueue();
      expect(starter.trying, isFalse);
      expect(connects(), 1);
      rig.timers.elapse(const Duration(seconds: 1));
      await pumpEventQueue();
      expect(connects(), 2);
      rig.timers.elapse(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(connects(), 3);
      expect(starter.trying, isFalse);
    });

    test('is tried after 1, 2, 5, 10 and 30 seconds, and then every 30 seconds without end', () async {
      final b = ble.Bench();
      await b.link.open();
      b.radio.connectError = ble.link133;
      b.radio.drop(19);
      await pumpEventQueue();
      for (var i = 0; i < 12; i++) {
        await b.fire();
      }
      expect(b.timers.asked.map((d) => d.inSeconds), [1, 2, 5, 10, 30, 30, 30, 30, 30, 30, 30, 30, 30]);
      expect(b.link.reconnecting, isTrue);
    });

    test('Bluetooth switched off ends the tries; switched on again they start over from 1 second', () async {
      final b = ble.Bench();
      await b.link.open();
      b.radio.connectError = ble.link133;
      b.radio.drop(19);
      await pumpEventQueue();
      await b.fire();
      await b.fire();
      b.phone.switchAdapter(BleAdapter.off);
      await pumpEventQueue();
      expect(b.timers.waiting, 0);
      b.phone.switchAdapter(BleAdapter.on);
      await pumpEventQueue();
      b.phone.switchAdapter(BleAdapter.on);
      await pumpEventQueue();
      expect(b.timers.waiting, 1, reason: 'said twice, one try');
      expect(b.timers.asked.last, const Duration(seconds: 1));
      b.radio.connectError = null;
      await b.fire();
      expect(b.link.state, LinkState.connected);
      expect(b.link.fault, isNull);
    });

    test('a link that could not be opened for Bluetooth being off is tried when it is switched on', () async {
      final b = ble.Bench()..phone.adapterNow = BleAdapter.off;
      await expectLater(b.link.open(), ble.throwsFault(LinkFault.bluetoothOff));
      expect(b.timers.waiting, 0);
      b.phone.switchAdapter(BleAdapter.on);
      await pumpEventQueue();
      expect(b.timers.asked, [const Duration(seconds: 1)]);
      await b.fire();
      expect(b.link.state, LinkState.connected);
    });

    test('Bluetooth switched on changes nothing for a link that is up, closed, waiting, or off for another reason', () async {
      final up = ble.Bench();
      await up.link.open();
      up.phone.switchAdapter(BleAdapter.on);
      await pumpEventQueue();
      expect(up.timers.asked, isEmpty);

      final waiting = ble.Bench();
      await waiting.link.open();
      waiting.radio.drop(19);
      await pumpEventQueue();
      waiting.phone.switchAdapter(BleAdapter.on);
      await pumpEventQueue();
      expect(waiting.timers.asked, hasLength(1));

      final paired = ble.Bench();
      await paired.link.open();
      paired.radio.drop(5);
      await pumpEventQueue();
      expect(paired.link.fault, LinkFault.pairingRefused);
      paired.phone.switchAdapter(BleAdapter.on);
      await pumpEventQueue();
      expect(paired.timers.asked, isEmpty);

      final closed = ble.Bench()..phone.adapterNow = BleAdapter.off;
      await expectLater(closed.link.open(), ble.throwsFault(LinkFault.bluetoothOff));
      await closed.link.close();
      closed.phone.switchAdapter(BleAdapter.on);
      await pumpEventQueue();
      expect(closed.timers.asked, isEmpty);
    });
  });

  group('the app\'s place on the phone', () {
    test('in front when resumed, and before Flutter has said anything; not otherwise', () {
      expect(isInFront(null), isTrue);
      expect(isInFront(AppLifecycleState.resumed), isTrue);
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached]) {
        expect(isInFront(state), isFalse, reason: state.name);
      }
    });

    testWidgets('follows Flutter, and says each change once', (tester) async {
      final lifecycle = WidgetsLifecycle();
      final said = <bool>[];
      lifecycle.changes.listen(said.add);
      expect(lifecycle.inFront, isTrue);
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.paused, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(lifecycle.inFront, isTrue);
      expect(said, [false, true]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });
}
