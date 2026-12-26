import 'dart:convert';
import 'dart:typed_data';

import 'package:stafett/src/app/lou_settings.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/lou_radio.dart';

import '../radio/support.dart';

const all = 'power,lowbatt,region,block,privacy,sos,quiet,resend,usb,bootquick';

/// A lou radio's console, as far as the settings go: it keeps state and answers as the firmware does.
class Console {
  String has = all;
  String profile = 'off';
  Map<String, bool> switches = {'cpu': false, 'ble.sleep': false, 'light': false, 'idle': false};
  String rx = 'off';
  String held = '-';
  int lowBattery = 3300;

  /// What the battery has now, in millivolts.
  int battery = 3900;
  int rounding = 0;
  bool quickStart = true;
  String quietApp = 'off', quietHours = 'off';

  /// The time zone the radio was last told, as it was written; null while it was told none.
  String? zone;
  List<String> blocked = [];
  bool silent = false;

  /// The cable breaks in the middle of a line: an error that is none of the link's own.
  bool broken = false;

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
    if (broken) throw StateError('the port is gone');
    if (silent) return const [];
    return [
      [29, ...utf8.encode(instead[line] ?? answerLine(line))],
    ];
  }

  /// The console's own answer to one line.
  String answerLine(String line) {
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
    if (line == 'get lowbatt') return lowBattery == 0 ? '> off' : '> $lowBattery mV (battery $battery mV, warn from ${lowBattery + 200} mV)';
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
    if (line == 'get boot.quick') return quickStart ? '> on' : '> off';
    if (line.startsWith('set boot.quick ')) {
      final v = line.substring(15);
      if (v != 'on' && v != 'off') return 'Error, use on or off';
      quickStart = v == 'on';
      return '> $v, from the next start';
    }
    if (line.startsWith('set tz.offset ')) {
      zone = line.substring(14);
      return 'OK';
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
