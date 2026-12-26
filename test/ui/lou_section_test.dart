import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/alarm_sender.dart';
import 'package:stafett/src/app/lou_settings.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/screens/my_radio_screen.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';

import '../app/fake_place.dart';
import '../app/lou_console.dart';
import 'first_run_support.dart' show settle;
import 'support.dart';

/// The section over a scripted lou radio whose settings were read once, as the app does at a start.
Future<(Console, LouSettings)> show(WidgetTester tester, LouPart part, {void Function(Console)? setUp, bool armed = true, FakePlace? place, bool placeOn = false}) async {
  late Console console;
  late LouSettings lou;
  await tester.runAsync(() async {
    (console, lou) = await settings(setUp: setUp);
    await lou.read();
  });
  console.lines.clear();
  final alarm = Alarm(MemoryChatStore(), place: place, radio: () => lou, now: tester.binding.clock.now);
  if (placeOn) await alarm.setWithPlace(true);
  tester.view.physicalSize = const Size(390, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: StafettTheme.light,
      home: Scaffold(
        body: SingleChildScrollView(
          child: LouSection(settings: lou, part: part, zone: () => const Duration(hours: 3), alarmArmed: armed, alarm: alarm),
        ),
      ),
    ),
  );
  return (console, lou);
}

Future<void> tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await settle(tester);
}

bool chosen(WidgetTester tester, String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byKey(const Key('choice-dot'))).evaluate().isNotEmpty;

bool isOn(WidgetTester tester, String name) => find.byKey(Key('$name-on')).evaluate().isNotEmpty;

void main() {
  setUpAll(loadFonts);

  group('for everybody', () {
    testWidgets('saving the battery is one choice of three, and the one the radio has is marked', (tester) async {
      await show(tester, LouPart.plain);
      expect(find.text('Save the radio\'s battery'), findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
      expect(find.text('Recommended'), findsOneWidget);
      expect(find.text('As long as possible'), findsOneWidget);
      expect(chosen(tester, 'battery-off'), isTrue);
      expect(chosen(tester, 'battery-recommended'), isFalse);
      expect(find.byKey(const Key('battery-custom')), findsNothing);
      expect(find.byKey(const Key('battery-held-wifi')), findsNothing);
    });

    testWidgets('a tap asks the radio, and the mark moves to what the radio answers', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      await tap(tester, 'battery-recommended');
      expect(console.lines.first, 'power recommended');
      expect(chosen(tester, 'battery-recommended'), isTrue);
      expect(chosen(tester, 'battery-off'), isFalse);
      await tap(tester, 'battery-extreme');
      expect(chosen(tester, 'battery-extreme'), isTrue);
    });

    testWidgets('switches set one by one mark none of the three, and say where they were set', (tester) async {
      await show(tester, LouPart.plain, setUp: (c) => c.profile = 'custom');
      for (final profile in ['off', 'recommended', 'extreme']) {
        expect(chosen(tester, 'battery-$profile'), isFalse);
      }
      expect(find.text('Set one by one, under Advanced.'), findsOneWidget);
    });

    testWidgets('says why nothing is saved now, one sentence for each reason', (tester) async {
      await show(tester, LouPart.plain, setUp: (c) => c.held = 'wifi+usb+later');
      expect(find.text('The radio\'s Wi-Fi is on, so nothing is saved now.'), findsOneWidget);
      expect(find.text('The radio is on a computer\'s USB port, so it does not sleep now.'), findsOneWidget);
      expect(find.byKey(const Key('battery-held-later')), findsNothing, reason: 'a reason a later radio adds has no sentence');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the other two reasons have their sentences too', (tester) async {
      await show(tester, LouPart.plain, setUp: (c) => c.held = 'gps+repeat');
      expect(find.text('The radio is finding its position, so it does not sleep now.'), findsOneWidget);
      expect(find.text('The radio passes messages on for others, so it listens all the time.'), findsOneWidget);
    });

    testWidgets('the radio\'s own sound while Stafett is connected is a switch', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      expect(find.text('No sound from the radio while Stafett is connected'), findsOneWidget);
      expect(isOn(tester, 'quiet-app'), isFalse);
      await tap(tester, 'quiet-app-switch');
      expect(console.lines.first, 'set quiet.app on');
      expect(isOn(tester, 'quiet-app'), isTrue);
      await tap(tester, 'quiet-app-switch');
      expect(console.lines, contains('set quiet.app off'));
      expect(isOn(tester, 'quiet-app'), isFalse);
    });

    testWidgets('the radio\'s silence at night is a switch that sets a night, with the phone\'s time zone first', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      expect(find.text('No sound from the radio at night'), findsOneWidget);
      expect(find.text('The radio sounds at any hour.'), findsOneWidget);
      expect(find.byKey(const Key('quiet-from')), findsNothing);
      await tap(tester, 'quiet-hours-switch');
      expect(console.lines.take(2), ['set tz.offset 3', 'set quiet.hours 22:00-07:00']);
      expect(isOn(tester, 'quiet-hours'), isTrue);
      expect(find.text('From 22:00'), findsOneWidget);
      expect(find.text('Until 07:00'), findsOneWidget);
      expect(find.text('The radio is silent between these hours, by your phone\'s clock.'), findsOneWidget);
      await tap(tester, 'quiet-hours-switch');
      expect(console.lines, contains('set quiet.hours off'));
      expect(isOn(tester, 'quiet-hours'), isFalse);
      expect(find.byKey(const Key('quiet-from')), findsNothing);
    });

    testWidgets('each of the two hours opens the phone\'s clock at the hour it has, and the hour picked is set', (tester) async {
      final (console, _) = await show(tester, LouPart.plain, setUp: (c) => c.quietHours = '21:30-06:15');
      expect(find.text('From 21:30'), findsOneWidget);
      await tester.tap(find.text('From 21:30'));
      await tester.pumpAndSettle();
      expect(tester.widget<TimePickerDialog>(find.byType(TimePickerDialog)).initialTime, const TimeOfDay(hour: 21, minute: 30));
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(console.lines, containsAllInOrder(['set tz.offset 3', 'set quiet.hours 21:30-06:15']));
      console.lines.clear();
      await tester.tap(find.text('Until 06:15'));
      await tester.pumpAndSettle();
      expect(tester.widget<TimePickerDialog>(find.byType(TimePickerDialog)).initialTime, const TimeOfDay(hour: 6, minute: 15));
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(console.lines, isEmpty, reason: 'nothing picked, nothing set');
    });

    testWidgets('a battery under the radio\'s warning voltage is said first, and a good one is not mentioned', (tester) async {
      await show(tester, LouPart.plain, setUp: (c) => c.battery = 3420);
      final warning = find.text('The radio\'s battery is nearly empty. Charge it soon, or the radio switches itself off.');
      expect(warning, findsOneWidget);
      expect(tester.getTopLeft(warning).dy, lessThan(tester.getTopLeft(find.text('Save the radio\'s battery')).dy));
      await show(tester, LouPart.plain);
      expect(find.byKey(const Key('battery-low')), findsNothing);
    });

    testWidgets('a radio without a part shows nothing of it', (tester) async {
      await show(tester, LouPart.plain, setUp: (c) => c.has = 'power');
      expect(find.text('Save the radio\'s battery'), findsOneWidget);
      expect(find.byKey(const Key('quiet-app-switch')), findsNothing);
    });

    testWidgets('a radio with neither shows nothing at all', (tester) async {
      await show(tester, LouPart.plain, setUp: (c) => c.has = 'block');
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('a change the radio refuses leaves the mark where it was and says so', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      console.instead['power extreme'] = 'Error, use off, recommended or extreme';
      await tap(tester, 'battery-extreme');
      expect(chosen(tester, 'battery-off'), isTrue);
      expect(chosen(tester, 'battery-extreme'), isFalse);
      expect(find.text('The radio did not change that. Try again.'), findsOneWidget);
      console.instead.clear();
      await tap(tester, 'battery-extreme');
      expect(chosen(tester, 'battery-extreme'), isTrue);
      expect(find.text('The radio did not change that. Try again.'), findsNothing, reason: 'gone once a change went through');
    });
  });

  group('the alarm', () {
    // The count starts a tenth of a second after the finger lands: until then it could be the
    // start of a scroll.
    const heldLongEnough = Duration(milliseconds: 3150);

    /// A finger down on the control for [span], then up.
    Future<void> hold(WidgetTester tester, Duration span) async {
      final finger = await tester.startGesture(tester.getCenter(find.byKey(const Key('alarm-hold'))));
      await tester.pump();
      await tester.pump(span);
      await finger.up();
      await settle(tester);
    }

    testWidgets('is offered on a radio that can send one, and on no other', (tester) async {
      await show(tester, LouPart.plain);
      expect(find.text('Alarm'), findsOneWidget);
      expect(find.text('Hold for 3 seconds to send an alarm'), findsOneWidget);
      expect(find.byKey(const Key('alarm-said')), findsNothing);
      expect(find.byKey(const Key('alarm-all-clear')), findsNothing);
      await show(tester, LouPart.plain, setUp: (c) => c.has = 'power,quiet');
      expect(find.byKey(const Key('alarm-hold')), findsNothing);
    });

    testWidgets('a tap, and a hold that is let go a moment early, send nothing', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      await tester.tap(find.byKey(const Key('alarm-hold')));
      await settle(tester);
      await hold(tester, const Duration(milliseconds: 2900));
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(console.lines, isEmpty);
      expect(find.byKey(const Key('alarm-said')), findsNothing);
    });

    testWidgets('with animations switched off on the phone it must be held just as long', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final (console, _) = await show(tester, LouPart.plain);
      await hold(tester, const Duration(milliseconds: 2900));
      expect(console.lines, isEmpty);
      await hold(tester, heldLongEnough);
      expect(console.lines, ['sos']);
    });

    testWidgets('held for 3 seconds it sends one alarm, says so, and offers the all-clear', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      await hold(tester, heldLongEnough);
      expect(console.lines, ['sos'], reason: 'the place is off until it is switched on');
      expect(tester.getSize(find.byKey(const Key('alarm-held'))).width, 0, reason: 'the bar is empty again');
      expect(find.text('The alarm went out.'), findsOneWidget);
      await tester.tap(find.text('Send that all is well again'));
      await settle(tester);
      expect(console.lines, ['sos', 'sos clear']);
      expect(find.text('The all-clear went out.'), findsOneWidget);
      expect(find.byKey(const Key('alarm-all-clear')), findsNothing, reason: 'there is no alarm out to clear');
    });

    /// What a screen reader does on a long press: the control's semantic action, no finger.
    void longPress(WidgetTester tester) => tester.semantics.performAction(
          find.semantics.byLabel('Hold for 3 seconds to send an alarm'),
          SemanticsAction.longPress,
        );

    testWidgets('a screen reader\'s long press asks first: cancel sends nothing, send sends one alarm', (tester) async {
      final handle = tester.ensureSemantics();
      final (console, _) = await show(tester, LouPart.plain);
      longPress(tester);
      await settle(tester);
      expect(find.byKey(const Key('alarm-confirm')), findsOneWidget);
      expect(console.lines, isEmpty, reason: 'nothing goes before the answer');
      await tester.tap(find.byKey(const Key('alarm-confirm-cancel')));
      await settle(tester);
      expect(find.byKey(const Key('alarm-confirm')), findsNothing);
      expect(console.lines, isEmpty);
      longPress(tester);
      await settle(tester);
      await tester.tap(find.byKey(const Key('alarm-confirm-send')));
      await settle(tester);
      expect(console.lines, ['sos']);
      expect(find.text('The alarm went out.'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a yes to the question counts also when the radio\'s part of the page has gone meanwhile', (tester) async {
      final handle = tester.ensureSemantics();
      final navigator = GlobalKey<NavigatorState>();
      final here = ValueNotifier(true);
      late Console console;
      late LouSettings lou;
      await tester.runAsync(() async => (console, lou) = await settings());
      console.lines.clear();
      final alarm = Alarm(MemoryChatStore(), radio: () => lou, now: tester.binding.clock.now);
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        theme: StafettTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ValueListenableBuilder(
              valueListenable: here,
              builder: (_, there, _) => there ? LouSection(settings: lou, part: LouPart.plain, zone: () => Duration.zero, alarmArmed: true, alarm: alarm) : const SizedBox(),
            ),
          ),
        ),
      ));
      longPress(tester);
      await settle(tester);
      here.value = false;
      await settle(tester);
      await tester.tap(find.byKey(const Key('alarm-confirm-send')));
      await settle(tester);
      expect(console.lines, ['sos']);
      handle.dispose();
    });

    testWidgets('the question says that the place goes with it, when it does', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, LouPart.plain, place: FakePlace(), placeOn: true);
      longPress(tester);
      await settle(tester);
      expect(find.descendant(of: find.byKey(const Key('alarm-confirm')), matching: find.textContaining('where you are if the phone can find it')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a hold that goes on past the 3 seconds still sends once', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      await hold(tester, const Duration(seconds: 8));
      expect(console.lines, ['sos']);
    });

    testWidgets('the radio\'s one alarm a minute is said plainly, and the one that is out can be cleared', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      console.instead['sos'] = 'Error, sent less than a minute ago, wait 42 s';
      await hold(tester, heldLongEnough);
      expect(find.text('An alarm went out less than a minute ago. Wait a little, then hold again.'), findsOneWidget);
      expect(find.byKey(const Key('alarm-all-clear')), findsOneWidget);
    });

    testWidgets('an alarm that did not go out is tried again, says so, and can be stopped', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      console.instead['sos'] = 'Error, not sent';
      await hold(tester, heldLongEnough);
      expect(find.textContaining('The alarm has not gone out. Stafett tries again'), findsOneWidget);
      await tester.pump(Alarm.again);
      await settle(tester);
      expect(console.lines, ['sos', 'sos']);
      await tap(tester, 'alarm-stop');
      expect(find.byKey(const Key('alarm-said')), findsNothing);
      await tester.pump(Alarm.again);
      await settle(tester);
      expect(console.lines, ['sos', 'sos']);
    });

    testWidgets('an all-clear that did not go leaves the alarm out, to be cleared again', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      await hold(tester, heldLongEnough);
      console.instead['sos clear'] = 'Error, not sent';
      await tester.tap(find.text('Send that all is well again'));
      await settle(tester);
      expect(find.byKey(const Key('alarm-all-clear')), findsOneWidget);
      expect(find.textContaining('The all-clear did not go out'), findsOneWidget);
    });

    testWidgets('goes out also while a setting is being changed', (tester) async {
      final (console, _) = await show(tester, LouPart.plain);
      console.silent = true;
      await tester.tap(find.byKey(const Key('battery-extreme')));
      await tester.pump();
      console.silent = false;
      await hold(tester, heldLongEnough);
      await tester.pump(const Duration(seconds: 30));
      await settle(tester);
      expect(console.lines, contains('sos'));
      await tester.pump(Alarm.again);
      await settle(tester);
    });

    testWidgets('the page going away under the finger stops the search', (tester) async {
      final place = FakePlace();
      await show(tester, LouPart.plain, place: place, placeOn: true);
      final finger = await tester.startGesture(tester.getCenter(find.byKey(const Key('alarm-hold'))));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(place.searching, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(place.searching, isFalse);
      await finger.up();
    });

    testWidgets('says where the phone is, once that is switched on', (tester) async {
      final place = FakePlace(here: (57.5, 14.25));
      final (console, _) = await show(tester, LouPart.plain, place: place);
      expect(isOn(tester, 'alarm-place'), isFalse);
      expect(find.textContaining('Your position goes with it only if your radio knows it'), findsOneWidget);
      await tap(tester, 'alarm-place-switch');
      expect(isOn(tester, 'alarm-place'), isTrue);
      expect(find.textContaining('where you are if the phone can find it'), findsOneWidget);
      expect(console.lines, isEmpty);
      await hold(tester, heldLongEnough);
      expect(console.lines, ['sos 57.50000,14.25000']);
      expect(find.text('The alarm went out, with where you are.'), findsOneWidget);
      expect(find.byKey(const Key('alarm-follow')), findsNothing);
      await tap(tester, 'alarm-place-switch');
      expect(isOn(tester, 'alarm-place'), isFalse);
    });

    testWidgets('says what to do when Android does not give the place', (tester) async {
      await show(tester, LouPart.plain, place: FakePlace(allows: false));
      await tap(tester, 'alarm-place-switch');
      expect(isOn(tester, 'alarm-place'), isFalse);
      expect(find.textContaining('does not let Stafett see exactly where you are'), findsOneWidget);
    });

    testWidgets('a hold let go early stops the search', (tester) async {
      final place = FakePlace();
      final (console, _) = await show(tester, LouPart.plain, place: place, placeOn: true);
      await hold(tester, const Duration(seconds: 1));
      expect([place.searches, place.searching], [1, false]);
      expect(console.lines, isEmpty);
    });

    testWidgets('goes out at once without the place, and says what becomes of it', (tester) async {
      final place = FakePlace();
      final (console, _) = await show(tester, LouPart.plain, place: place, placeOn: true);
      await hold(tester, heldLongEnough);
      await tester.pump(Alarm.glance);
      await settle(tester);
      expect(console.lines, ['sos']);
      expect(find.text('The alarm went out.'), findsOneWidget);
      expect(find.textContaining('Keep Stafett open'), findsOneWidget);
      await tester.pump(Alarm.limit);
      await tester.pump(Alarm.rest);
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(find.text('Where you are may not have gone out. Write it in a message.'), findsOneWidget);
      await hold(tester, heldLongEnough);
      await tester.pump(Alarm.glance);
      place.arrive((57.5, 14.25));
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(console.lines, ['sos', 'sos', 'sos 57.50000,14.25000']);
      expect(find.text('A second alarm went out, with where you are.'), findsOneWidget);
      await tap(tester, 'alarm-all-clear');
      expect(find.byKey(const Key('alarm-follow')), findsNothing);
    });

    testWidgets('a build for testing sends nothing and says why', (tester) async {
      final (console, _) = await show(tester, LouPart.plain, armed: false);
      await hold(tester, heldLongEnough);
      expect(console.lines, isEmpty);
      expect(find.text('This is a test build of Stafett, so no alarm is sent from it.'), findsOneWidget);
      expect(find.byKey(const Key('alarm-all-clear')), findsNothing);
    });

    testWidgets('the section is not armed unless it is told to be: the tests run in a build for testing', (tester) async {
      late LouSettings lou;
      await tester.runAsync(() async => (_, lou) = await settings());
      expect(LouSection(settings: lou, part: LouPart.plain).alarmArmed, isFalse);
    });
  });

  group('as it looks', () {
    for (final part in LouPart.values) {
      testWidgets('${part.name}, with something held back and one switch on', (tester) async {
        await show(tester, part, setUp: (c) {
          c.held = 'usb';
          c.profile = 'recommended';
          c.switches = {'cpu': true, 'ble.sleep': true, 'ble.tune': true, 'light': true, 'idle': false, 'gps': false, 'lna.off': false};
          c.quietApp = 'on';
          c.quietHours = '22:00-07:00';
          c.rounding = 500;
        });
        tester.view.physicalSize = Size(390, part == LouPart.plain ? 1010 : 1560);
        await tester.pump();
        await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/lou-${part.name}.png'));
      });
    }
  });

  group('in Advanced', () {
    testWidgets('every switch the radio has is shown with a sentence, in the radio\'s order', (tester) async {
      await show(tester, LouPart.advanced);
      expect(find.text('Battery saving, one by one'), findsOneWidget);
      final titles = [
        'Slower processor when there is nothing to do',
        'Bluetooth rests between messages',
        'Short sleeps between messages',
        'Sleep while no phone is connected',
      ];
      var last = -1.0;
      for (final title in titles) {
        final at = tester.getTopLeft(find.text(title)).dy;
        expect(at, greaterThan(last), reason: title);
        last = at;
      }
      expect(find.text('The radio takes a few seconds longer to find.'), findsOneWidget);
      expect(find.text('Weaker receiver'), findsNothing, reason: 'this radio has no such switch');
    });

    testWidgets('a switch is set on the radio by its own name, and shows what the radio answers', (tester) async {
      final (console, _) = await show(tester, LouPart.advanced);
      expect(isOn(tester, 'power-idle'), isFalse);
      await tap(tester, 'power-idle-switch');
      expect(console.lines.first, 'set power.idle on');
      expect(isOn(tester, 'power-idle'), isTrue);
      expect(isOn(tester, 'power-cpu'), isFalse);
      await tap(tester, 'power-idle-switch');
      expect(console.lines, contains('set power.idle off'));
    });

    testWidgets('a switch a later radio adds is shown under the radio\'s own name', (tester) async {
      final (console, _) = await show(tester, LouPart.advanced, setUp: (c) => c.switches['warp'] = true);
      expect(find.text('warp'), findsOneWidget);
      expect(isOn(tester, 'power-warp'), isTrue);
      await tap(tester, 'power-warp-switch');
      expect(console.lines.first, 'set power.warp off');
    });

    testWidgets('how the radio listens is one of three', (tester) async {
      final (console, _) = await show(tester, LouPart.advanced);
      expect(chosen(tester, 'listening-off'), isTrue);
      await tap(tester, 'listening-on');
      expect(console.lines.first, 'set power.rx on');
      expect(chosen(tester, 'listening-on'), isTrue);
      await tap(tester, 'listening-deep');
      expect(console.lines, contains('set power.rx deep'));
      expect(chosen(tester, 'listening-deep'), isTrue);
    });

    testWidgets('switching off before the battery is empty says the voltage, and off says what that costs', (tester) async {
      final (console, _) = await show(tester, LouPart.advanced);
      expect(isOn(tester, 'low-battery'), isTrue);
      expect(find.text('The radio switches itself off at 3.30 V. That keeps the battery healthy.'), findsOneWidget);
      await tap(tester, 'low-battery-switch');
      expect(console.lines.first, 'set lowbatt off');
      expect(isOn(tester, 'low-battery'), isFalse);
      expect(find.text('The radio runs until the battery is flat, which wears the battery out.'), findsOneWidget);
      await tap(tester, 'low-battery-switch');
      expect(console.lines, contains('set lowbatt 3300'));
      expect(isOn(tester, 'low-battery'), isTrue);
    });

    testWidgets('a voltage the owner set another way is shown as it is', (tester) async {
      await show(tester, LouPart.advanced, setUp: (c) => c.lowBattery = 3450);
      expect(find.text('The radio switches itself off at 3.45 V. That keeps the battery healthy.'), findsOneWidget);
    });

    testWidgets('quick start-up is a switch, on as the radio says, and is offered only by a radio that has it', (tester) async {
      final (console, _) = await show(tester, LouPart.advanced);
      expect(find.text('Quick start-up'), findsOneWidget);
      expect(isOn(tester, 'quick-start'), isTrue);
      await tap(tester, 'quick-start-switch');
      expect(console.lines, contains('set boot.quick off'));
      expect(isOn(tester, 'quick-start'), isFalse);
      await tap(tester, 'quick-start-switch');
      expect(console.lines.last, 'set boot.quick on');
      expect(isOn(tester, 'quick-start'), isTrue);
      await show(tester, LouPart.advanced, setUp: (c) => c.has = 'power,lowbatt,privacy');
      expect(find.text('Quick start-up'), findsNothing);
    });

    testWidgets('how exactly others see the radio is one of four', (tester) async {
      final (console, _) = await show(tester, LouPart.advanced);
      expect(find.text('Exactly'), findsOneWidget);
      expect(find.text('Within 100 metres'), findsOneWidget);
      expect(find.text('Within 500 metres'), findsOneWidget);
      expect(find.text('Within 1 kilometre'), findsOneWidget);
      expect(chosen(tester, 'where-0'), isTrue);
      await tap(tester, 'where-500');
      expect(console.lines.first, 'set pos.round 500');
      expect(chosen(tester, 'where-500'), isTrue);
      expect(chosen(tester, 'where-0'), isFalse);
      await tap(tester, 'where-1000');
      expect(chosen(tester, 'where-1000'), isTrue);
      await tap(tester, 'where-0');
      expect(console.lines, contains('set pos.round off'));
    });

    testWidgets('the blocked are listed as far as they can be named, each with its way back', (tester) async {
      late Console console;
      late LouSettings lou;
      await tester.runAsync(() async {
        (console, lou) = await settings(setUp: (c) => c.blocked = ['name Ada', 'key 0a0b0c0d0e0f1011', 'key ffeeddccbbaa99887766']);
        await lou.read();
      });
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: StafettTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: LouSection(settings: lou, part: LouPart.advanced, nameOfKey: (start) => start == '0a0b0c0d0e0f1011' ? 'Bo' : null),
            ),
          ),
        ),
      );
      expect(find.text('Blocked'), findsOneWidget);
      expect(find.text('Ada, in groups'), findsOneWidget);
      expect(find.text('Bo'), findsOneWidget);
      expect(find.text('Someone your radio has no name for (ffeeddccbbaa)'), findsOneWidget);
      console.lines.clear();
      await tap(tester, 'unblock-1');
      expect(console.lines.first, 'block del 1');
      expect(find.text('Bo'), findsNothing);
      expect(find.text('Ada, in groups'), findsOneWidget);
      expect(find.byKey(const Key('unblock-1')), findsOneWidget, reason: 'the third is the second now');
    });

    testWidgets('with nobody blocked there is no such part', (tester) async {
      await show(tester, LouPart.advanced);
      expect(find.text('Blocked'), findsNothing);
    });

    testWidgets('a radio without those parts shows none of them', (tester) async {
      await show(tester, LouPart.advanced, setUp: (c) => c.has = 'sos,quiet');
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('a refusal is said here too', (tester) async {
      final (console, _) = await show(tester, LouPart.advanced);
      console.instead['set pos.round 100'] = 'Error, use off, 100, 500 or 1000 (metres)';
      await tap(tester, 'where-100');
      expect(chosen(tester, 'where-0'), isTrue);
      expect(find.byKey(const Key('lou-refused-advanced')), findsOneWidget);
    });
  });
}
