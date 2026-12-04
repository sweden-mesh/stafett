import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/lou_settings.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/lou_radio.dart';

import '../radio/support.dart';

const all = 'power,lowbatt,region,block,privacy,sos,quiet,resend,usb';

/// A lou radio's console, as far as the settings go: it keeps state and answers as the firmware does.
class Console {
  String has = all;
  String profile = 'off';
  Map<String, bool> switches = {'cpu': false, 'ble.sleep': false, 'light': false, 'idle': false};
  String rx = 'off';
  String held = '-';
  int lowBattery = 3300;
  int rounding = 0;
  String quietApp = 'off', quietHours = 'off';
  List<String> blocked = [];
  bool silent = false;

  /// Every line the app sent.
  final List<String> lines = [];

  /// Answers given instead of the console's own, by line.
  final Map<String, String> instead = {};

  String get powerLine => 'profile=$profile ${switches.entries.map((e) => '${e.key}=${e.value ? 1 : 0}').join(' ')} rx=$rx';
  String get louLine => 'lou=1 chip=esp32 has=$has power=$profile pm=1 held=$held region=learning lowbatt=$lowBattery';

  Iterable<List<int>> answer(Uint8List f) {
    if (f[0] != 66) return radio()(f);
    final line = utf8.decode(f.sublist(1));
    lines.add(line);
    if (silent) return const [];
    return [
      [29, ...utf8.encode(instead[line] ?? _answer(line))],
    ];
  }

  String _answer(String line) {
    if (line == 'lou') return louLine;
    if (line == 'power') return powerLine;
    if (line.startsWith('power ')) {
      profile = line.substring(6);
      switches.updateAll((_, _) => profile != 'off');
      rx = profile == 'extreme' ? 'deep' : 'off';
      return powerLine;
    }
    if (line.startsWith('set power.rx ')) {
      rx = line.substring(13);
      profile = 'custom';
      return powerLine;
    }
    if (line.startsWith('set power.')) {
      final parts = line.substring(10).split(' ');
      if (!switches.containsKey(parts[0])) return 'Error, no such switch on this board';
      switches[parts[0]] = parts[1] == 'on';
      profile = 'custom';
      return powerLine;
    }
    if (line == 'get lowbatt') return lowBattery == 0 ? '> off' : '> $lowBattery mV (battery 3900 mV, warn from ${lowBattery + 200} mV)';
    if (line.startsWith('set lowbatt ')) {
      final v = line.substring(12);
      if (v != 'off' && (int.parse(v) < 3000 || int.parse(v) > 3600)) return 'Error, use off or 3000 to 3600 (mV)';
      lowBattery = v == 'off' ? 0 : int.parse(v);
      return lowBattery == 0 ? '> off' : '> $lowBattery mV';
    }
    if (line == 'get pos.round') return rounding == 0 ? '> off' : '> $rounding m';
    if (line.startsWith('set pos.round ')) {
      final v = line.substring(14);
      rounding = v == 'off' ? 0 : int.parse(v);
      return rounding == 0 ? '> off' : '> $rounding m';
    }
    if (line == 'get quiet') return '> app=$quietApp hours=$quietHours';
    if (line.startsWith('set quiet.app ')) return '> ${quietApp = line.substring(14)}';
    if (line.startsWith('set quiet.hours ')) return '> ${quietHours = line.substring(16)}';
    if (line == 'block') return '> ${blocked.length} of 8${[for (var i = 0; i < blocked.length; i++) '; $i ${blocked[i]}'].join()}';
    if (line.startsWith('block show ')) {
      final n = int.parse(line.substring(11));
      return n < blocked.length ? '> $n ${blocked[n]}' : 'Error, no such entry';
    }
    if (line.startsWith('block key ') || line.startsWith('block name ')) {
      if (blocked.length == 8) return 'Error, the list is full';
      blocked.add(line.substring(6));
      return '> ${blocked.length} of 8';
    }
    if (line.startsWith('block del ')) {
      blocked.removeAt(int.parse(line.substring(10)));
      return '> ${blocked.length} of 8';
    }
    if (line == 'sos clear') return '> sent: !ALLCLEAR bat78%';
    if (line == 'sos') return '> sent: !SOS no GPS bat78%';
    if (line.startsWith('sos ')) return '> sent: !SOS ${line.substring(4)} bat78%';
    return 'Unknown command';
  }
}

Future<(Console, LouSettings)> settings({void Function(Console)? setUp}) async {
  final console = Console();
  setUp?.call(console);
  final link = ScriptedLink()..onSend = radio();
  await link.open();
  final session = sessionOn(link);
  await session.start();
  link.onSend = console.answer;
  final lou = LouSettings(session, LouStatus.tryParse(console.louLine)!);
  return (console, lou);
}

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
      expect(told, 1);
      expect(console.lines, ['power', 'get lowbatt', 'get pos.round', 'get quiet', 'block', 'block show 0', 'block show 1', 'lou']);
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

  test('an alarm the radio answers for without saying "sent" did not go out', () async {
    final (console, lou) = await settings();
    console.instead['sos'] = '> queued';
    await expectLater(lou.sendSos(), throwsA(isA<LouRefused>().having((e) => e.answer, 'answer', 'queued')));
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
