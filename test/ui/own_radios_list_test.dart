import 'dart:async';

import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';
import 'package:stafett/src/ui/screens/my_radio_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/strings.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';

import '../radio/support.dart';
import 'first_run_support.dart';
import 'my_radio_service_test.dart' show kept;
import 'my_radio_test.dart' show openMyRadio, openRadio;
import 'second_radio_test.dart' show SlowToEnd;
import 'support.dart';

const spare = KeptRadio(RadioKind.bluetooth, otherId, name: otherName);
const third = KeptRadio(RadioKind.bluetooth, 'C4:5B:BE:00:99:01', name: 'MeshCore-9901');
const cable = KeptRadio(RadioKind.usb, usbPort, name: 'Heltec V3');

/// A phone that cannot save which radios are the owner's while [full].
class FullPhone extends MemoryChatStore {
  bool full = false;

  @override
  Future<void> putSetting(String key, String? value) async =>
      full && key == KeptRadio.settingKey ? throw StateError('full') : await super.putSetting(key, value);
}

/// The list of the owner's radios, unfolded from the header (NEWCOMER-APP-9k).
void main() {
  setUpAll(loadFonts);

  /// The device behind [radio], with a key and a name of its own.
  AnsweringDevice device(Rig rig, [KeptRadio radio = spare, int seed = 0xB0, String name = 'Spare']) =>
      (rig.ble.devices[radio.id] ??= AnsweringDevice(rig.ble.calls, SetupRadio()..key = [seed, ...publicKey.skip(1)]..name = name))
          as AnsweringDevice;

  /// Both clocks go on until [there] holds.
  Future<void> until(WidgetTester tester, bool Function() there) async {
    for (var i = 0; i < 100 && !there(); i++) {
      await settle(tester);
    }
    expect(there(), isTrue);
  }

  /// Every radio has given its people, its groups and its messages.
  Future<void> allRead(WidgetTester tester, Rig rig) => onBothClocks(tester, () async {
    for (final radio in rig.app.radios) {
      await radio.lists;
      await radio.inbox.drain();
    }
    await rig.app.settled;
  });

  Future<void> add(WidgetTester tester, Rig rig, KeptRadio radio) async {
    await onBothClocks(tester, () async {
      final place = await rig.own.begin(radio);
      await rig.app.connect(radio: place.parts);
      await rig.own.keep(place, radio);
    });
    await allRead(tester, rig);
    // Long enough for the first in the list to be taken as there to stay.
    await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 11)));
    await settle(tester);
  }

  /// The app with two radios connected, the first of them in use.
  Future<Rig> withTwo(
    WidgetTester tester, {
    MemoryChatStore? store,
    void Function(SetupRadio radio)? setUp,
    void Function(SetupRadio radio)? second,
    String? country = 'SE',
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
  }) async {
    final rig = (await tester.runAsync(() => Rig.open(country: country, kept: kept, store: store, setUp: setUp)))!;
    final other = device(rig).radio;
    setUp?.call(other);
    second?.call(other);
    await showShell(tester, rig, mode: mode, textScale: textScale);
    await add(tester, rig, spare);
    return rig;
  }

  final list = find.byKey(const Key('own-radios'));

  Future<void> tapHeader(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('status-line')));
    await closed(tester);
  }

  /// What the rows say, from the top: the name and the state, and `*` for the check mark.
  List<String> rows(WidgetTester tester) => [
    for (var at = 0; find.byKey(Key('own-radio-$at')).evaluate().isNotEmpty; at++)
      [
        for (final text in tester.widgetList<Text>(find.descendant(of: find.byKey(Key('own-radio-$at')), matching: find.byType(Text)))) text.data!,
        if (find.descendant(of: find.byKey(Key('own-radio-$at')), matching: find.byKey(const Key('in-use'))).evaluate().isNotEmpty) '*',
      ].join('|'),
  ];

  Finder connect(int at) => find.byKey(Key('own-radio-connect-$at'));

  /// [box]'s connection ends, and cannot be made again because of [why].
  Future<void> lose(WidgetTester tester, Rig rig, AnsweringDevice box, BleFailure why) async {
    await tester.runAsync(() async {
      box.connectError = why;
      box.drop(8);
      await pumpEventQueue();
      rig.timers.elapse(const Duration(seconds: 1));
      await pumpEventQueue();
    });
    await settle(tester);
  }

  const away = BleFailure(BleFailureKind.link, code: 8);

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await closed(tester);
  }

  testWidgets('with one radio the header opens "Settings", as before, and has no arrow', (tester) async {
    final rig = await openRig(tester, kept: kept);
    await showShell(tester, rig);
    expect(find.byKey(const Key('header-unfolds')), findsNothing);
    await tapHeader(tester);
    expect((list.evaluate().length, find.byType(MyRadioScreen).evaluate().length), (0, 1));
  });

  testWidgets('with two the header opens the list under itself; "Settings" is in the menu', (tester) async {
    await withTwo(tester);
    expect(find.byKey(const Key('header-unfolds')), findsOneWidget);
    await tapHeader(tester);
    expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
    final line = tester.getRect(find.byKey(const Key('status-line')));
    expect(tester.getTopLeft(list).dy, greaterThan(line.bottom));
    expect(tester.getTopLeft(list).dy - line.bottom, lessThan(Space.l));
    expect(find.byType(MyRadioScreen), findsNothing);
    // The header is still there to see, and a tap on it folds the list again.
    await tester.tapAt(line.center);
    await closed(tester);
    expect(list, findsNothing);
    await openSettings(tester);
    expect(find.byType(MyRadioScreen), findsOneWidget);
  });

  testWidgets('a tap under the list closes it', (tester) async {
    await withTwo(tester);
    await tapHeader(tester);
    await tester.tapAt(tester.getRect(list).bottomCenter + const Offset(0, 40));
    await closed(tester);
    expect(list, findsNothing);
  });

  testWidgets('the one in use alone stands on the header\'s green', (tester) async {
    await withTwo(tester);
    await tapHeader(tester);
    Color? behind(int at) =>
        tester.widget<Material>(find.ancestor(of: find.byKey(Key('own-radio-$at')), matching: find.byType(Material)).first).color;
    expect((behind(0), behind(1)), (StafettColors.light.headerConnected, Colors.transparent));
  });

  testWidgets('one more is added by hand from "Settings", and the list then says what the others see', (tester) async {
    final rig = await openRig(tester, kept: kept);
    device(rig);
    await openMyRadio(tester, rig);
    await openRadio(tester);
    await tapKey(tester, 'add-radio');
    expect((find.byType(FirstRunScreen).evaluate().length, rig.app.status.isStarted), (1, true));
    seeTwo(rig);
    await settle(tester);
    await tester.tap(find.text(otherName));
    await closed(tester);
    expect(find.byType(FirstRunScreen), findsNothing);
    expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
    expect(find.text('Others see each radio under its own name, in groups too.'), findsOneWidget);
    expect(await rig.store.loadKeptRadios(), [kept, spare]);
  });

  testWidgets('one more is added from the list; left without one, the list does not open by itself', (tester) async {
    final rig = await withTwo(tester);
    device(rig, third, 0xC0, 'Hut');
    await tapHeader(tester);
    await tapKey(tester, 'add-radio');
    expect((find.byType(FirstRunScreen).evaluate().length, list.evaluate().length), (1, 0));
    await tester.pageBack();
    await closed(tester);
    expect((find.byType(FirstRunScreen).evaluate().length, list.evaluate().length), (0, 0));
    await tapHeader(tester);
    await tapKey(tester, 'add-radio');
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    await tester.tap(find.text(third.name));
    await closed(tester);
    expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected', 'Hut|Connected']);
  });

  testWidgets('the first radio ever opens no list', (tester) async {
    final rig = await openRig(tester);
    await pairBox(tester, rig);
    await closed(tester);
    expect((find.byType(FirstRunScreen).evaluate().length, list.evaluate().length), (0, 0));
  });

  group('the order', () {
    /// Drags the row at [from] by its handle, [by] rows down.
    Future<void> drag(WidgetTester tester, int from, int by) async {
      final hand = await tester.startGesture(tester.getCenter(find.byKey(Key('own-radio-drag-$from'))));
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 10; i++) {
        await hand.moveBy(Offset(0, by * Shape.row * 1.1 / 10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await hand.up();
      await tester.pumpAndSettle();
      await closed(tester);
    }

    testWidgets('is dragged: the new first one is used at once, and remembered, and no connection is touched', (tester) async {
      final rig = await withTwo(tester);
      await tapHeader(tester);
      final calls = rig.ble.calls.length;
      await drag(tester, 1, -1);
      expect(rows(tester), ['Spare|In use|*', 'Ida Lund|Connected']);
      expect(await rig.store.loadKeptRadios(), [spare, kept]);
      expect(rig.ble.calls.skip(calls).where((call) => call.contains('connect')), isEmpty);
    });

    testWidgets('a drag downwards ends where it was let go', (tester) async {
      final rig = await withTwo(tester);
      device(rig, third, 0xC0, 'Hut');
      await add(tester, rig, third);
      await tapHeader(tester);
      await drag(tester, 0, 1);
      expect(rows(tester), ['Spare|In use|*', 'Ida Lund|Connected', 'Hut|Connected']);
      expect(await rig.store.loadKeptRadios(), [spare, kept, third]);
    });

    testWidgets('"Put it first" does the same without a drag, and is not there for the first', (tester) async {
      final rig = await withTwo(tester);
      await tapHeader(tester);
      await tapKey(tester, 'own-radio-0');
      expect((find.byKey(const Key('radio-first')).evaluate().length, find.byKey(const Key('radio-remove')).evaluate().length), (0, 1));
      await press(tester, 'Cancel');
      await closed(tester);
      await tapKey(tester, 'own-radio-1');
      expect(tester.widget<Text>(find.byKey(const Key('radio-sheet-name'))).data, 'Spare');
      await tapKey(tester, 'radio-first');
      expect(rows(tester), ['Spare|In use|*', 'Ida Lund|Connected']);
      expect(await rig.store.loadKeptRadios(), [spare, kept]);
    });

    testWidgets('an away radio put first is not used until it is there', (tester) async {
      final rig = await withTwo(tester);
      await lose(tester, rig, device(rig), away);
      await tapHeader(tester);
      await tapKey(tester, 'own-radio-1');
      await tapKey(tester, 'radio-first');
      expect(rows(tester), ['$otherName|Radio out of reach', 'Ida Lund|In use|*']);
    });

    testWidgets('that a full phone cannot save is said, and the next one that can be saved takes the words away', (tester) async {
      final store = FullPhone();
      await withTwo(tester, store: store);
      await tapHeader(tester);
      store.full = true;
      await tapKey(tester, 'own-radio-1');
      await tapKey(tester, 'radio-first');
      expect(find.byKey(const Key('radios-unsaved')), findsOneWidget);
      store.full = false;
      await tapKey(tester, 'own-radio-1');
      await tapKey(tester, 'radio-first');
      expect(find.byKey(const Key('radios-unsaved')), findsNothing);
      expect(await store.loadKeptRadios(), [kept, spare]);
    });
  });

  group('"Remove this radio"', () {
    testWidgets('takes that one away; the other sends, and with one left the list closes', (tester) async {
      final rig = await withTwo(tester);
      await tapHeader(tester);
      await tapKey(tester, 'own-radio-0');
      await tapKey(tester, 'radio-remove');
      await closed(tester);
      expect((rig.box.connected, device(rig).connected, rig.app.status.radioName), (false, true, 'Spare'));
      expect(await rig.store.loadKeptRadios(), [spare]);
      expect(await rig.store.loadOwnName(), 'Spare');
      expect((list.evaluate().length, find.byType(FirstRunScreen).evaluate().length), (0, 0));
      await tapHeader(tester);
      expect(find.byType(MyRadioScreen), findsOneWidget);
    });

    testWidgets('of three leaves the list open with the two', (tester) async {
      final rig = await withTwo(tester);
      device(rig, third, 0xC0, 'Hut');
      await add(tester, rig, third);
      await tapHeader(tester);
      await tapKey(tester, 'own-radio-1');
      await tapKey(tester, 'radio-remove');
      expect(rows(tester), ['Ida Lund|In use|*', 'Hut|Connected']);
    });

    testWidgets('on a full phone removes nothing, and says so', (tester) async {
      final store = FullPhone();
      final rig = await withTwo(tester, store: store);
      await tapHeader(tester);
      store.full = true;
      await tapKey(tester, 'own-radio-1');
      await tapKey(tester, 'radio-remove');
      expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
      expect((find.byKey(const Key('radios-unsaved')).evaluate().length, device(rig).connected), (1, true));
    });

    testWidgets('is not done to another when it went while its sheet was open; the sheet and the list close', (tester) async {
      final rig = await withTwo(tester);
      await tapHeader(tester);
      await tapKey(tester, 'own-radio-1');
      await onBothClocks(tester, () => rig.own.letGo(rig.own.all.last));
      await closed(tester);
      expect((list.evaluate().length, find.byKey(const Key('radio-remove')).evaluate().length), (0, 0));
      expect(await rig.store.loadKeptRadios(), [kept]);
      expect((rig.box.connected, tester.takeException()), (true, null));
    });
  });

  testWidgets('of three, one goes while its sheet is open: nothing on the sheet does anything to another', (tester) async {
    for (final act in ['radio-first', 'radio-remove']) {
      final rig = await withTwo(tester);
      device(rig, third, 0xC0, 'Hut');
      await add(tester, rig, third);
      await tapHeader(tester);
      await tapKey(tester, 'own-radio-1');
      await onBothClocks(tester, () => rig.own.letGo(rig.own.all[1]));
      await tapKey(tester, act);
      expect((tester.takeException(), rows(tester).join(', ')), (null, 'Ida Lund|In use|*, Hut|Connected'), reason: act);
      expect(await rig.store.loadKeptRadios(), [kept, third]);
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('a removal that takes its time, as the connection closes slowly', () {
    testWidgets('the row is gone at once, and a drag meanwhile moves the one that was dragged', (tester) async {
      final rig = await withTwo(tester);
      final slow = rig.ble.devices[third.id] = SlowToEnd(rig.ble.calls, SetupRadio()..key = [0xC0, ...publicKey.skip(1)]..name = 'Hut');
      await add(tester, rig, third);
      const fourth = KeptRadio(RadioKind.bluetooth, 'C4:5B:BE:00:99:03', name: 'MeshCore-9903');
      device(rig, fourth, 0xD0, 'Boat');
      await add(tester, rig, fourth);
      await tapHeader(tester);
      // The one closed slowly is in the middle.
      slow.ending = Completer<void>();
      // What a finger that is on the list just then does: the rows it sees are those drawn last.
      final drawn = tester.widget<ReorderableListView>(find.byType(ReorderableListView)).onReorderItem!;
      await tapKey(tester, 'own-radio-2');
      await tapKey(tester, 'radio-remove');
      expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected', 'Boat|Connected']);
      drawn(1, 0);
      await tester.pump();
      expect(rows(tester).first, startsWith('Spare|'));
      slow.ending!.complete();
      await until(tester, () => rig.own.inUse.kept == spare);
      expect(rows(tester), ['Spare|In use|*', 'Ida Lund|Connected', 'Boat|Connected']);
      expect(await rig.store.loadKeptRadios(), [spare, kept, fourth]);
    });

    testWidgets('a drag of the last row that was drawn before is no fault', (tester) async {
      final rig = await withTwo(tester);
      device(rig, third, 0xC0, 'Hut');
      await add(tester, rig, third);
      await tapHeader(tester);
      final drawn = tester.widget<ReorderableListView>(find.byType(ReorderableListView)).onReorderItem!;
      await tapKey(tester, 'own-radio-1');
      await tapKey(tester, 'radio-remove');
      drawn(2, 0);
      await closed(tester);
      expect(tester.takeException(), isNull);
      expect(rows(tester), ['Hut|In use|*', 'Ida Lund|Connected']);
    });
  });

  testWidgets('a setup of one more that is left while it connects is given up, and is in no list', (tester) async {
    final rig = await withTwo(tester);
    final slow = device(rig, third, 0xC0, 'Hut')..radio.rest.silent = true;
    await tapHeader(tester);
    await tapKey(tester, 'add-radio');
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    await tester.tap(find.text(third.name));
    await settle(tester);
    expect(rig.own.all, hasLength(3));
    await tester.pageBack();
    await tester.runAsync(pumpEventQueue);
    await tester.pump(const Duration(milliseconds: 2));
    expect((rig.own.all.length, find.byType(FirstRunScreen).evaluate().length), (2, 1), reason: 'at once');
    await closed(tester);
    await closed(tester);
    expect((rig.own.all.length, slow.connected), (2, false));
    slow.radio.rest.silent = false;
    await tapHeader(tester);
    expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
    expect(await rig.store.loadKeptRadios(), [kept, spare]);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 6)));
  });

  testWidgets('a setup of one in the place of another, left while it connects: the one before is there again', (tester) async {
    final rig = await withTwo(tester);
    await lose(tester, rig, device(rig), const BleFailure(BleFailureKind.pairing));
    device(rig, third, 0xC0, 'Hut').radio.rest.silent = true;
    await tapHeader(tester);
    await tapKey(tester, 'own-radio-connect-1');
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    device(rig).connectError = null;
    await tester.tap(find.text(third.name));
    await settle(tester);
    await tester.pageBack();
    await closed(tester);
    await until(tester, () => rig.app.radios.every((radio) => radio.session.isStarted));
    await tapHeader(tester);
    expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
    expect(await rig.store.loadKeptRadios(), [kept, spare]);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 6)));
  });

  testWidgets('back just before the radio answers: the chats stay, and the radio is not added', (tester) async {
    final rig = await withTwo(tester);
    final slow = device(rig, third, 0xC0, 'Hut')..connectGate = Completer<void>();
    // A radio whose name would be asked for next.
    slow.radio.name = slow.radio.factoryName;
    await tapHeader(tester);
    await tapKey(tester, 'add-radio');
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    await tester.tap(find.text(third.name));
    await settle(tester);
    await tester.pageBack();
    // The screen slides away, and is there until it has.
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(FirstRunScreen), findsOneWidget);
    slow.connectGate!.complete();
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump(const Duration(milliseconds: 5));
      expect(find.text('What should people call you?'), findsNothing);
    }
    await closed(tester);
    await closed(tester);
    expect((find.byType(FirstRunScreen).evaluate().length, find.byKey(const Key('header')).evaluate().length), (0, 1));
    await until(tester, () => rig.own.all.length == 2);
    expect(await rig.store.loadKeptRadios(), [kept, spare]);
  });

  testWidgets('a chat opened from a notification just before the radio answers: it is not added', (tester) async {
    final rig = await withTwo(tester);
    final slow = device(rig, third, 0xC0, 'Hut')..connectGate = Completer<void>();
    await tapHeader(tester);
    await tapKey(tester, 'add-radio');
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    await tester.tap(find.text(third.name));
    await settle(tester);
    tester.state<NavigatorState>(find.byType(Navigator).first).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('a chat'))),
      (route) => route.isFirst,
    ).ignore();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(FirstRunScreen, skipOffstage: false), findsOneWidget);
    slow.connectGate!.complete();
    // The radio answers and would be kept while the chat still slides in.
    await until(tester, () => !rig.own.holds(third));
    expect(find.byType(FirstRunScreen, skipOffstage: false), findsOneWidget);
    await closed(tester);
    await closed(tester);
    expect((find.text('a chat').evaluate().length, rig.own.all.length), (1, 2));
    expect(await rig.store.loadKeptRadios(), [kept, spare]);
  });

  testWidgets('a chat opened from a notification while the radio does not answer: it is given up', (tester) async {
    final rig = await withTwo(tester);
    device(rig, third, 0xC0, 'Hut').connectGate = Completer<void>();
    await tapHeader(tester);
    await tapKey(tester, 'add-radio');
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    await tester.tap(find.text(third.name));
    await settle(tester);
    tester.state<NavigatorState>(find.byType(Navigator).first).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('a chat'))),
      (route) => route.isFirst,
    ).ignore();
    await closed(tester);
    await closed(tester);
    expect((find.text('a chat').evaluate().length, rig.own.all.length), (1, 2));
  });

  testWidgets('back while the search is still ending: the radio that was tapped is not added', (tester) async {
    final rig = await withTwo(tester);
    device(rig, third, 0xC0, 'Hut');
    await tapHeader(tester);
    await tapKey(tester, 'add-radio');
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    final stopping = rig.ble.stopGate = Completer<void>();
    await tester.tap(find.text(third.name));
    await tester.pump();
    await tester.pageBack();
    await closed(tester);
    await closed(tester);
    expect((find.byType(FirstRunScreen, skipOffstage: false).evaluate().length, rig.own.all.length), (0, 2));
    stopping.complete();
    await closed(tester);
    await closed(tester);
    await until(tester, () => rig.own.all.length == 2);
    expect(await rig.store.loadKeptRadios(), [kept, spare]);
  });

  testWidgets('after "Disconnect", a setup left before it began leaves everything disconnected', (tester) async {
    final rig = await withTwo(tester);
    device(rig, third, 0xC0, 'Hut');
    await tester.runAsync(rig.app.disconnect);
    await settle(tester);
    expect(rig.app.heldByYou, isTrue);
    await tapHeader(tester);
    await tapKey(tester, 'add-radio');
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    final stopping = rig.ble.stopGate = Completer<void>();
    await tester.tap(find.text(third.name));
    await tester.pump();
    await tester.pageBack();
    await closed(tester);
    stopping.complete();
    await closed(tester);
    await closed(tester);
    expect((rig.app.heldByYou, rig.own.all.length), (true, 2));
    expect([for (final radio in rig.own.all) radio.link.state], [LinkState.off, LinkState.off]);
  });

  testWidgets('the only radio, being replaced and left, is kept when it answers, also with one more added meanwhile', (tester) async {
    final rig = await openRig(tester, kept: kept);
    final slow = device(rig, third, 0xC0, 'Hut')..connectGate = Completer<void>();
    await showShell(tester, rig);
    await settle(tester);
    await lose(tester, rig, rig.box, const BleFailure(BleFailureKind.pairing));
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(
      builder: (_) => FirstRunScreen(app: rig.app, own: rig.own, firstRun: rig.firstRun, instead: rig.own.all.single),
    )).ignore();
    await closed(tester);
    rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
    await settle(tester);
    await tester.tap(find.text(third.name));
    await settle(tester);
    await tester.pageBack();
    await closed(tester);
    // Another setup has begun with one more, which waits for its turn on Bluetooth.
    await onBothClocks(tester, () => rig.own.begin(spare));
    expect(rig.own.all, hasLength(2));
    slow.connectGate!.complete();
    await until(tester, () => rig.own.all.first.kept == third);
    expect(await rig.store.loadKeptRadios(), [third]);
  });

  testWidgets('the only radio, left just before it answers: it is added, and the chats stay', (tester) async {
    final rig = await openRig(tester);
    rig.box.connectGate = Completer<void>();
    await startPairing(tester, rig);
    rig.ble.see(FoundRadio(id: kept.id, name: kept.name, signal: -60));
    await settle(tester);
    await tester.tap(find.text(kept.name));
    await settle(tester);
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 20));
    rig.box.connectGate!.complete();
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump(const Duration(milliseconds: 2));
    }
    // It answered, and the setup came to its end, while the screen was still sliding away.
    expect((rig.own.all.single.kept, find.byType(FirstRunScreen).evaluate().length), (kept, 1));
    await closed(tester);
    await closed(tester);
    expect((find.byType(FirstRunScreen).evaluate().length, find.byKey(const Key('header')).evaluate().length), (0, 1));
    expect(rig.own.all.single.kept, kept);
  });

  testWidgets('a setup that ends under something else closes itself, not what lies over it', (tester) async {
    final rig = await openRig(tester);
    rig.box.connectGate = Completer<void>();
    await startPairing(tester, rig);
    rig.ble.see(FoundRadio(id: kept.id, name: kept.name, signal: -60));
    await settle(tester);
    await tester.tap(find.text(kept.name));
    await settle(tester);
    tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('over it'))),
    ).ignore();
    await closed(tester);
    rig.box.connectGate!.complete();
    await until(tester, () => rig.own.all.single.kept == kept);
    await closed(tester);
    expect((find.text('over it').evaluate().length, find.byType(FirstRunScreen, skipOffstage: false).evaluate().length), (1, 0));
  });

  testWidgets('a setup that was left ends no other that came after it', (tester) async {
    final rig = await withTwo(tester);
    await lose(tester, rig, device(rig), const BleFailure(BleFailureKind.pairing));
    final slow = device(rig, third, 0xC0, 'Hut')..connectGate = Completer<void>();
    Future<void> pick() async {
      await tapHeader(tester);
      await tapKey(tester, 'own-radio-connect-1');
      rig.ble.see(FoundRadio(id: third.id, name: third.name, signal: -60));
      await settle(tester);
      await tester.tap(find.text(third.name));
      await settle(tester);
    }

    await pick();
    final first = slow.connectGate!;
    await tester.pageBack();
    await closed(tester);
    await closed(tester);
    slow.connectGate = Completer<void>();
    await pick();
    // The phone ends the first one's connecting only now.
    first.completeError(away);
    await settle(tester);
    expect(find.byKey(const Key('fault-happened')), findsNothing);
    slow.connectGate!.complete();
    await until(tester, () => rig.own.all.any((radio) => radio.kept == third));
    expect(await rig.store.loadKeptRadios(), [kept, third]);
  });

  testWidgets('a chat opened from a notification in the middle of a setup is not covered by the list', (tester) async {
    final rig = await openRig(tester, kept: kept);
    device(rig).radio.name = device(rig).radio.factoryName;
    await openMyRadio(tester, rig);
    await openRadio(tester);
    await tapKey(tester, 'add-radio');
    seeTwo(rig);
    await settle(tester);
    await tester.tap(find.text(otherName));
    await closed(tester);
    expect(find.text('What should people call you?'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('a chat'))),
      (route) => route.isFirst,
    ).ignore();
    await closed(tester);
    expect((find.text('a chat').evaluate().length, list.evaluate().length), (1, 0));
    expect(rig.own.all, hasLength(2));
  });

  group('the state of each', () {
    testWidgets('changes while the list is open: the one in use goes, and the next takes over', (tester) async {
      final rig = await withTwo(tester);
      await tapHeader(tester);
      await lose(tester, rig, rig.box, away);
      expect(rows(tester), ['$boxName|Radio out of reach', 'Spare|In use|*']);
      expect(find.text('Connect'), findsNothing, reason: 'the app tries one that is out of reach by itself');
    });

    testWidgets('of one that is not in use too', (tester) async {
      final rig = await withTwo(tester);
      await tapHeader(tester);
      await lose(tester, rig, device(rig), away);
      expect(rows(tester), ['Ida Lund|In use|*', '$otherName|Radio out of reach']);
      device(rig).connectError = null;
      await tester.runAsync(() async {
        rig.timers.elapse(const Duration(minutes: 1));
        await pumpEventQueue();
      });
      await settle(tester);
      expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
    });

    testWidgets('one that is away is "Connecting" while the phone tries it, and away again after', (tester) async {
      final rig = await withTwo(tester);
      await lose(tester, rig, device(rig), away);
      await tapHeader(tester);
      final gate = device(rig).connectGate = Completer<void>();
      await tester.runAsync(() async {
        rig.timers.elapse(const Duration(minutes: 1));
        await pumpEventQueue();
      });
      await settle(tester);
      expect(rows(tester).last, '$otherName|Connecting…');
      gate.complete();
      await settle(tester);
      expect(rows(tester).last, '$otherName|Radio out of reach');
    });

    testWidgets('one that is still answering the start is "Connecting", not in use', (tester) async {
      final rig = await withTwo(tester);
      await tapHeader(tester);
      await lose(tester, rig, device(rig), away);
      device(rig)
        ..connectError = null
        ..radio.rest.silent = true;
      await tester.runAsync(() async {
        rig.timers.elapse(const Duration(minutes: 1));
        await pumpEventQueue();
      });
      await settle(tester);
      expect(rows(tester), ['Ida Lund|In use|*', '$otherName|Connecting…']);
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 6)));
    });

    testWidgets('a pairing that is lost has a "Connect" that opens the pairing in its place', (tester) async {
      final rig = await withTwo(tester);
      await lose(tester, rig, device(rig), const BleFailure(BleFailureKind.pairing));
      await tapHeader(tester);
      expect(rows(tester), ['Ida Lund|In use|*', '$otherName|Connect the radio again']);
      expect((connect(0).evaluate().length, connect(1).evaluate().length), (0, 1));
      await tapKey(tester, 'own-radio-connect-1');
      expect(tester.widget<FirstRunScreen>(find.byType(FirstRunScreen)).instead, same(rig.own.all.last));
      device(rig).connectError = null;
      seeTwo(rig);
      await settle(tester);
      await tester.tap(find.text(otherName));
      await closed(tester);
      expect((rig.own.all.length, device(rig).connected), (2, true));
      expect(list, findsNothing, reason: 'none was added');
    });

    testWidgets('one that waits for its PIN goes on waiting when a setup of another is left', (tester) async {
      for (final firstToo in [false, true]) {
        final rig = await withTwo(tester);
        const pin = BleFailure(BleFailureKind.pairing);
        await lose(tester, rig, device(rig), pin);
        await lose(tester, rig, rig.box, firstToo ? pin : away);
        final before = (device(rig).connectCalls, rig.box.connectCalls);
        await tapHeader(tester);
        await tapKey(tester, 'add-radio');
        await tester.pageBack();
        await closed(tester);
        expect(device(rig).connectCalls, before.$1, reason: 'the phone would ask for its PIN');
        expect(rig.box.connectCalls > before.$2, !firstToo, reason: 'the first is looked for, unless it waits too');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a permission given in the setup of another is for all of them', (tester) async {
      final rig = await withTwo(tester);
      const missing = BleFailure(BleFailureKind.permission);
      await lose(tester, rig, device(rig), missing);
      await lose(tester, rig, rig.box, missing);
      await tapHeader(tester);
      await tapKey(tester, 'add-radio');
      device(rig).connectError = rig.box.connectError = null;
      await tester.pageBack();
      await closed(tester);
      await until(tester, () => rig.app.radios.every((radio) => radio.session.isStarted));
      expect((rig.box.connected, device(rig).connected), (true, true));
    });

    testWidgets('a permission given in a setup reaches the others beside one that is there, and one that waits for its PIN', (tester) async {
      for (final pin in [false, true]) {
        final rig = await withTwo(tester);
        await lose(tester, rig, device(rig), const BleFailure(BleFailureKind.permission));
        if (pin) await lose(tester, rig, rig.box, const BleFailure(BleFailureKind.pairing));
        final asked = rig.box.connectCalls;
        await tapHeader(tester);
        await tapKey(tester, 'add-radio');
        device(rig).connectError = null;
        await tester.pageBack();
        await closed(tester);
        await until(tester, () => rig.app.radios.last.session.isStarted);
        expect((device(rig).connected, rig.box.connectCalls), (true, asked), reason: pin ? 'no PIN is asked for' : 'it was there');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('"Connect" after everything was lost is for each that waits, also one that was connected before', (tester) async {
      final rig = await withTwo(tester);
      const missing = BleFailure(BleFailureKind.permission);
      await lose(tester, rig, device(rig), missing);
      await lose(tester, rig, rig.box, missing);
      device(rig).connectError = rig.box.connectError = null;
      await onBothClocks(tester, () => rig.app.connect());
      await until(tester, () => rig.app.radios.every((radio) => radio.session.isStarted));
    });

    testWidgets('the only radio is asked for again when a setup is left, as before there were several', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await showShell(tester, rig);
      await lose(tester, rig, rig.box, const BleFailure(BleFailureKind.pairing));
      final before = rig.box.connectCalls;
      await tapHeader(tester);
      await tester.tap(find.text('Search for radios'));
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      await tester.pageBack();
      await closed(tester);
      expect(rig.box.connectCalls, greaterThan(before));
    });

    testWidgets('Bluetooth switched off with every radio out of reach: each says so, and has a "Connect"', (tester) async {
      final rig = await withTwo(tester);
      for (final box in [rig.box, device(rig)]) {
        await lose(tester, rig, box, away);
      }
      await tapHeader(tester);
      expect(rows(tester), ['$boxName|Radio out of reach', '$otherName|Radio out of reach']);
      expect(find.text('Connect'), findsNothing);
      await tester.runAsync(() async {
        rig.ble.switchAdapter(BleAdapter.off);
        await pumpEventQueue();
      });
      await settle(tester);
      expect(rows(tester), ['$boxName|Bluetooth is off', '$otherName|Bluetooth is off']);
      expect((connect(0).evaluate().length, connect(1).evaluate().length), (1, 1));
      // Switched on again, both are tried as before.
      for (final box in [rig.box, device(rig)]) {
        box.connectError = null;
      }
      await tester.runAsync(() async {
        rig.ble.switchAdapter(BleAdapter.on);
        await pumpEventQueue();
        rig.timers.elapse(const Duration(seconds: 1));
        await pumpEventQueue();
      });
      await settle(tester);
      expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
    });

    testWidgets('Bluetooth that was off has a "Connect" that tries that radio again', (tester) async {
      final rig = await withTwo(tester);
      await lose(tester, rig, device(rig), const BleFailure(BleFailureKind.adapterOff));
      await tapHeader(tester);
      expect(rows(tester).last, '$otherName|Bluetooth is off');
      device(rig).connectError = null;
      await tapKey(tester, 'own-radio-connect-1');
      expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
      expect(connect(1), findsNothing);
    });

    testWidgets('one on a cable that was pulled out has none either: it is there again when the cable is', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await showShell(tester, rig);
      await add(tester, rig, cable);
      await tapHeader(tester);
      await tester.runAsync(() async {
        rig.usbLinks.last
          ..refuseOpen = LinkFault.other
          ..drop();
        await pumpEventQueue();
      });
      await settle(tester);
      expect((rows(tester).last, connect(1).evaluate().length), ('Heltec V3|Radio out of reach', 0));
      rig.usbLinks.last.refuseOpen = null;
      await tester.runAsync(() async {
        rig.timers.elapse(const Duration(seconds: 1));
        await pumpEventQueue();
      });
      await settle(tester);
      expect(rig.own.all.last.link.state, LinkState.connected);
    });

    testWidgets('after "Disconnect" one "Connect" is for all of them', (tester) async {
      final rig = await withTwo(tester);
      await tester.runAsync(rig.app.disconnect);
      await settle(tester);
      await tapHeader(tester);
      expect(rows(tester), ['$boxName|Disconnected by you', '$otherName|Disconnected by you']);
      expect(find.text('Connect'), findsOneWidget);
      await tapKey(tester, 'connect-all');
      await tester.runAsync(() async {
        rig.timers.elapse(const Duration(seconds: 11));
        await pumpEventQueue();
      });
      await settle(tester);
      expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected']);
      expect(find.text('Connect'), findsNothing);
    });

    testWidgets('the one in use while the first is just back: "In use", as no alarm holds it', (tester) async {
      final rig = await withTwo(tester);
      await lose(tester, rig, rig.box, away);
      rig.box.connectError = null;
      await tester.runAsync(() async {
        rig.timers.elapse(const Duration(seconds: 3));
        await pumpEventQueue();
      });
      await settle(tester);
      await tapHeader(tester);
      expect(rows(tester), ['Ida Lund|Connected', 'Spare|In use|*']);
    });

    void withAlarm(SetupRadio radio) => radio.rest
      ..version = 'v1.19.0-lou-25'
      ..console = {
        'lou': 'lou=1 chip=nrf52 has=sos power=off held=- region=off lowbatt=0',
        'sos': '> sent: !SOS no GPS bat41%',
        'sos clear': '> sent: !ALLCLEAR bat41%',
      };

    testWidgets('an alarm that is not cleared, with the radio before it away: only "In use"', (tester) async {
      final rig = await withTwo(tester, setUp: withAlarm);
      await lose(tester, rig, rig.box, away);
      await until(tester, () => rig.app.louSettings?.has('sos') ?? false);
      await onBothClocks(tester, rig.app.alarm.send);
      await tapHeader(tester);
      expect((rig.app.alarmStays, rows(tester).last), (true, 'Spare|In use|*'));
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('an alarm that is not cleared: the list says why its radio stays in use, until the all-clear', (tester) async {
      final rig = await withTwo(tester, setUp: withAlarm);
      for (var i = 0; i < 5 && rig.app.louSettings == null; i++) {
        await settle(tester);
      }
      await tapHeader(tester);
      await onBothClocks(tester, rig.app.alarm.send);
      await settle(tester);
      expect(rows(tester), ['Ida Lund|In use|*', 'Spare|Connected'], reason: 'it is the first: the alarm changes nothing');
      await tapKey(tester, 'own-radio-1');
      await tapKey(tester, 'radio-first');
      expect(rows(tester), ['Spare|Connected', 'Ida Lund|In use until the alarm is cleared|*']);
      await onBothClocks(tester, rig.app.alarm.allClear);
      await settle(tester);
      expect(rows(tester), ['Spare|In use|*', 'Ida Lund|Connected']);
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('radio settings that are not those of the first', () {
    testWidgets('each setting is named, with what the two have', (tester) async {
      for (final (change, here, there, apart) in <(void Function(SetupRadio), String, String, bool)>[
        ((radio) => radio.spreadingFactor = 7, 'SF7', 'SF8', true),
        ((radio) => radio.frequencyKhz = 869525, '869.525 MHz', '869.618 MHz', true),
        ((radio) => radio.bandwidthHz = 250000, '250.0 kHz', '62.5 kHz', true),
        // It is written in every message's header: they hear each other.
        ((radio) => radio.codingRate = 5, 'CR5', 'CR8', false),
        (
          (radio) => radio
            ..frequencyKhz = 868000
            ..codingRate = 5,
          '868.0 MHz, CR5',
          '869.618 MHz, CR8',
          true,
        ),
      ]) {
        final rig = await withTwo(tester, second: change);
        await tapHeader(tester);
        expect(rows(tester), [
          'Ida Lund|In use|*',
          ['Spare', 'Connected', 'Not set like Ida Lund', 'This one: $here. Ida Lund: $there.', if (apart) 'The two may not reach the same people.'].join('|'),
        ]);
        expect(rig.own.all, hasLength(2));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('nothing is said of one that is away, nor while the first is, and it is said again when it is back', (tester) async {
      final rig = await withTwo(tester, second: (radio) => radio.spreadingFactor = 7);
      await tapHeader(tester);
      expect(rows(tester).last, contains('Not set like Ida Lund'));
      await lose(tester, rig, rig.box, away);
      expect(rows(tester).join(), isNot(contains('Not set like')));
      rig.box.connectError = null;
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 3)));
      await until(tester, () => rig.app.radios.first.session.isStarted);
      await settle(tester);
      expect(rows(tester).last, contains('Not set like Ida Lund'));
      await lose(tester, rig, device(rig), away);
      expect(rows(tester).join(), isNot(contains('Not set like')));
    });

    testWidgets('another first turns the comparison round, and three are each compared with the first', (tester) async {
      final rig = await withTwo(tester, second: (radio) => radio.spreadingFactor = 7);
      device(rig, third, 0xC0, 'Hut').radio.spreadingFactor = 7;
      await add(tester, rig, third);
      await tapHeader(tester);
      expect([for (final row in rows(tester)) row.contains('|Not set like Ida Lund|This one: SF7. Ida Lund: SF8.|')], [false, true, true]);
      await tapKey(tester, 'own-radio-1');
      await tapKey(tester, 'radio-first');
      expect(rows(tester)[0], 'Spare|In use|*');
      expect(rows(tester)[1], contains('|Not set like Spare|This one: SF8. Spare: SF7.|'));
      expect(rows(tester)[2], 'Hut|Connected');
    });

    /// What the second row says when the first radio has learned [there] and the second [here], both by themselves,
    /// or when the second is one that [learns] nothing.
    Future<String> regions(WidgetTester tester, {String? there = 'se-jkp', required String? here, bool learns = true, bool decides = true, String? country = 'SE'}) async {
      final rig = await withTwo(tester, country: country, setUp: (radio) => radio
        ..learns = true
        ..scope = 'se', second: (radio) => radio.learns = learns);
      if (decides) await tester.runAsync(() async => rig.app.scope.letRadioDecide());
      await settle(tester);
      await tapHeader(tester);
      final before = rows(tester).last;
      expect(before, 'Spare|Connected', reason: 'as the app set them');
      rig.radio.scope = there;
      if (learns) device(rig).radio.scope = here;
      // The app asks each radio again every minute.
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 30)));
        await settle(tester);
      }
      expect(rig.app.scope.choice.scope, there);
      final row = rows(tester).last;
      await tester.pumpWidget(const SizedBox());
      return row;
    }

    testWidgets('regions the radios learned themselves are compared, others not', (tester) async {
      const differs = 'Spare|Connected|Not set like Ida Lund|This one: se-ost. Ida Lund: se-jkp.|The two may not reach the same people.';
      expect(await regions(tester, here: 'se-ost'), differs);
      expect(await regions(tester, here: null), contains('|This one: none. Ida Lund: se-jkp.|'));
      expect(await regions(tester, here: 'se-jkp'), 'Spare|Connected');
      expect(await regions(tester, here: null, learns: false), 'Spare|Connected', reason: 'it takes over that of the first with the turn');
      expect(await regions(tester, there: 'se', here: 'se-ost'), contains('|This one: se-ost. Ida Lund: se.|'), reason: 'only the second one changed');
      // "Decide for me": what a radio learned itself is used too.
      expect(await regions(tester, here: 'se-ost', decides: false), differs);
      expect(await regions(tester, here: 'se', decides: false), 'Spare|Connected', reason: 'it learned nothing: it takes over that of the first');
      expect(await regions(tester, here: null, learns: false, decides: false, country: null), 'Spare|Connected', reason: 'nor has it any to compare');
    });

    testWidgets('a radio that came back is not compared before it has said its region again', (tester) async {
      for (final first in [false, true]) {
        final rig = await withTwo(tester, setUp: (radio) => radio
          ..learns = true
          ..scope = 'se');
        await tester.runAsync(() async => rig.app.scope.letRadioDecide());
        await settle(tester);
        device(rig).radio.scope = 'se-ost';
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 30)));
          await settle(tester);
        }
        await tapHeader(tester);
        expect(rows(tester).last, contains('This one: se-ost. Ida Lund: se.'));
        final back = first ? rig.box : device(rig);
        back.radio.silentGetScope = true;
        await lose(tester, rig, back, away);
        back.connectError = null;
        await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 3)));
        await until(tester, () => rig.app.radios.every((radio) => radio.session.isStarted));
        await settle(tester);
        expect(rows(tester).join(), isNot(contains('Not set like')), reason: first ? 'the first' : 'the second');
        // Its answer is the same as before: nothing is chosen anew, and still the two are compared again.
        back.radio.silentGetScope = false;
        for (var i = 0; i < 4 && !rows(tester).join().contains('Not set like'); i++) {
          await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 30)));
          await settle(tester);
        }
        expect(rows(tester).last, contains('This one: se-ost. Ida Lund: se.'), reason: first ? 'the first' : 'the second');
        await tester.pumpWidget(const SizedBox());
      }
    });

    for (final (name, mode, scale) in [('light', ThemeMode.light, 1.0), ('dark', ThemeMode.dark, 1.0), ('large', ThemeMode.light, 2.0)]) {
      testWidgets('how it looks, $name', (tester) async {
        await withTwo(tester, second: (radio) => radio..spreadingFactor = 7..bandwidthHz = 250000, mode: mode, textScale: scale);
        await tapHeader(tester);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/own_radios_differ_$name.png'));
      });
    }
  });

  testWidgets('with no radio remembered there is nothing to add to', (tester) async {
    final rig = await openRig(tester, kept: kept);
    for (final (remembered, buttons) in [(null, 0), (kept, 1)]) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(remembered),
          theme: StafettTheme.light,
          home: MyRadioScreen(
            app: rig.app,
            countryCode: 'SE',
            kept: (_) => remembered,
            onAdd: () {},
            onSearch: () {},
            onUseAnother: (_) async {},
            onConnect: () async {},
          ),
        ),
      );
      await settle(tester);
      await openRadio(tester);
      expect(find.byKey(const Key('add-radio')), findsNWidgets(buttons));
    }
  });

  testWidgets('the name shown while no radio is there is not that of one that was removed', (tester) async {
    final rig = await withTwo(tester);
    await lose(tester, rig, device(rig), away);
    expect(await rig.store.loadOwnName(), 'Ida Lund');
    await tapHeader(tester);
    await tapKey(tester, 'own-radio-0');
    await tapKey(tester, 'radio-remove');
    await until(tester, () => rig.app.radios.length == 1);
    await settle(tester);
    expect(await rig.store.loadOwnName(), isNot('Ida Lund'));
  });

  testWidgets('a radio with no name at all is called "Radio"', (tester) async {
    final rig = await withTwo(tester);
    device(rig, const KeptRadio(RadioKind.bluetooth, 'C4:5B:BE:00:99:02'), 0xD0, ' ');
    await add(tester, rig, const KeptRadio(RadioKind.bluetooth, 'C4:5B:BE:00:99:02'));
    await tapHeader(tester);
    expect(rows(tester).last, '${strings.settingsRadio}|Connected');
  });

  testWidgets('for a screen reader: the one in use is the selected one, and the order can be changed', (tester) async {
    final reader = tester.ensureSemantics();
    await withTwo(tester);
    await tapHeader(tester);
    expect(
      tester.getSemantics(find.byKey(const Key('own-radio-0'))),
      isSemantics(label: 'Ida Lund\nIn use', isButton: true, isSelected: true, hasTapAction: true),
    );
    expect(tester.getSemantics(find.byKey(const Key('own-radio-1'))), isSemantics(label: 'Spare\nConnected', isButton: true, isSelected: false));
    reader.dispose();
  });

  group('how it looks', () {
    for (final (mode, scale, name) in [
      (ThemeMode.light, 1.0, 'light'),
      (ThemeMode.dark, 1.0, 'dark'),
      (ThemeMode.light, 2.0, 'large'),
    ]) {
      Future<void> golden(String what) => expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/own_radios_${what}_$name.png'));

      testWidgets('$name: three radios, one of them to connect again, and the sheet of one', (tester) async {
        final rig = await withTwo(tester, mode: mode, textScale: scale);
        device(rig, third, 0xC0, 'Hut');
        await add(tester, rig, third);
        await lose(tester, rig, device(rig, third), const BleFailure(BleFailureKind.pairing));
        await tapHeader(tester);
        await golden('list');
        await tapKey(tester, 'own-radio-1');
        await golden('sheet');
        expect(tester.takeException(), isNull);
      });
    }
  });
}
