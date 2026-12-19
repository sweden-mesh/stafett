import 'dart:async';
import 'dart:io';

import 'package:stafett/src/radio/preset_table.dart';

/// Every test sees the country presets the APK ships, as the app does after its start.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  presetTable = PresetTable.parse(File('assets/presets.json').readAsStringSync());
  await testMain();
}
