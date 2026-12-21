import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_update.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../app/app_update_test.dart' show FakeInstaller, FakeWeb, answer, release;
import 'first_run_support.dart';
import 'support.dart' show loadFonts;

const kept = KeptRadio(RadioKind.bluetooth, boxId, name: boxName);

/// The app with a remembered radio and GitHub on a fake, its releases as [releases].
Future<(Updates, FakeInstaller)> openWith(WidgetTester tester, List<Map<String, Object?>> releases, {String? sum, Completer<void>? hold}) async {
  final dir = Directory.systemTemp.createTempSync('stafett-update-ui');
  addTearDown(() => dir.deleteSync(recursive: true));
  final web = FakeWeb();
  answer(web, releases, sum: sum);
  web.hold = hold;
  final installer = FakeInstaller(dir.path);
  final updates = Updates(AppUpdate(web, MemoryChatStore(), current: '0.1.0-beta.8'), installer);
  final rig = await openRig(tester, kept: kept);
  await showShell(tester, rig, updates: updates);
  await settle(tester);
  return (updates, installer);
}

String words(WidgetTester tester, String key) => tester.widget<Text>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)).first).data!;

Future<void> openSettings(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('status-line')));
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
  await settle(tester);
}

void main() {
  setUpAll(loadFonts);

  group('a newer beta (NEWCOMER-APP-22)', () {
    testWidgets('a band on the list says so, and "Update" hands the checked APK to the installer', (tester) async {
      final (_, installer) = await openWith(tester, [release('0.1.0-beta.9')]);
      expect(tester.widget<Text>(find.byKey(const Key('band-update'))).data, 'Stafett 0.1.0-beta.9 is available');
      await tester.tap(find.byKey(const Key('band-update-now')));
      for (var i = 0; i < 3; i++) {
        await settle(tester);
      }
      expect(installer.installed, hasLength(1));
      expect(installer.installed.single, endsWith('stafett-0.1.0-beta.9.apk'));
    });

    testWidgets('the same version, an older one, or GitHub out of reach: no band', (tester) async {
      await openWith(tester, [release('0.1.0-beta.8'), release('0.1.0-beta.7')]);
      expect(find.byKey(const Key('band-update')), findsNothing);
      await openWith(tester, []);
      expect(find.byKey(const Key('band-update')), findsNothing);
    });

    testWidgets('Settings offers it under the version; a damaged download is refused and said so', (tester) async {
      final (_, installer) = await openWith(tester, [release('0.1.0-beta.9')], sum: '${sha256.convert([1, 2, 3])}');
      await openSettings(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('update-now')), 200);
      expect(tester.widget<Text>(find.byKey(const Key('update-words'))).data, 'Stafett 0.1.0-beta.9 is available');
      await tester.tap(find.byKey(const Key('update-now')));
      for (var i = 0; i < 3; i++) {
        await settle(tester);
      }
      expect(installer.installed, isEmpty);
      expect(
        tester.widget<Text>(find.byKey(const Key('update-words'))).data,
        'The download was damaged, so nothing was installed. Press Update to fetch it again.',
      );
    });

    testWidgets('while it runs, a bar stands in the place of "Update", on the list and in Settings (NEWCOMER-APP-37)', (tester) async {
      final hold = Completer<void>();
      final (updates, installer) = await openWith(tester, [release('0.1.0-beta.9')], hold: hold);
      await tester.tap(find.byKey(const Key('band-update-now')));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(updates.state, UpdateState.downloading);
      expect(find.byKey(const Key('band-update-now')), findsNothing, reason: 'the button is gone');
      final bar = tester.widget<LinearProgressIndicator>(find.byKey(const Key('update-progress')));
      expect(bar.value, closeTo(0.5, 0.1), reason: 'filled as far as the download has come');
      expect(find.bySemanticsLabel('Download of the update'), findsOneWidget);
      await openSettings(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('update-words')), 200);
      expect(find.byKey(const Key('update-now')), findsNothing);
      expect(find.byKey(const Key('update-progress')), findsWidgets);
      hold.complete();
      for (var i = 0; i < 3; i++) {
        await settle(tester);
      }
      expect(installer.installed, hasLength(1));
      expect(find.byKey(const Key('update-progress')), findsNothing, reason: 'Android has it: the bar is gone');
      expect(find.byKey(const Key('update-now')), findsOneWidget);
    });

    testWidgets('a failed download brings "Update" back with what went wrong', (tester) async {
      final hold = Completer<void>();
      final (updates, installer) = await openWith(tester, [release('0.1.0-beta.9')], sum: '${sha256.convert([1, 2, 3])}', hold: hold);
      await openSettings(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('update-now')), 200);
      await tester.tap(find.byKey(const Key('update-now')));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(find.byKey(const Key('update-now')), findsNothing);
      expect(find.byKey(const Key('update-progress')), findsOneWidget);
      hold.complete();
      for (var i = 0; i < 3; i++) {
        await settle(tester);
      }
      expect(installer.installed, isEmpty);
      expect(updates.state, UpdateState.damaged);
      expect(find.byKey(const Key('update-progress')), findsNothing);
      expect(find.byKey(const Key('update-now')), findsOneWidget);
    });

    testWidgets('Settings shows nothing when there is nothing newer', (tester) async {
      await openWith(tester, [release('0.1.0-beta.8')]);
      await openSettings(tester);
      expect(find.byKey(const Key('version')), findsOneWidget);
      expect(find.byKey(const Key('update-now')), findsNothing);
      expect(find.byKey(const Key('update-words')), findsNothing);
    });
  });
}
