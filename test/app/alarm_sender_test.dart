import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/alarm_sender.dart';
import 'package:stafett/src/app/lou_settings.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../ui/first_run_support.dart' show settle;
import 'fake_place.dart';
import 'lou_console.dart';

const here = (57.123456, 14.6);
const line = 'sos 57.12346,14.60000';
const tooSoon = 'Error, sent less than a minute ago, wait 42 s';

void main() {
  late Console console;
  late FakePlace place;
  late MemoryChatStore store;
  late Alarm alarm;
  LouSettings? radio;

  /// The alarm over a scripted radio. The time is the test's own: a pump moves it.
  Future<void> open(WidgetTester tester, {(double, double)? at, bool on = true, bool allows = true}) async {
    await tester.runAsync(() async => (console, radio) = await settings());
    console.lines.clear();
    place = FakePlace(here: at, allows: allows);
    store = MemoryChatStore();
    alarm = Alarm(store, place: place, radio: () => radio);
    if (on) await alarm.setWithPlace(true);
    place.asked = 0;
  }

  /// Sends, and lets the short glance at the place pass.
  Future<bool> send(WidgetTester tester) async {
    bool? sent;
    unawaited(alarm.send().then((v) => sent = v));
    await tester.pump(Alarm.glance);
    await settle(tester);
    return sent!;
  }

  /// The all-clear, or an alarm the radio refuses: what came of it, once the radio has answered.
  Future<Object?> outcome(WidgetTester tester, Future<Object?> Function() act) async {
    Object? came = 'nothing yet';
    unawaited(act().then((_) => came = null, onError: (Object e) => came = e));
    await tester.pump(Alarm.glance);
    await settle(tester);
    return came;
  }

  /// Lets more than the whole search time pass, so that whatever would still follow has followed,
  /// and leaves no timer at the end.
  Future<void> finish(WidgetTester tester) async {
    for (var i = 0; i < 14; i++) {
      await tester.pump(Alarm.rest);
      await settle(tester);
    }
    unawaited(alarm.dispose());
    await settle(tester);
    await tester.pump(Alarm.limit);
  }

  group('with the switch off', () {
    testWidgets('the alarm goes without a place, and the phone is never asked for one', (tester) async {
      await open(tester, at: here, on: false);
      alarm.prepare();
      expect(await send(tester), isFalse);
      expect(console.lines, ['sos']);
      expect([place.asked, place.searches], [0, 0]);
      expect(alarm.follow, AlarmFollow.none);
      await finish(tester);
      expect(console.lines, ['sos'], reason: 'no second alarm');
    });
  });

  group('the switch', () {
    testWidgets('asks Android, is kept, and is read again at the next start', (tester) async {
      await open(tester, on: false);
      expect(alarm.withPlace, isFalse);
      await alarm.setWithPlace(true);
      expect([alarm.withPlace, alarm.refused, place.asked], [true, false, 1]);
      final next = Alarm(store, place: place, radio: () => radio);
      await next.read();
      expect(next.withPlace, isTrue);
      expect(place.asked, 1, reason: 'a start asks nothing');
      await alarm.setWithPlace(false);
      expect(place.asked, 1, reason: 'switching off asks nothing');
      await next.read();
      expect(next.withPlace, isFalse);
    });

    testWidgets('stays off when Android says no, and says so until it is switched again', (tester) async {
      await open(tester, on: false, allows: false);
      await alarm.setWithPlace(true);
      expect([alarm.withPlace, alarm.refused], [false, true]);
      await alarm.setWithPlace(false);
      expect(alarm.refused, isFalse, reason: 'switched off by the owner is no refusal');
      place.allows = true;
      await alarm.setWithPlace(true);
      expect([alarm.withPlace, alarm.refused], [true, false]);
    });

    testWidgets('is off at a start when the owner has taken the permission back', (tester) async {
      await open(tester);
      place.allows = false;
      await alarm.read();
      expect(alarm.withPlace, isFalse);
    });

    testWidgets('on a phone with no answer stays off', (tester) async {
      await open(tester, on: false);
      alarm.place = null;
      await alarm.setWithPlace(true);
      expect([alarm.withPlace, alarm.refused], [false, true]);
    });
  });

  group('a place that is known', () {
    testWidgets('goes with the alarm, and nothing follows', (tester) async {
      await open(tester, at: here);
      alarm.prepare();
      expect(await send(tester), isTrue);
      expect(alarm.follow, AlarmFollow.none);
      await finish(tester);
      expect(console.lines, [line]);
    });

    testWidgets('goes also when the control was never held: a screen reader sends by a question', (tester) async {
      await open(tester, at: here);
      expect(await send(tester), isTrue);
      expect(console.lines, [line]);
    });

    testWidgets('found while the control is held goes with the alarm', (tester) async {
      await open(tester);
      alarm.prepare();
      await tester.pump(const Duration(seconds: 2));
      place.arrive(here);
      expect(await send(tester), isTrue);
      expect(console.lines, [line]);
      expect(place.searches, 1, reason: 'the search from the hold is used, no new one');
    });
  });

  testWidgets('letting go before the end stops the search', (tester) async {
    await open(tester);
    alarm.prepare();
    expect(place.searching, isTrue);
    alarm.letGo();
    expect(place.searching, isFalse);
    expect(console.lines, isEmpty);
    alarm.letGo();
    expect(place.stops, 1);
  });

  group('a place that is not known yet', () {
    testWidgets('does not hold the alarm up; it follows in a second one after the radio\'s rest', (tester) async {
      await open(tester);
      alarm.prepare();
      expect(await send(tester), isFalse);
      expect(console.lines, ['sos']);
      expect(alarm.follow, AlarmFollow.looking);
      place.arrive((1, 2));
      place.here = here; // the person went on during the minute
      await tester.pump(const Duration(seconds: 60));
      expect(console.lines, ['sos'], reason: 'the radio sends one a minute');
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(console.lines, ['sos', line], reason: 'where the phone is now, not a minute ago');
      expect(alarm.follow, AlarmFollow.sent);
      await finish(tester);
      expect(console.lines, hasLength(2));
    });

    testWidgets('is looked for again until it is found', (tester) async {
      await open(tester);
      await send(tester);
      await tester.pump(const Duration(minutes: 4));
      expect(console.lines, ['sos']);
      place.here = here;
      await tester.pump(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      await settle(tester);
      expect(console.lines, ['sos', line]);
      await finish(tester);
    });

    testWidgets('is given up after ten minutes, and that is said', (tester) async {
      await open(tester);
      await send(tester);
      for (var m = 0; m < 9; m++) {
        await tester.pump(const Duration(minutes: 1));
      }
      expect(alarm.follow, AlarmFollow.looking);
      for (var m = 0; m < 3; m++) {
        await tester.pump(const Duration(minutes: 1));
      }
      expect(alarm.follow, AlarmFollow.notFound);
      expect(place.searching, isFalse);
      place.here = here;
      await finish(tester);
      expect(console.lines, ['sos']);
    });

    testWidgets('with the phone\'s location switched off it pauses between its tries', (tester) async {
      await open(tester);
      await send(tester);
      place.allows = false;
      final before = place.searches;
      await tester.pump(const Duration(seconds: 61));
      for (var s = 0; s < 60; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(place.searches - before, inInclusiveRange(5, 8));
      await finish(tester);
    });

    testWidgets('is sent again after a minute when the radio refuses it, or is away for a while', (tester) async {
      await open(tester);
      await send(tester);
      console.instead[line] = tooSoon;
      place.arrive(here);
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(console.lines, ['sos', line]);
      expect(alarm.follow, AlarmFollow.looking, reason: 'refused is not sent');
      final gone = radio;
      radio = null;
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(console.lines, hasLength(2));
      radio = gone;
      console.instead.clear();
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(console.lines, ['sos', line, line]);
      expect(alarm.follow, AlarmFollow.sent);
      await finish(tester);
    });

    testWidgets('never follows after the all-clear', (tester) async {
      await open(tester);
      await send(tester);
      expect(await outcome(tester, alarm.allClear), isNull);
      expect(alarm.follow, AlarmFollow.none);
      expect(place.searching, isFalse, reason: 'the phone stops looking');
      place.here = here;
      await finish(tester);
      expect(console.lines, ['sos', 'sos clear']);
    });

    testWidgets('that comes in the same moment as the all-clear is not sent', (tester) async {
      await open(tester);
      await send(tester);
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(place.searching, isTrue, reason: 'the second search has begun');
      place.late = true;
      expect(await outcome(tester, alarm.allClear), isNull);
      place.arrive(here);
      await finish(tester);
      expect(console.lines, ['sos', 'sos clear']);
    });

    testWidgets('still follows when the all-clear did not go out', (tester) async {
      await open(tester);
      await send(tester);
      console.instead['sos clear'] = 'Error, not sent';
      expect(await outcome(tester, alarm.allClear), isA<LouRefused>());
      place.arrive(here);
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(console.lines, ['sos', 'sos clear', line]);
      await finish(tester);
    });

    testWidgets('one more alarm meanwhile takes over: the place goes once', (tester) async {
      await open(tester);
      await send(tester);
      await tester.pump(const Duration(seconds: 70));
      place.arrive(here);
      console.instead[line] = tooSoon;
      await settle(tester);
      console.instead.clear();
      console.lines.clear();
      expect(await send(tester), isTrue);
      expect(alarm.follow, AlarmFollow.none);
      await finish(tester);
      expect(console.lines, [line]);
    });

    testWidgets('one more alarm that the radio refuses leaves the first one\'s search going', (tester) async {
      await open(tester);
      await send(tester);
      console.instead['sos'] = tooSoon;
      alarm.prepare();
      alarm.letGo();
      expect(await outcome(tester, alarm.send), isA<LouRefused>());
      expect(alarm.follow, AlarmFollow.looking);
      place.arrive(here);
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(console.lines.last, line);
      await finish(tester);
    });
  });

  group('an alarm that did not go out', () {
    testWidgets('says so, stops the search, and nothing follows', (tester) async {
      await open(tester);
      console.instead['sos'] = tooSoon;
      alarm.prepare();
      expect(await outcome(tester, alarm.send), isA<LouRefused>());
      expect([alarm.follow, place.searching], [AlarmFollow.none, false]);
      place.here = here;
      await finish(tester);
      expect(console.lines, ['sos']);
    });

    testWidgets('with no radio is a refusal, for the all-clear too', (tester) async {
      await open(tester, on: false);
      radio = null;
      expect(await outcome(tester, alarm.send), isA<LouRefused>());
      expect(await outcome(tester, alarm.allClear), isA<LouRefused>());
    });
  });
}
