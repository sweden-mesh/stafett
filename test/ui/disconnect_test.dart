import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/background/background.dart';
import 'package:stafett/src/link/link.dart';

import '../background/support.dart';
import 'first_run_support.dart';
import 'my_radio_service_test.dart' show changed, kept, openMyRadio, openPhone, openSettingsPage, text;
import 'support.dart';

/// "Disconnect" in "Settings" (NEWCOMER-APP-30): the link closes, nothing tries to open it again,
/// and that holds across a restart until "Connect".
void main() {
  setUpAll(loadFonts);

  testWidgets('Disconnect closes the link, stops the tries and the service, and says so with Connect', (tester) async {
    final phone = await openPhone(tester);
    final rig = phone.rig;
    expect(rig.link.state, LinkState.connected);
    await openMyRadio(tester);
    await openSettingsPage(tester, 'radio');
    expect(find.byKey(const Key('connect')), findsNothing);
    expect(text(tester, 'disconnect-why'), 'To use the radio in another app, tap Disconnect first.');
    await tester.ensureVisible(find.byKey(const Key('disconnect')));
    await tester.tap(find.descendant(of: find.byKey(const Key('disconnect')), matching: find.byType(Text)));
    await changed(tester);

    expect(rig.link.state, LinkState.off);
    expect(rig.link.fault, isNull);
    expect(rig.app.heldByYou, isTrue);
    expect(await tester.runAsync(() => rig.store.setting(AppState.heldKey)), 'on');
    expect(text(tester, 'link'), 'Disconnected by you. Other apps can use the radio in a few seconds. Stafett does not connect again until you tap Connect.');
    expect(find.byKey(const Key('connect')), findsOneWidget);
    expect(find.byKey(const Key('disconnect')), findsNothing);
    expect(find.byKey(const Key('disconnect-why')), findsNothing, reason: 'the hint goes with the button');
    expect(find.text('Search for radios'), findsNothing);
    await tester.runAsync(() => phone.background.service.settled);
    expect(phone.notifier.service, isNull, reason: 'nothing to keep alive');

    // A minute later nothing has tried to connect.
    final connects = rig.ble.calls.where((c) => c == 'connect').length;
    rig.timers.elapse(const Duration(minutes: 1));
    await changed(tester);
    expect(rig.ble.calls.where((c) => c == 'connect'), hasLength(connects));
    expect(rig.link.state, LinkState.off);
  });

  testWidgets('after a restart the radio stays disconnected until Connect, which ends the hold', (tester) async {
    final rig = (await tester.runAsync(() => Rig.open(kept: kept, heldByYou: true)))!;
    final notifier = FakeNotifier();
    final background = (await tester.runAsync(() => Background.start(rig.app, rig.link, notifier, newTimer: rig.timers.call)))!;
    await showShell(tester, rig, background: background);
    rig.timers.elapse(const Duration(minutes: 1));
    await changed(tester);
    expect(rig.ble.calls, isNot(contains('connect')));
    expect(rig.link.state, LinkState.off);
    expect(find.text('Disconnected by you'), findsOneWidget, reason: 'the header says it');
    expect(notifier.service, isNull);

    await openMyRadio(tester);
    await tester.ensureVisible(find.byKey(const Key('connect')));
    await tester.tap(find.byKey(const Key('connect')));
    await changed(tester);
    expect(rig.link.state, LinkState.connected);
    expect(rig.app.heldByYou, isFalse);
    expect(await tester.runAsync(() => rig.store.setting(AppState.heldKey)), isNull);
    expect(find.byKey(const Key('connect')), findsNothing);
    await openSettingsPage(tester, 'radio');
    expect(find.byKey(const Key('disconnect')), findsOneWidget);
    await tester.runAsync(() => background.service.settled);
    expect(notifier.service, isNotNull, reason: 'the service runs again');
  });
}
