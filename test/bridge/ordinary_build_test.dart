import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every file of the app that [start] brings into a build, by its imports, exports and parts.
Set<String> filesOf(String start) {
  final seen = <String>{}, left = [start];
  while (left.isNotEmpty) {
    final file = left.removeLast();
    if (!seen.add(file)) continue;
    for (final match in RegExp(r'''^(?:import|export|part)\s[^;]*;''', multiLine: true).allMatches(File(file).readAsStringSync())) {
      // A conditional import names more than one file: all of them count.
      for (final name in RegExp(r'''['"]([^'"]+\.dart)['"]''').allMatches(match[0]!)) {
        final uri = name[1]!;
        if (uri.startsWith('package:stafett/')) {
          left.add('lib/${uri.substring('package:stafett/'.length)}');
        } else if (!uri.contains(':')) {
          left.add(Uri.parse(file).resolve(uri).path);
        }
      }
    }
  }
  return seen;
}

void main() {
  test('Stafett holds nothing of the GPS bridge', () {
    final files = filesOf('lib/main.dart');
    expect(files.length, greaterThan(100), reason: 'the imports were followed');
    expect(files.where((file) => file.contains('bridge')), isEmpty);
  });

  test('the bridge is started from its own file', () {
    expect(filesOf('lib/bridge/main.dart'), contains('lib/bridge/gps_bridge.dart'));
  });

  test('the Android side is in the bridge\'s build only', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('val bridgeBuild = providers.gradleProperty("stafett.bridge").orNull == "true"'));
    expect(gradle, contains('applicationId = if (bridgeBuild) "se.telamon.stafett.bridge" else "se.telamon.stafett"'));
    final block = gradle.substring(gradle.indexOf('    if (bridgeBuild) {'));
    final inside = block.substring(0, block.indexOf('\n    }'));
    expect('src/bridge'.allMatches(gradle).length, 'src/bridge'.allMatches(inside).length, reason: 'nowhere else');
    for (final place in ['main', 'play', 'sideload', 'debug', 'profile']) {
      for (final file in Directory('android/app/src/$place').listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.kt') && !file.path.endsWith('.xml')) continue;
        expect(file.readAsStringSync(), isNot(contains('BridgeService')), reason: file.path);
      }
    }
    for (final properties in ['android/gradle.properties', 'android/key.properties']) {
      final file = File(properties);
      if (file.existsSync()) expect(file.readAsStringSync(), isNot(contains('stafett.bridge')));
    }
  });
}
