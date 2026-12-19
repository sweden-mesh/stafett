import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/version.dart';

void main() {
  test('the version shown in Settings is the one in pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    final version = line.substring('version:'.length).trim().split('+').first;
    expect(stafettVersion, version);
  });
}
