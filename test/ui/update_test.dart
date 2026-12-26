import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_update.dart';
import 'package:stafett/src/app/play_update.dart';
import 'package:stafett/src/background/app_lifecycle.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../app/app_update_test.dart' show FakeInstaller, FakeWeb, answer, release;
import '../background/support.dart' show FakeLifecycle;
import '../app/play_update_test.dart' show FakePlay, playUpdates;
import 'first_run_support.dart';
import 'support.dart' show loadFonts;

const kept = KeptRadio(RadioKind.bluetooth, boxId, name: boxName);

/// The app with a remembered radio and GitHub on a fake, its releases as [releases].
Future<(Updates, FakeInstaller)> openWith(
  WidgetTester tester,
  List<Map<String, Object?>> releases, {
  String? sum,
  Completer<void>? hold,
  MemoryChatStore? store,
  bool play = false,
  ThemeMode mode = ThemeMode.light,
  AppLifecycle lifecycle = const AlwaysInFront(),
  DateTime Function() now = DateTime.now,
  double textScale = 1,
}) async {
  final dir = Directory.systemTemp.createTempSync('stafett-update-ui');
  addTearDown(() => dir.deleteSync(recursive: true));
  final web = FakeWeb();
  answer(web, releases, sum: sum);
  web.hold = hold;
  final installer = FakeInstaller(dir.path)..allowed = !play;
  final updates = Updates(AppUpdate(web, store ?? MemoryChatStore(), now: now, current: '0.1.0-beta.8'), installer);
  final rig = await openRig(tester, kept: kept, lifecycle: lifecycle);
  await showShell(tester, rig, updates: updates, mode: mode, textScale: textScale);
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
    testWidgets('the list has no band for it, the toast instead; "Update" in Settings hands the checked APK to the installer', (tester) async {
      final (_, installer) = await openWith(tester, [release('0.1.0-beta.9')]);
      expect(find.byKey(const Key('band-update')), findsNothing, reason: 'the toast replaced the band (NEWCOMER-APP-50)');
      expect(find.byKey(const Key('band-update-now')), findsNothing);
      expect(find.byKey(const Key('update-toast')), findsOneWidget);
      await openSettings(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('update-now')), 200);
      await tester.tap(find.byKey(const Key('update-now')));
      for (var i = 0; i < 3; i++) {
        await settle(tester);
      }
      expect(installer.installed, hasLength(1));
      expect(installer.installed.single, endsWith('stafett-0.1.0-beta.9.apk'));
    });

    testWidgets('"About Stafett" says where updates come from, in a build that looks for them (NEWCOMER-APP-60)', (tester) async {
      await openWith(tester, [release('0.1.0-beta.9')]);
      await openSettings(tester);
      await tester.tap(find.byKey(const Key('about-app')));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<Text>(find.byKey(const Key('about-updates'))).data, 'GitHub pre-releases');
    });

    testWidgets('the same version, an older one, or GitHub out of reach: no toast', (tester) async {
      await openWith(tester, [release('0.1.0-beta.8'), release('0.1.0-beta.7')]);
      expect(find.byKey(const Key('update-toast')), findsNothing);
      await openWith(tester, []);
      expect(find.byKey(const Key('update-toast')), findsNothing);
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

    testWidgets('while it runs, a bar stands in the place of "Update" in Settings (NEWCOMER-APP-37)', (tester) async {
      final hold = Completer<void>();
      final (updates, installer) = await openWith(tester, [release('0.1.0-beta.9')], hold: hold);
      await openSettings(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('update-now')), 200);
      await tester.tap(find.byKey(const Key('update-now')));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(updates.state, UpdateState.downloading);
      expect(find.byKey(const Key('update-now')), findsNothing, reason: 'the button is gone');
      final bar = tester.widget<LinearProgressIndicator>(find.byKey(const Key('update-progress')));
      expect(bar.value, closeTo(0.5, 0.1), reason: 'filled as far as the download has come');
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Download of the update'), findsOneWidget);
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

    testWidgets('the Play build: no toast, no band, and GitHub never asked (NEWCOMER-APP-50)', (tester) async {
      final (updates, _) = await openWith(tester, [release('0.1.0-beta.9')], play: true);
      expect(find.byKey(const Key('update-toast')), findsNothing);
      await openSettings(tester);
      expect(find.byKey(const Key('update-words')), findsNothing);
      expect(((updates.check as AppUpdate).web as FakeWeb).asked, isEmpty);
    });

    testWidgets('Settings shows nothing when there is nothing newer', (tester) async {
      await openWith(tester, [release('0.1.0-beta.8')]);
      await openSettings(tester);
      expect(find.byKey(const Key('version')), findsOneWidget);
      expect(find.byKey(const Key('update-now')), findsNothing);
      expect(find.byKey(const Key('update-words')), findsNothing);
    });
  });

  group('the Play build updates itself through Google Play (NEWCOMER-APP-23)', () {
    Future<void> open(WidgetTester tester, FakePlay play) async {
      await showShell(tester, await openRig(tester, kept: kept), updates: playUpdates(play));
      await settle(tester);
    }

    Future<void> press(WidgetTester tester) async {
      await tester.scrollUntilVisible(find.byKey(const Key('update-now')), 200);
      await tester.tap(find.byKey(const Key('update-now')));
      await settle(tester);
    }

    String said(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('update-words'))).data!;

    testWidgets('offered in the toast and in Settings, fetched, and restarted into by a second press', (tester) async {
      final play = FakePlay(code: 31);
      await open(tester, play);
      expect(find.descendant(of: find.byKey(const Key('update-toast')), matching: find.text('A newer Stafett is available')), findsOneWidget);
      await openSettings(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('update-now')), 200);
      expect(said(tester), 'A newer Stafett is available');
      play.hold = Completer<void>();
      await press(tester);
      expect(said(tester), 'Fetching the newer Stafett. You can keep using the app meanwhile.');
      expect(tester.widget<LinearProgressIndicator>(find.byKey(const Key('update-progress'))).value, 0.25);
      play.hold!.complete();
      await settle(tester);
      expect(said(tester), 'The newer Stafett is here. Restart to start using it: your radio connects again by itself.');
      expect(find.text('Restart to update'), findsOneWidget);
      expect(play.restarted, 0);
      await press(tester);
      expect(play.restarted, 1);
    });

    testWidgets('declined, the offer stands as before; failed, it is said', (tester) async {
      final play = FakePlay(code: 31)..answer = PlayFetch.declined;
      await open(tester, play);
      await openSettings(tester);
      await press(tester);
      expect(said(tester), 'A newer Stafett is available');
      expect(find.text('Update'), findsOneWidget);
      play.answer = PlayFetch.failed;
      await press(tester);
      expect(said(tester), startsWith('The update could not be fetched.'));
    });

    testWidgets('nothing newer: nothing shown, and "About Stafett" says Google Play', (tester) async {
      await open(tester, FakePlay());
      expect(find.byKey(const Key('update-toast')), findsNothing);
      await openSettings(tester);
      expect(find.byKey(const Key('update-words')), findsNothing);
      await tester.tap(find.byKey(const Key('about-app')));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<Text>(find.byKey(const Key('about-updates'))).data, 'Google Play');
    });
  });

  group('the toast at the bottom (NEWCOMER-APP-50)', () {
    Finder toast() => find.byKey(const Key('update-toast'));

    testWidgets('looked for at the start and every 15 minutes while the app is on the screen, not behind another app', (tester) async {
      final lifecycle = FakeLifecycle();
      final (updates, _) = await openWith(tester, [release('0.1.0-beta.8')], lifecycle: lifecycle, now: tester.binding.clock.now);
      final web = (updates.check as AppUpdate).web as FakeWeb;
      expect(web.asked, hasLength(1));
      await tester.pump(AppUpdate.checkEvery);
      await settle(tester);
      expect(web.asked, hasLength(2));
      lifecycle.toBack();
      await tester.pump(const Duration(hours: 1));
      await settle(tester);
      expect(web.asked, hasLength(2), reason: 'nothing while the app is not on the screen');
      lifecycle.toFront();
      await settle(tester);
      expect(web.asked, hasLength(3), reason: 'back on the screen: at once, as the time has come');
    });

    testWidgets('a newer version shows it; nothing newer, none', (tester) async {
      await openWith(tester, [release('0.1.0-beta.9')]);
      expect(toast(), findsOneWidget);
      expect(find.descendant(of: toast(), matching: find.text('Stafett 0.1.0-beta.9 is available')), findsOneWidget);
      expect(find.descendant(of: toast(), matching: find.text('Tap to see it in Settings.')), findsOneWidget);
      // Just above the tabs: their names stay in view, and the button for a new chat stands above it.
      final tabs = tester.getRect(find.byWidgetPredicate((w) => '${w.runtimeType}' == '_Tabs'));
      expect(tester.getRect(toast()).bottom, lessThanOrEqualTo(tabs.top));
      expect(tester.getRect(toast()).bottom, greaterThan(tabs.top - Space.m), reason: 'right above them');
      expect(find.text('Groups').hitTestable(), findsOneWidget);
      expect(find.text('People').hitTestable(), findsOneWidget);
      expect(tester.getRect(find.byKey(const Key('new-chat'))).bottom, lessThanOrEqualTo(tester.getRect(toast()).top));
      await openWith(tester, [release('0.1.0-beta.8')]);
      expect(toast(), findsNothing);
    });

    for (final (way, offset) in [('left', Offset(-300, 0)), ('right', Offset(300, 0)), ('up', Offset(0, -300)), ('down', Offset(0, 300))]) {
      testWidgets('swiped $way, it goes, and stays away for that version but shows for a newer one', (tester) async {
        final store = MemoryChatStore();
        await openWith(tester, [release('0.1.0-beta.9')], store: store);
        await tester.fling(toast(), offset, 1000);
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(toast(), findsNothing);
        expect(await store.setting(Updates.toastGoneKey), '0.1.0-beta.9');
        await openWith(tester, [release('0.1.0-beta.9')], store: store);
        expect(toast(), findsNothing, reason: 'the app started again');
        final (updates, _) = await openWith(tester, [release('0.1.0-beta.10')], store: store);
        // Within 15 minutes of the last ask the start keeps what it found: Settings asks again.
        await updates.look(always: true);
        await settle(tester);
        expect(toast(), findsOneWidget);
      });
    }

    testWidgets('a tap opens Settings at the update, and puts it away', (tester) async {
      // Large text: Settings is longer than the screen, and the update, its last part, below it.
      await openWith(tester, [release('0.1.0-beta.9')], textScale: 2);
      await openSettings(tester);
      expect(find.byKey(const Key('update-now')).hitTestable(), findsNothing, reason: 'opened as usual, the update is below');
      await tester.pageBack();
      await settle(tester);
      await tester.tap(toast());
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.byKey(const Key('version')), findsOneWidget, reason: 'Settings is open');
      expect(find.byKey(const Key('update-now')).hitTestable(), findsOneWidget, reason: 'scrolled down to the update');
      expect(toast(), findsNothing);
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how it looks, ${mode.name}', (tester) async {
        await openWith(tester, [release('0.1.0-beta.9')], mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/update_toast_${mode.name}.png'));
      });
    }
  });
}
