import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stafett/bridge/main.dart';
import 'package:stafett/bridge/phone.dart';
import 'package:stafett/bridge/radios.dart';
import 'package:stafett/bridge/sender.dart';
import 'package:stafett/bridge/server.dart';
import 'package:stafett/bridge/shelf.dart';
import 'package:stafett/src/link/ble_radio.dart';

import '../link/fake_ble_radio.dart';

/// Keeps what it was sent, and under which name.
class NamedServer extends GpsServer {
  NamedServer(String device, this.has) : super('https://gps.example', 'k', device);

  final List<(String, String)> has;
  Taken taken = Taken.yes;

  @override
  Future<Taken> sendReadings(String run, List<String> readings) async {
    if (taken == Taken.yes) has.addAll([for (final reading in readings) (device, reading)]);
    return taken;
  }

  @override
  Future<Taken> sendAnswer(int id, String answer) async {
    if (taken == Taken.yes) has.add((device, answer));
    return taken;
  }
}

class StillPhone implements Phone {
  int starts = 0;
  @override
  Future<void> start() async => starts++;
  @override
  Future<void> stop() async {}
  @override
  Future<Look> look() async => const Look(1);
}

void main() {
  late Directory folder;
  late Map<String, Sender> senders;
  late Shelf choice;
  late List<(String, String)> has;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('radios');
    has = [];
    choice = await Shelf.open(databaseFactoryFfi, '${folder.path}/choice.db');
    senders = {
      for (final device in ['mob3', 't096'])
        device: Sender(await Shelf.open(databaseFactoryFfi, '${folder.path}/$device.db'), NamedServer(device, has)),
    };
  });
  tearDown(() async {
    await choice.close();
    for (final one in senders.values) {
      await one.shelf.close();
    }
    folder.deleteSync(recursive: true);
  });

  group('the list', () {
    test('gives each radio the name its readings are stored under, and no name to another', () {
      final radios = Radios.parse('MeshCore-Mob = 3=mob3; MeshCore-T096=t096');
      expect(radios.devices, ['mob3', 't096']);
      expect(radios.deviceOf('MeshCore-Mob = 3'), 'mob3', reason: 'a radio\'s own name may hold the sign');
      expect(radios.deviceOf('MeshCore-T096 '), 't096');
      for (final other in ['', 'MeshCore-T0', 'meshcore-t096', 'MeshCore-T096 2']) {
        expect(radios.deviceOf(other), isNull, reason: other);
      }
    });

    for (final wrong in ['', 'MeshCore-T096', '=t096', 'A=', 'A=x;', 'A=x;A=y', 'A=x;B=x']) {
      test('that says "$wrong" is refused', () => expect(() => Radios.parse(wrong), throwsArgumentError));
    }
  });

  group('what waits from the radio that is not measured', () {
    test('goes under its own name, and that of the measured one is left to its bridge', () async {
      await senders['mob3']!.shelf.keep('a', 1, '{"n": 1}');
      await senders['mob3']!.shelf.keepAnswer(5, 'said');
      await senders['t096']!.shelf.keep('b', 1, '{"n": 1}');
      final others = Others(senders)..measured = 't096';
      await others.send();
      expect(has, [('mob3', 'said'), ('mob3', '{"n": 1}')]);
      expect(others.waiting, 0);
      expect(await senders['t096']!.shelf.count(), (1, 0));
    });

    test('is counted while the server is away, and does not stop the next one', () async {
      (senders['mob3']!.server as NamedServer).taken = Taken.later;
      await senders['mob3']!.shelf.keep('a', 1, '{"n": 1}');
      await senders['mob3']!.shelf.keepAnswer(5, 'said');
      await senders['t096']!.shelf.keep('b', 1, '{"n": 2}');
      final others = Others(senders);
      await others.send();
      expect(others.waiting, 1);
      expect(await senders['mob3']!.shelf.oldestAnswer(), (id: 5, answer: 'said'));
      expect(has, [('t096', '{"n": 2}')]);
    });
  });

  group('the screen', () {
    late FakeBleRadio bluetooth;
    late StillPhone phone;
    late int answer; // Android's own: 1 allowed, 0 refused

    setUp(() {
      bluetooth = FakeBleRadio();
      phone = StillPhone();
      answer = 1;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async => {for (final one in call.arguments as List) one as int: answer},
      );
    });

    /// The database works outside the test's own clock.
    Future<void> rest(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
    }

    Future<void> show(WidgetTester tester, {String list = 'MeshCore-Mob3=mob3;MeshCore-T096=t096'}) async {
      await tester.pumpWidget(MaterialApp(
        home: BridgeScreen(radios: Radios.parse(list), choice: choice, senders: senders, radio: bluetooth, phone: phone),
      ));
      await rest(tester);
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await rest(tester);
      await tester.pump(const Duration(minutes: 1));
    }

    testWidgets('a radio that is not on the list cannot be chosen, one that is gets its own shelf', (tester) async {
      await show(tester);
      bluetooth
        ..see(const FoundRadio(id: '1', name: 'MeshCore-Neighbour', signal: -50))
        ..see(const FoundRadio(id: '2', name: 'MeshCore-T096', signal: -60));
      await rest(tester);
      await tester.tap(find.text('MeshCore-Neighbour'));
      await rest(tester);
      expect(phone.starts, 0);
      expect(find.text('Not one of ours to measure'), findsOneWidget);

      await tester.tap(find.text('MeshCore-T096'));
      await rest(tester);
      expect(phone.starts, 1);
      expect(find.text('MeshCore-T096'), findsOneWidget);
      expect([for (final one in senders.entries) if (one.value.onCount != null) one.key], ['t096']);
      expect(bluetooth.devices.keys, ['2']);
      await close(tester);
    });

    testWidgets('says what is missing: a permission, or Bluetooth itself', (tester) async {
      answer = 0;
      await show(tester);
      expect(find.textContaining('Allow both'), findsOneWidget);
      expect(bluetooth.calls, isEmpty);
      await close(tester);

      answer = 1;
      bluetooth.adapterNow = BleAdapter.off;
      await show(tester);
      expect(find.byType(Text), findsNWidgets(4), reason: 'the title, what is wrong, the question and the button');
      bluetooth.adapterNow = BleAdapter.on;
      await tester.tap(find.text('Search again'));
      await rest(tester);
      expect(bluetooth.scanning, isTrue);
      await close(tester);
    });

    testWidgets('after a change of radio each pile still goes under its own name', (tester) async {
      await tester.runAsync(() async {
        await choice.set('radio', '2');
        await choice.set('name', 'MeshCore-T096');
      });
      await show(tester);
      await tester.tap(find.text('Another radio'));
      await rest(tester);
      bluetooth.see(const FoundRadio(id: '1', name: 'MeshCore-Mob3', signal: -50));
      await rest(tester);
      await tester.tap(find.text('MeshCore-Mob3'));
      await rest(tester);
      expect(phone.starts, 2);
      await tester.runAsync(() async {
        await senders['t096']!.shelf.keep('b', 1, 'left behind');
        await senders['mob3']!.shelf.keep('a', 1, 'new');
        expect((await choice.setting('radio'), await choice.setting('name')), ('1', 'MeshCore-Mob3'));
      });
      await tester.pump(const Duration(seconds: 31));
      await rest(tester);
      expect(has, unorderedEquals([('t096', 'left behind'), ('mob3', 'new')]));
      await close(tester);
    });

    testWidgets('only the other radio\'s pile is shown as the other\'s', (tester) async {
      for (final one in senders.values) {
        (one.server as NamedServer).taken = Taken.later;
      }
      await tester.runAsync(() async {
        await choice.set('radio', '2');
        await choice.set('name', 'MeshCore-T096');
        for (var n = 1; n <= 3; n++) {
          await senders['t096']!.shelf.keep('b', n, '{}');
        }
        await senders['mob3']!.shelf.keep('a', 1, '{}');
      });
      await show(tester);
      await tester.pump(const Duration(seconds: 31));
      await rest(tester);
      expect(find.text('Waiting to be sent: 3'), findsOneWidget);
      expect(find.text('Waiting from the other radio: 1'), findsOneWidget);
      await close(tester);
    });

    testWidgets('the chosen radio is kept over a restart, but not when the list has lost it', (tester) async {
      await tester.runAsync(() async {
        await choice.set('radio', '2');
        await choice.set('name', 'MeshCore-T096');
      });
      await show(tester);
      expect(phone.starts, 1);
      expect(bluetooth.devices.keys, ['2']);
      await close(tester);

      await show(tester, list: 'MeshCore-Mob3=mob3');
      expect(phone.starts, 1);
      expect(find.text('Choose the radio to measure.'), findsOneWidget);
      await close(tester);
    });
  });
}
