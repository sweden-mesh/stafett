import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/lou_settings.dart';

import 'lou_console.dart';

void main() {
  group('the power line', () {
    test('gives the profile, every switch in the radio\'s order, and the radio\'s sleep', () {
      final power = LouPower.tryParse('profile=recommended cpu=1 ble.sleep=1 light=0 idle=0 rx=on')!;
      expect(power.profile, 'recommended');
      expect(power.switches, {'cpu': true, 'ble.sleep': true, 'light': false, 'idle': false});
      expect(power.switches.keys.toList(), ['cpu', 'ble.sleep', 'light', 'idle']);
      expect(power.rx, 'on');
    });

    test('of a board with fewer switches has only those', () {
      expect(LouPower.tryParse('profile=off idle=0 gps=0 lna.off=0 rx=off')!.switches.keys, ['idle', 'gps', 'lna.off']);
    });

    test('is not read from an error, an unknown value, or a line with no profile', () {
      expect(LouPower.tryParse('Error, use off, recommended or extreme'), isNull);
      expect(LouPower.tryParse('profile=off cpu=2 rx=off'), isNull);
      expect(LouPower.tryParse('profile=off rx=sometimes'), isNull);
      expect(LouPower.tryParse('cpu=1 rx=off'), isNull);
      expect(LouPower.tryParse('Unknown command'), isNull);
      expect(LouPower.tryParse('profile=off cpu=1 oops rx=off'), isNull, reason: 'a word that is no key=value');
    });
  });

  group('the quiet line', () {
    test('gives the app rule and the hours', () {
      final quiet = LouQuiet.tryParse('app=on hours=22:00-07:05')!;
      expect(quiet.whileApp, isTrue);
      expect(quiet.from, '22:00');
      expect(quiet.to, '07:05');
    });

    test('with the hours off has none', () {
      final quiet = LouQuiet.tryParse('app=off hours=off')!;
      expect(quiet.whileApp, isFalse);
      expect(quiet.from, isNull);
      expect(quiet.to, isNull);
    });

    test('is not read when a part is missing or is no time', () {
      expect(LouQuiet.tryParse('app=on'), isNull);
      expect(LouQuiet.tryParse('hours=off'), isNull);
      expect(LouQuiet.tryParse('app=maybe hours=off'), isNull);
      expect(LouQuiet.tryParse('app=on hours=22-07'), isNull);
    });
  });

  test('a blocked sender is read with its number, its kind, and a name with any character in it', () {
    expect(LouBlocked.tryParse('0 key 0a1b2c3d4e5f'), const LouBlocked(index: 0, isKey: true, value: '0a1b2c3d4e5f'));
    expect(LouBlocked.tryParse('3 name Ada; B 🏡'), const LouBlocked(index: 3, isKey: false, value: 'Ada; B 🏡'));
    expect(LouBlocked.tryParse('name Ada'), isNull);
    expect(LouBlocked.tryParse('2 friend Ada'), isNull);
  });

  group('reading', () {
    test('asks for every part the radio has, and nothing is known before', () async {
      final (console, lou) = await settings(setUp: (c) {
        c.blocked = ['key 0a1b2c3d4e5f', 'name Ada; B'];
        c.rounding = 500;
        c.quietApp = 'on';
      });
      expect(lou.power, isNull);
      var told = 0;
      lou.changed.listen((_) => told++);
      await lou.read();
      await pumpEventQueue();
      expect(lou.power!.profile, 'off');
      expect(lou.lowBattery, 3300);
      expect(lou.rounding, 500);
      expect(lou.quiet!.whileApp, isTrue);
      expect(lou.blocked, const [
        LouBlocked(index: 0, isKey: true, value: '0a1b2c3d4e5f'),
        LouBlocked(index: 1, isKey: false, value: 'Ada; B'),
      ]);
      expect(lou.blockedRoom, 8);
      expect(lou.quickStart, isTrue);
      expect(told, 1);
      expect(console.lines, ['power', 'get lowbatt', 'get pos.round', 'get quiet', 'block', 'block show 0', 'block show 1', 'get boot.quick', 'lou']);
    });

    test('leaves out the parts the radio does not have', () async {
      final (console, lou) = await settings(setUp: (c) => c.has = 'power,lowbatt');
      await lou.read();
      expect(console.lines, ['power', 'get lowbatt', 'lou']);
      expect(lou.rounding, isNull);
      expect(lou.quiet, isNull);
      expect(lou.blocked, isNull);
      expect(lou.has('sos'), isFalse);
    });

    test('a part the radio answers badly for stays unknown, and the others are read', () async {
      final (console, lou) = await settings();
      console.instead['get lowbatt'] = 'Unknown command';
      console.instead['get pos.round'] = '> about 500';
      await lou.read();
      expect(lou.lowBattery, isNull);
      expect(lou.rounding, isNull);
      expect(lou.quiet, isNotNull);
      expect(lou.power, isNotNull);
    });

    test('the battery is low from the radio\'s own warning voltage down, and not at it', () async {
      for (final (battery, low) in [(3900, false), (3500, false), (3499, true), (3301, true)]) {
        final (_, lou) = await settings(setUp: (c) => c.battery = battery);
        await lou.read();
        expect(lou.batteryNow, battery);
        expect(lou.batteryWarnFrom, 3500);
        expect(lou.batteryLow, low, reason: '$battery mV');
      }
    });

    test('a radio with no battery fitted, or with the power-off off, is not warned about', () async {
      final (_, none) = await settings(setUp: (c) => c.battery = 0);
      await none.read();
      expect(none.batteryLow, isFalse);
      final (_, off) = await settings(setUp: (c) => c
        ..lowBattery = 0
        ..battery = 3100);
      await off.read();
      expect(off.batteryNow, isNull);
      expect(off.batteryLow, isFalse);
      final (_, unread) = await settings();
      expect(unread.batteryLow, isFalse);
    });

    test('a low-battery power-off that is off reads as 0', () async {
      final (_, lou) = await settings(setUp: (c) => c.lowBattery = 0);
      await lou.read();
      expect(lou.lowBattery, 0);
    });
  });

  group('power saving', () {
    test('a profile is set with one line and what the radio answers is what is kept', () async {
      final (console, lou) = await settings();
      await lou.setProfile('extreme');
      expect(console.lines.first, 'power extreme');
      expect(lou.power!.profile, 'extreme');
      expect(lou.power!.rx, 'deep');
      expect(lou.power!.switches.values, everyElement(isTrue));
    });

    test('one switch changed reads as custom, because the radio says so', () async {
      final (console, lou) = await settings();
      await lou.setProfile('recommended');
      await lou.setSwitch('idle', false);
      expect(console.lines, contains('set power.idle off'));
      expect(lou.power!.profile, 'custom');
      expect(lou.power!.switches['idle'], isFalse);
      expect(lou.power!.switches['cpu'], isTrue);
      await lou.setSwitch('idle', true);
      expect(console.lines, contains('set power.idle on'));
    });

    test('the radio\'s sleep is set by its level', () async {
      final (console, lou) = await settings();
      await lou.setRx('on');
      expect(console.lines.first, 'set power.rx on');
      expect(lou.power!.rx, 'on');
    });

    test('what holds the saving back is read again after a change', () async {
      final (console, lou) = await settings();
      console.held = 'wifi';
      await lou.setProfile('recommended');
      expect(lou.status.held, {'wifi'});
    });

    test('a switch the board does not have is refused in the radio\'s words, and nothing changes', () async {
      final (_, lou) = await settings();
      await lou.setProfile('recommended');
      await expectLater(
        lou.setSwitch('gps', true),
        throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', 'Error, no such switch on this board')),
      );
      expect(lou.power!.profile, 'recommended');
    });
  });

  group('the other settings', () {
    test('the low-battery power-off is set in millivolts, or off', () async {
      final (console, lou) = await settings();
      await lou.setLowBattery(3400);
      expect(lou.lowBattery, 3400);
      await lou.setLowBattery(0);
      expect(console.lines, ['set lowbatt 3400', 'set lowbatt off']);
      expect(lou.lowBattery, 0);
    });

    test('a voltage the radio refuses leaves the old one', () async {
      final (_, lou) = await settings();
      await lou.read();
      await expectLater(lou.setLowBattery(2000), throwsA(isA<LouRefused>()));
      expect(lou.lowBattery, 3300);
    });

    test('the rounding of the position is set in metres, or off', () async {
      final (console, lou) = await settings();
      await lou.setRounding(1000);
      expect(lou.rounding, 1000);
      await lou.setRounding(0);
      expect(console.lines, ['set pos.round 1000', 'set pos.round off']);
      expect(lou.rounding, 0);
    });

    test('the rounding kept is the one the radio answers, not the one asked for', () async {
      final (console, lou) = await settings();
      console.instead['set pos.round 100'] = '> 500 m';
      await lou.setRounding(100);
      expect(lou.rounding, 500);
    });

    test('quiet hours are set after the radio was told the phone\'s time zone', () async {
      final (console, lou) = await settings();
      await lou.setQuietHours('22:00', '07:00', zone: const Duration(hours: 1));
      expect(console.lines.take(2), ['set tz.offset 1', 'set quiet.hours 22:00-07:00']);
      expect(lou.quiet!.from, '22:00');
    });

    test('switching the hours off tells the radio no time zone', () async {
      final (console, lou) = await settings();
      await lou.setQuietHours(null, null, zone: const Duration(hours: 1));
      expect(console.zone, isNull);
    });

    test('a time zone is written in hours, with halves and quarters, east and west', () {
      expect(LouSettings.zoneHours(Duration.zero), '0');
      expect(LouSettings.zoneHours(const Duration(hours: 2)), '2');
      expect(LouSettings.zoneHours(const Duration(hours: -5)), '-5');
      expect(LouSettings.zoneHours(const Duration(hours: 5, minutes: 30)), '5.5');
      expect(LouSettings.zoneHours(const Duration(hours: 5, minutes: 45)), '5.75');
      expect(LouSettings.zoneHours(const Duration(hours: -3, minutes: -30)), '-3.5');
    });

    test('a radio that will not take the time zone is not given the hours', () async {
      final (console, lou) = await settings();
      console.instead['set tz.offset 1'] = 'Error, must be from -12 to +14';
      await expectLater(lou.setQuietHours('22:00', '07:00', zone: const Duration(hours: 1)), throwsA(isA<LouRefused>()));
      expect(console.quietHours, 'off');
    });

    test('the time zone is kept right at a start only for a radio with quiet hours', () async {
      final (console, lou) = await settings();
      await lou.read();
      await lou.keepZone(const Duration(hours: 2));
      expect(console.zone, isNull, reason: 'no quiet hours: the radio\'s zone is not this app\'s to set');
      await lou.setQuietHours('22:00', '07:00');
      await lou.keepZone(const Duration(hours: 2));
      expect(console.zone, '2');
    });

    test('quiet hours with only one of the two times are switched off', () async {
      final (console, lou) = await settings();
      await lou.setQuietHours('22:00', null);
      await lou.setQuietHours(null, '07:00');
      expect(console.lines.where((l) => l.startsWith('set ')), ['set quiet.hours off', 'set quiet.hours off']);
    });

    test('quiet while an app is connected, and the quiet hours, are read back from the radio', () async {
      final (console, lou) = await settings();
      await lou.setQuietWhileApp(true);
      expect(lou.quiet!.whileApp, isTrue);
      await lou.setQuietHours('22:00', '07:00');
      expect(lou.quiet!.from, '22:00');
      expect(lou.quiet!.to, '07:00');
      expect(lou.quiet!.whileApp, isTrue);
      await lou.setQuietHours(null, null);
      expect(lou.quiet!.from, isNull);
      expect(console.lines.where((l) => l.startsWith('set ')), ['set quiet.app on', 'set quiet.hours 22:00-07:00', 'set quiet.hours off']);
    });

    test('a sender is blocked by key or by name and unblocked by the number the radio gives', () async {
      final (console, lou) = await settings();
      await lou.blockKey('0a1b2c3d4e5f');
      await lou.blockName('Ada');
      expect(lou.blocked!.map((b) => (b.isKey, b.value)), [(true, '0a1b2c3d4e5f'), (false, 'Ada')]);
      await lou.unblock(lou.blocked!.first);
      expect(console.lines, contains('block del 0'));
      expect(lou.blocked, const [LouBlocked(index: 0, isKey: false, value: 'Ada')]);
    });

    test('a name is found blocked only when it is that name exactly', () async {
      final (_, lou) = await settings(setUp: (c) => c.blocked = ['name Ada', 'key 0a0b0c0d0e0f']);
      expect(lou.canBlock, isFalse, reason: 'not read yet');
      await lou.read();
      expect(lou.canBlock, isTrue);
      expect(lou.blockOfName('Ada')!.index, 0);
      expect(lou.blockOfName('Adam'), isNull);
      expect(lou.blockOfName('ada'), isNull);
      expect(lou.blockOfName('0a0b0c0d0e0f'), isNull, reason: 'a key is no name');
    });

    test('a person is found blocked by the start of their key, whole or the six bytes of an unknown sender', () async {
      final (_, lou) = await settings(setUp: (c) => c.blocked = ['name 0a0b0c0d0e0f1011', 'key 0A0b0c0d0e0f']);
      await lou.read();
      final key = List<int>.generate(32, (i) => 0x0a + i);
      expect(lou.blockOfKey(key)!.index, 1);
      expect(lou.blockOfKey(key.sublist(0, 6))!.index, 1);
      expect(lou.blockOfKey([0x0b, ...key.sublist(1)]), isNull);
      expect(lou.blockOfKey(key.sublist(0, 5)), isNull, reason: 'less of a key than the entry holds');
    });

    test('a radio that cannot block has nothing to find and cannot block', () async {
      final (_, lou) = await settings(setUp: (c) => c.has = 'power');
      await lou.read();
      expect(lou.canBlock, isFalse);
      expect(lou.blockOfName('Ada'), isNull);
      expect(lou.blockOfKey(List.filled(32, 1)), isNull);
      expect(lou.blockedFull, isFalse);
    });

    test('the list is full at the radio\'s own number', () async {
      final (_, lou) = await settings(setUp: (c) => c.blocked = [for (var i = 0; i < 8; i++) 'name n$i']);
      await lou.read();
      expect(lou.blockedFull, isTrue);
      await lou.unblock(lou.blocked!.last);
      expect(lou.blockedFull, isFalse);
    });

    test('a full list refuses one more and stays as it is', () async {
      final (_, lou) = await settings(setUp: (c) => c.blocked = [for (var i = 0; i < 8; i++) 'name n$i']);
      await lou.read();
      await expectLater(lou.blockName('one more'), throwsA(isA<LouRefused>()));
      expect(lou.blocked!.length, 8);
    });
  });

  group('the alarm', () {
    test('goes out with the phone\'s position when there is one, to five decimals', () async {
      final (console, lou) = await settings();
      expect(await lou.sendSos(latitude: 57.123456, longitude: 14.6), '!SOS 57.12346,14.60000 bat78%');
      expect(console.lines, ['sos 57.12346,14.60000']);
    });

    test('goes out without a position when the phone has none, or only half of one', () async {
      final (console, lou) = await settings();
      expect(await lou.sendSos(), '!SOS no GPS bat78%');
      await lou.sendSos(latitude: 57.1);
      expect(console.lines, ['sos', 'sos']);
    });

    test('the all-clear is its own line', () async {
      final (console, lou) = await settings();
      expect(await lou.sendAllClear(), '!ALLCLEAR bat78%');
      expect(console.lines, ['sos clear']);
    });

    test('that the radio refuses says so in the radio\'s words', () async {
      final (console, lou) = await settings();
      console.instead['sos'] = 'Error, sent less than a minute ago, wait 42 s';
      await expectLater(
        lou.sendSos(),
        throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', contains('wait 42 s'))),
      );
    });
  });

  test('an alarm to a radio without the command did not go', () async {
    final (console, lou) = await settings();
    console.instead['sos'] = 'Unknown command';
    await expectLater(lou.sendSos(), throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', 'Unknown command')));
  });

  test('the late answer to another command says neither that an alarm went nor that it did not', () async {
    final (console, lou) = await settings();
    for (final other in ['> queued', 'OK', '> 3300', '> sent: !ALLCLEAR bat78%', 'Error, use on or off', 'Error, no such entry']) {
      console.instead['sos'] = other;
      await expectLater(lou.sendSos(), throwsA(isA<LouRefused>().having((e) => e.answer, 'answer to $other', isNull)));
    }
    console.instead['sos clear'] = '> sent: !SOS bat78%';
    await expectLater(lou.sendAllClear(), throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', isNull)));
  });

  test('each of the radio\'s own refusals of an alarm is a no', () async {
    final (console, lou) = await settings();
    for (final no in ['Error, sent less than a minute ago, wait 42 s', 'Error, not sent', 'Error, use: sos | sos <lat>,<lon> | sos clear']) {
      console.instead['sos'] = console.instead['sos clear'] = no;
      await expectLater(lou.sendSos(), throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', no)));
      await expectLater(lou.sendAllClear(), throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', no)));
    }
  });

  test('an answer without a place says nothing about an alarm that had one', () async {
    final (console, lou) = await settings();
    console.instead['sos 57.12346,14.60000'] = '> sent: !SOS no GPS bat78%';
    await expectLater(
      lou.sendSos(latitude: 57.123456, longitude: 14.6),
      throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', isNull)),
    );
  });

  test('a radio that does not answer is a refusal with no answer, not a crash', () async {
    final (console, lou) = await settings();
    console.silent = true;
    await expectLater(lou.setRounding(100), throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', isNull)));
    await lou.read();
    expect(lou.power, isNull);
  });

  test('put away, it tells nothing more', () async {
    final (_, lou) = await settings();
    await lou.dispose();
    await lou.setRounding(100);
    expect(lou.rounding, 100);
  });
}
