import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/battery.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/ui/strings.dart';

import 'support.dart';

void main() {
  group('the battery question', () {
    test('gives the millivolts, low byte first, and leaves the storage numbers behind them', () async {
      final (link, session) = await started();
      link.onSend = (_) => [
        [respBattery, 0x50, 0x0F, ...u32(120), ...u32(1400)],
      ];
      expect(await readBattery(session), 3920);
      expect(link.sent.last, [cmdGetBattery]);
    });

    // Older firmware answers with the voltage only (three bytes). Two bytes hold no voltage.
    for (final (what, answer, said) in [
      ('without storage numbers', [respBattery, 0x68, 0x10], 4200),
      ('of 0 millivolts', [respBattery, 0, 0], null),
      ('cut short', [respBattery, 0x68], null),
      ('of the largest number', [respBattery, 0xFF, 0xFF], 65535),
    ]) {
      test('an answer $what is $said', () async {
        final (link, session) = await started();
        link.onSend = (_) => [answer];
        expect(await readBattery(session), said);
      });
    }

    test('that the radio refuses fails as every request does', () async {
      final (link, session) = await started();
      link.onSend = (_) => [
        [1, 1],
      ];
      await expectLater(readBattery(session), throwsA(isA<RadioRefused>()));
    });
  });

  // Each step's first and last millivolt, and the two voltages just outside what a battery can have.
  test('the steps, at both of their edges', () {
    const edges = {
      0: null, 2799: null,
      2800: BatteryLevel.nearlyEmpty, 3499: BatteryLevel.nearlyEmpty,
      3500: BatteryLevel.low, 3699: BatteryLevel.low,
      3700: BatteryLevel.half, 3849: BatteryLevel.half,
      3850: BatteryLevel.good, 4099: BatteryLevel.good,
      4100: BatteryLevel.full, 4350: BatteryLevel.full,
      4351: null, 65535: null,
    };
    for (final MapEntry(key: millivolts, value: level) in edges.entries) {
      expect(batteryLevel(millivolts), level, reason: '$millivolts mV');
    }
  });

  test('every step has its own words, and an unknown one has none', () {
    expect([for (final level in BatteryLevel.values) strings.batteryWords(level)], [
      'Battery: full, or charging',
      'Battery: good',
      'Battery: about half',
      'Battery: low',
      'Battery: nearly empty. Charge it soon.',
    ]);
    expect(strings.batteryWords(null), isNull);
  });
}
