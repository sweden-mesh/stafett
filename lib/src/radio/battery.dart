import 'dart:typed_data';

import 'radio_session.dart';

/// The companion protocol's battery question, which every companion radio answers: the voltage in
/// millivolts, then how full its storage is. It goes between the phone and the radio only.
const int cmdGetBattery = 20;
const int respBattery = 12;

/// How full a battery is, in the steps its voltage can tell. The radio knows no more than the
/// voltage, and that falls slowly and unevenly: a percentage would be made up.
enum BatteryLevel { full, good, half, low, nearlyEmpty }

/// The radio's battery voltage in millivolts, or null when it says 0: no battery is measured. Fails
/// as [RadioSession.request] does.
Future<int?> readBattery(RadioSession session) async {
  final answer = await session.request(Uint8List.fromList(const [cmdGetBattery]), expect: const {respBattery});
  if (answer.length < 3) return null;
  final millivolts = answer[1] | answer[2] << 8;
  return millivolts == 0 ? null : millivolts;
}

/// The level of one lithium-ion cell, which the radios are built for. Null for a voltage such a cell
/// does not have: no battery is fitted, or something else is measured. From 4.1 V it is full or on a
/// charger, which the voltage does not tell apart. Under 3.5 V is where a lou radio warns too.
BatteryLevel? batteryLevel(int millivolts) => switch (millivolts) {
  < 2800 || > 4350 => null,
  < 3500 => BatteryLevel.nearlyEmpty,
  < 3700 => BatteryLevel.low,
  < 3850 => BatteryLevel.half,
  < 4100 => BatteryLevel.good,
  _ => BatteryLevel.full,
};
