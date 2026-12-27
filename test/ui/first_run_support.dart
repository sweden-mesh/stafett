import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_update.dart';
import 'package:stafett/src/app/group_links.dart';
import 'package:stafett/src/background/app_lifecycle.dart';
import 'package:stafett/src/background/background.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/report/outside.dart';
import 'package:stafett/src/ui/stafett_shell.dart';

import '../firstrun/support.dart';
import 'support.dart';

export '../firstrun/support.dart';

/// Lets the radio's answers come (they come on the real event loop) and the screen catch up.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
  }
}

Future<Rig> openRig(
  WidgetTester tester, {
  String? country = 'SE',
  bool advert = false,
  KeptRadio? kept,
  void Function(SetupRadio radio)? setUp,
  AppLifecycle lifecycle = const AlwaysInFront(),
}) async => (await tester.runAsync(() => Rig.open(country: country, advert: advert, kept: kept, setUp: setUp, lifecycle: lifecycle)))!;

/// The app as it starts, on a phone of 390 by 844.
Future<void> showShell(
  WidgetTester tester,
  Rig rig, {
  ThemeMode mode = ThemeMode.light,
  bool still = false,
  double textScale = 1,
  Background? background,
  GroupLinks? links,
  Updates? updates,
  Outside? outside,
}) async {
  phone(tester);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        alwaysUse24HourFormat: true,
        disableAnimations: still,
        textScaler: TextScaler.linear(textScale),
        platformBrightness: mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
      ),
      child: StafettShell(
        app: rig.app,
        own: rig.own,
        firstRun: rig.firstRun,
        background: background,
        links: links,
        updates: updates,
        outside: outside,
        now: () => noon,
        useInheritedMediaQuery: true,
      ),
    ),
  );
  await settle(tester);
}

/// The app started, and the welcome's "Connect your radio" pressed.
Future<void> startPairing(
  WidgetTester tester,
  Rig rig, {
  ThemeMode mode = ThemeMode.light,
  bool still = false,
  double textScale = 1,
}) async {
  await showShell(tester, rig, mode: mode, still: still, textScale: textScale);
  await tester.tap(find.widgetWithText(FilledButton, 'Connect your radio'));
  await settle(tester);
  // The screen change.
  await tester.pump(const Duration(seconds: 1));
}

Future<void> press(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await settle(tester);
}

/// The phone's search sees the radio that answers, and one more.
void seeTwo(Rig rig) {
  rig.ble.see(const FoundRadio(id: boxId, name: boxName, signal: -52));
  rig.ble.see(const FoundRadio(id: otherId, name: otherName, signal: -88));
}

/// Pairing started, the radio found and tapped.
Future<void> pairBox(WidgetTester tester, Rig rig, {ThemeMode mode = ThemeMode.light}) async {
  await startPairing(tester, rig, mode: mode);
  seeTwo(rig);
  await settle(tester);
  await tester.tap(find.text(boxName));
  await settle(tester);
}

String statusLine(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('status-line'))).data!;

/// The screen change after the first run closes.
Future<void> closed(WidgetTester tester) async {
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
}

/// Does [work] to its end while both clocks go on: what a tap started runs on the test's, and the radio's answers
/// come on the real one. Waited for on the real one alone, the two can stand still for each other.
Future<void> onBothClocks(WidgetTester tester, Future<void> Function() work) async {
  var done = false;
  Object? failed;
  work().then((_) {}, onError: (Object error) {
    failed = error;
  }).whenComplete(() => done = true).ignore();
  for (var i = 0; i < 200 && !done; i++) {
    await settle(tester);
  }
  expect((done, failed), (true, null));
}

/// "Settings" from the menu: with several radios a tap on the status line opens their list instead.
Future<void> openSettings(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('menu')));
  await closed(tester);
  await tester.tap(find.text('Settings'));
  await closed(tester);
}

/// A tap on the status line opens "Settings", and "Search for radios" there opens the pairing with
/// the remembered radio kept.
Future<void> searchFromStatus(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('status-line')));
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.text('Search for radios'));
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
}
