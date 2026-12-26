import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/ui/strings.dart';
import 'package:stafett/src/app/alarm_sender.dart';
import 'package:stafett/src/app/lou_settings.dart';
import 'package:stafett/src/background/alarm_given_up.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../background/support.dart' show FakeNotifier;
import '../ui/first_run_support.dart' show settle;
import 'fake_place.dart';
import 'lou_console.dart';

const here = (57.123456, 14.6);
const line = 'sos 57.12346,14.60000';
const tooSoon = 'Error, sent less than a minute ago, wait 42 s';

/// A store that can fail to write, as on a full phone.
class SometimesFull extends MemoryChatStore {
  bool failing = false;

  /// Each note of the alarm that was written: the app can be ended after any of them.
  final List<String> notes = [];

  @override
  Future<void> putSetting(String key, String? value) async {
    if (failing) throw StateError('full');
    if (key == Alarm.noteKey) notes.add(value ?? '');
    await super.putSetting(key, value);
  }
}

void main() {
  late Console console;
  late FakePlace place;
  late SometimesFull store;
  late Alarm alarm;
  LouSettings? radio;

  /// How far the phone's clock was set forwards or back since the test began.
  var shift = Duration.zero;
  DateTime phoneNow(WidgetTester tester) => tester.binding.clock.now().add(shift);

  /// The alarm over a scripted radio. The time is the test's own: a pump moves it.
  Future<void> open(WidgetTester tester, {(double, double)? at, bool on = true, bool allows = true}) async {
    await tester.runAsync(() async => (console, radio) = await settings());
    console.lines.clear();
    place = FakePlace(here: at, allows: allows);
    store = SometimesFull();
    shift = Duration.zero;
    alarm = Alarm(store, place: place, radio: () => radio, now: () => phoneNow(tester));
    if (on) await alarm.setWithPlace(true);
    place.asked = 0;
  }

  /// Sends, and lets the short glance at the place pass.
  Future<bool> send(WidgetTester tester) async {
    unawaited(alarm.send());
    await tester.pump(Alarm.glance);
    await settle(tester);
    return alarm.state == AlarmState.sentPlace;
  }

  /// The all-clear, or an alarm the radio refuses: the state once the radio has answered.
  Future<AlarmState> outcome(WidgetTester tester, Future<void> Function() act) async {
    unawaited(act());
    await tester.pump(Alarm.glance);
    await settle(tester);
    return alarm.state;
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

  /// Lets the radio's time to answer pass, and the quiet after it.
  Future<void> noAnswer(WidgetTester tester) async {
    await settle(tester);
    await tester.pump(const Duration(seconds: 30));
    await settle(tester);
  }

  Future<void> next(WidgetTester tester, Duration wait) async {
    await tester.pump(wait);
    await settle(tester);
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
      for (var i = 0; i < 4; i++) {
        await next(tester, const Duration(seconds: 12));
      }
      expect(console.lines, hasLength(2), reason: 'the radio said no: it is left alone for its minute');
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
      expect(await outcome(tester, alarm.allClear), AlarmState.cleared);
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
      expect(await outcome(tester, alarm.allClear), AlarmState.cleared);
      place.arrive(here);
      await finish(tester);
      expect(console.lines, ['sos', 'sos clear']);
    });

    testWidgets('still follows when the all-clear did not go out', (tester) async {
      await open(tester);
      await send(tester);
      console.instead['sos clear'] = 'Error, not sent';
      expect(await outcome(tester, alarm.allClear), AlarmState.notCleared);
      expect([alarm.follow, alarm.out], [AlarmFollow.looking, true]);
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
      expect(await outcome(tester, alarm.send), AlarmState.tooSoon);
      expect(alarm.follow, AlarmFollow.looking);
      place.arrive(here);
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(console.lines.last, line);
      await finish(tester);
    });
  });

  group('the place', () {
    testWidgets('found in the first minute still goes when the phone gives none later: its screen is off', (tester) async {
      await open(tester);
      await send(tester);
      await tester.pump(const Duration(seconds: 5));
      place.arrive(here);
      place.here = null;
      await tester.pump(const Duration(seconds: 56));
      expect(console.lines, ['sos'], reason: 'a newer one is looked for first');
      await tester.pump(Alarm.fresh);
      await settle(tester);
      expect(console.lines, ['sos', line]);
      expect([alarm.follow, place.searching], [AlarmFollow.sent, false]);
      await finish(tester);
    });

    testWidgets('that is more than two minutes old never goes', (tester) async {
      await open(tester);
      await send(tester);
      place.arrive(here);
      place.here = null;
      radio = null;
      await tester.pump(Alarm.rest);
      await tester.pump(Alarm.fresh);
      await tester.pump(Alarm.rest); // the kept one is now 137 s old
      final back = await tester.runAsync(settings);
      (console, radio) = back!;
      console.lines.clear();
      await finish(tester);
      expect(console.lines, isEmpty);
      expect(alarm.follow, AlarmFollow.notFound);
    });

    testWidgets('switched off while the phone looks: it stops, and nothing found goes out', (tester) async {
      await open(tester);
      await send(tester);
      place.late = true;
      await alarm.setWithPlace(false);
      expect([alarm.follow, alarm.out], [AlarmFollow.none, true]);
      place.arrive(here);
      final before = place.searches;
      await finish(tester);
      expect(console.lines, ['sos']);
      expect(place.searches, before);
    });

    testWidgets('switched off and on again does not start the old search anew', (tester) async {
      await open(tester);
      await send(tester);
      await alarm.setWithPlace(false);
      await alarm.setWithPlace(true);
      place.here = here;
      await finish(tester);
      expect(console.lines, ['sos']);
    });

    testWidgets('switched off between the hold and the send does not go', (tester) async {
      await open(tester);
      alarm.prepare();
      unawaited(alarm.send());
      unawaited(alarm.setWithPlace(false));
      place.arrive(here);
      await tester.pump(Alarm.glance);
      await settle(tester);
      expect(console.lines, ['sos']);
      await finish(tester);
    });

    testWidgets('that came while the switch was off does not go when it is on again', (tester) async {
      await open(tester);
      final gone = radio;
      radio = null;
      await send(tester);
      place.late = true;
      await alarm.setWithPlace(false);
      place.arrive(here);
      place.here = null;
      await tester.pump();
      await alarm.setWithPlace(true);
      radio = gone;
      await tester.pump(Alarm.again);
      await settle(tester);
      expect(console.lines, ['sos']);
      await finish(tester);
    });

    testWidgets('allowed for the alarm is for the alarm only; allowed before, it is as before', (tester) async {
      await open(tester, on: false);
      await alarm.setWithPlace(true);
      expect(await store.setting(Alarm.onlyAlarmKey), isNull, reason: 'Android allowed it already');
      await alarm.setWithPlace(false);
      place = FakePlace(allows: false);
      alarm.place = place;
      place.allowsWhenAsked = true;
      await alarm.setWithPlace(true);
      expect(alarm.withPlace, isTrue);
      await alarm.setWithPlace(false);
      expect(await store.setting(Alarm.onlyAlarmKey), '1', reason: 'the permission stays when the switch goes off');
    });

    testWidgets('allowed only roughly, or later in the phone\'s settings, is for the alarm only too', (tester) async {
      await open(tester, on: false, allows: false);
      await alarm.setWithPlace(true);
      expect(alarm.refused, isTrue, reason: 'a rough place is a no here, and Android gives it to the app all the same');
      expect(await store.setting(Alarm.onlyAlarmKey), '1');
    });

    testWidgets('was already old when the phone gave it: its age counts in the two minutes', (tester) async {
      await open(tester);
      final gone = radio;
      radio = null;
      place.age = const Duration(seconds: 55);
      await send(tester);
      place.arrive(here);
      place.here = null;
      await next(tester, const Duration(seconds: 70)); // 125 s after the phone was there
      radio = gone;
      await next(tester, Alarm.again);
      expect(console.lines, ['sos']);
      await finish(tester);
    });

    testWidgets('is looked for all the while an alarm is tried', (tester) async {
      await open(tester);
      final gone = radio;
      radio = null;
      await send(tester);
      for (var m = 0; m < 4; m++) {
        await next(tester, const Duration(minutes: 1));
      }
      expect(place.searching, isTrue, reason: 'the first search ended long ago');
      place.arrive(here);
      radio = gone;
      await next(tester, Alarm.again);
      expect(console.lines, [line]);
      await finish(tester);
    });

    testWidgets('that went without an answer is not sent every minute', (tester) async {
      await open(tester);
      await send(tester);
      place.here = here;
      console.silent = true;
      await next(tester, Alarm.rest);
      console.silent = false;
      console.instead[line] = tooSoon;
      await noAnswer(tester);
      await finish(tester);
      expect(console.lines, ['sos', line, line]);
      expect(alarm.follow, AlarmFollow.sent);
    });
  });

  group('an alarm that did not go out', () {
    testWidgets('because one just went, that this app knows nothing of, says so; the place follows that one', (tester) async {
      await open(tester);
      console.instead['sos'] = tooSoon;
      alarm.prepare();
      expect(await outcome(tester, alarm.send), AlarmState.tooSoon);
      expect([alarm.follow, alarm.out], [AlarmFollow.looking, true], reason: 'one is out, and can be cleared');
      place.here = here;
      await finish(tester);
      expect(console.lines, ['sos', line]);
    });

    testWidgets('goes as soon as the radio is back, with the place found meanwhile', (tester) async {
      await open(tester);
      final gone = radio;
      radio = null;
      alarm.prepare();
      expect(await outcome(tester, alarm.send), AlarmState.waiting);
      expect([alarm.waiting, alarm.out], [true, false]);
      place.arrive(here);
      await tester.pump(const Duration(seconds: 30));
      expect(console.lines, isEmpty);
      radio = gone;
      await tester.pump(Alarm.again);
      await settle(tester);
      expect(console.lines, [line]);
      expect([alarm.state, alarm.out], [AlarmState.sentPlace, true]);
      await finish(tester);
      expect(console.lines, [line]);
    });

    testWidgets('and has no place when the radio is back goes without, and the place follows', (tester) async {
      await open(tester);
      final gone = radio;
      radio = null;
      await send(tester);
      radio = gone;
      await tester.pump(Alarm.again);
      await settle(tester);
      expect([alarm.state, alarm.follow], [AlarmState.sent, AlarmFollow.looking]);
      place.here = here;
      await tester.pump(Alarm.rest);
      await settle(tester);
      expect(console.lines, ['sos', line]);
      await finish(tester);
    });

    testWidgets('since the answer was lost is said to be unsure, and "too soon" then means it went', (tester) async {
      await open(tester, on: false);
      console.silent = true;
      unawaited(alarm.send());
      await settle(tester);
      await tester.pump(const Duration(seconds: 30));
      await settle(tester);
      expect([alarm.state, alarm.out], [AlarmState.waitingUnsure, true]);
      console.silent = false;
      console.instead['sos'] = tooSoon;
      await tester.pump(Alarm.again);
      await settle(tester);
      expect([alarm.state, alarm.out], [AlarmState.sent, true]);
      await finish(tester);
    });

    testWidgets('is given up after ten minutes, and that is said', (tester) async {
      await open(tester, on: false);
      final gone = radio;
      radio = null;
      await send(tester);
      await finish(tester);
      expect([alarm.state, alarm.waiting], [AlarmState.gaveUp, false]);
      expect(gone, isNotNull);
    });

    testWidgets('can be stopped, and does not go when the radio is back', (tester) async {
      await open(tester, at: here);
      final gone = radio;
      radio = null;
      await send(tester);
      alarm.cancel();
      expect(alarm.state, AlarmState.none);
      radio = gone;
      await finish(tester);
      expect(console.lines, isEmpty);
      alarm.cancel();
      expect(alarm.state, AlarmState.none, reason: 'nothing to stop');
    });

    testWidgets('is not sent after an all-clear', (tester) async {
      await open(tester, on: false);
      console.instead['sos'] = 'Error, not sent';
      await send(tester);
      expect(await outcome(tester, alarm.allClear), AlarmState.cleared);
      console.instead.clear();
      await finish(tester);
      expect(console.lines, ['sos', 'sos clear']);
    });
  });

  /// An alarm that is being tried again, stopped while the radio has it and has not answered.
  Future<void> stopped(WidgetTester tester) async {
    await open(tester, on: false);
    console.instead['sos'] = 'Error, not sent';
    await send(tester);
    console.silent = true;
    await tester.pump(Alarm.again);
    await settle(tester);
    expect(console.lines, ['sos', 'sos']);
    alarm.cancel();
    expect(alarm.state, AlarmState.sending, reason: 'the radio has it, so it can still go');
  }

  group('the notification of an alarm that was given up', () {
    late FakeNotifier notifier;

    Future<void> watched(WidgetTester tester) async {
      notifier = FakeNotifier();
      final notice = AlarmGivenUp(alarm, notifier);
      addTearDown(notice.dispose);
    }

    /// Sent with the radio away, and nothing seen of it until the ten minutes are over.
    Future<LouSettings?> sentAway(WidgetTester tester) async {
      await open(tester, on: false);
      await watched(tester);
      final there = radio;
      radio = null;
      await send(tester);
      await next(tester, const Duration(minutes: 9));
      expect(notifier.said('alarm given up:'), isEmpty, reason: 'it is still tried');
      notifier.calls.clear();
      await next(tester, const Duration(minutes: 2));
      expect(alarm.state, AlarmState.gaveUp);
      return there;
    }

    testWidgets('comes once', (tester) async {
      final sent = phoneNow(tester);
      await sentAway(tester);
      final use24Hour = tester.platformDispatcher.alwaysUse24HourFormat;
      expect(notifier.calls, [
        'alarm given up: Your alarm may not have gone out | '
            'The alarm is from ${strings.nameDay(sent, sent)}, ${strings.clock(sent, use24Hour: use24Hour)}. '
            'Stafett has stopped trying. Check that the radio is connected, then send it again.',
      ]);
      await alarm.read(); // changes nothing
      await finish(tester);
      expect(notifier.calls, hasLength(1), reason: 'the alarm is still given up, so it stays');
    });

    testWidgets('goes when a new alarm is sent', (tester) async {
      radio = await sentAway(tester);
      await send(tester);
      expect([notifier.alarmGivenUp, notifier.calls.last], [null, 'alarm given up cleared']);
      await finish(tester);
      expect(notifier.said('alarm given up cleared'), hasLength(1));
    });

    testWidgets('left from before Android ended the app goes too, once, when a new alarm is sent', (tester) async {
      await open(tester, on: false);
      await watched(tester);
      await send(tester);
      await finish(tester);
      expect(notifier.calls, ['alarm given up cleared']);
    });

    testWidgets('does not come for one the person stopped, also when the radio never answers', (tester) async {
      await stopped(tester);
      await watched(tester);
      await finish(tester);
      expect([alarm.state, notifier.said('alarm given up:')], [AlarmState.gaveUp, isEmpty]);
    });
  });

  group('the ten minutes', () {
    testWidgets('are not stretched by a clock that is set back', (tester) async {
      await open(tester, on: false);
      final there = radio;
      radio = null;
      await send(tester);
      await next(tester, const Duration(minutes: 1));
      shift = const Duration(hours: -1);
      for (var i = 0; i < 10; i++) {
        await next(tester, const Duration(minutes: 1));
      }
      expect(alarm.state, AlarmState.gaveUp);
      radio = there;
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('are over when the phone slept through them: its clock went on, its timers did not', (tester) async {
      await open(tester, on: false);
      final there = radio;
      radio = null;
      await send(tester);
      shift = const Duration(hours: 1);
      radio = there;
      await next(tester, Alarm.again);
      expect([alarm.state, console.lines], [AlarmState.gaveUp, isEmpty]);
      await finish(tester);
    });

    testWidgets('are the same for the place that follows', (tester) async {
      await open(tester);
      await send(tester);
      expect(alarm.follow, AlarmFollow.looking);
      shift = const Duration(hours: -1);
      for (var i = 0; i < 13; i++) {
        await next(tester, const Duration(minutes: 1));
      }
      expect(alarm.follow, AlarmFollow.notFound);
      await finish(tester);
    });

    testWidgets('are over also for a place that is found just after them', (tester) async {
      await open(tester);
      await send(tester);
      for (var i = 0; i < 121; i++) {
        await next(tester, const Duration(seconds: 5));
      }
      expect([place.searching, alarm.follow], [true, AlarmFollow.looking], reason: 'the last search began in time');
      place.arrive(here);
      await settle(tester);
      expect([alarm.follow, console.lines], [AlarmFollow.notFound, ['sos']]);
      await finish(tester);
    });
  });

  group('the late answer to another command is no answer:', () {
    testWidgets('an alarm\'s does not clear it', (tester) async {
      await open(tester, on: false);
      await send(tester);
      console.silent = true;
      unawaited(alarm.allClear());
      await settle(tester);
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'> sent: !SOS no GPS bat78%'.codeUnits]);
      await settle(tester);
      expect([alarm.state, alarm.out], [AlarmState.clearedUnsure, true]);
      console.silent = false;
      expect(await outcome(tester, alarm.allClear), AlarmState.cleared);
      await finish(tester);
    });

    testWidgets('an all-clear\'s does not say that an alarm went', (tester) async {
      await open(tester, on: false);
      console.instead['sos'] = '> sent: !ALLCLEAR bat78%';
      await send(tester);
      expect(alarm.state, AlarmState.waitingUnsure);
      console.instead.clear();
      await next(tester, Alarm.again);
      expect([alarm.state, console.lines], [AlarmState.sent, ['sos', 'sos']]);
      await finish(tester);
    });
  });

  group('what the radio answers late still counts:', () {
    testWidgets('an alarm stopped in that moment that goes all the same is said to be out', (tester) async {
      await stopped(tester);
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'> sent: !SOS no GPS bat78%'.codeUnits]);
      await settle(tester);
      expect([alarm.state, alarm.out], [AlarmState.sent, true], reason: 'there is something to clear');
      await finish(tester);
      expect(console.lines, ['sos', 'sos']);
    });

    testWidgets('one that is never answered may be out', (tester) async {
      await stopped(tester);
      await noAnswer(tester);
      expect([alarm.state, alarm.out], [AlarmState.gaveUp, true]);
      await finish(tester);
      expect(console.lines, ['sos', 'sos']);
    });

    testWidgets('one the radio refuses is not', (tester) async {
      await stopped(tester);
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'Error, not sent'.codeUnits]);
      await settle(tester);
      expect([alarm.state, alarm.out], [AlarmState.none, false]);
      await finish(tester);
    });

    testWidgets('a new hold just after the stop is a new alarm', (tester) async {
      await stopped(tester);
      unawaited(alarm.send());
      await settle(tester);
      console.silent = false;
      console.instead.clear();
      await noAnswer(tester);
      expect(console.lines, ['sos', 'sos', 'sos']);
      expect([alarm.state, alarm.out], [AlarmState.sent, true]);
      await finish(tester);
    });

    testWidgets('a hold while an alarm is tried again takes over from it', (tester) async {
      await open(tester, on: false);
      console.instead['sos'] = 'Error, not sent';
      await send(tester);
      console.instead.clear();
      await send(tester);
      expect(alarm.state, AlarmState.sent);
      await finish(tester);
      expect(console.lines, ['sos', 'sos']);
      expect(alarm.state, AlarmState.sent);
    });

    testWidgets('an all-clear without an answer may be out: nothing follows it, and it can be sent again', (tester) async {
      await open(tester);
      await send(tester);
      console.silent = true;
      unawaited(alarm.allClear());
      await noAnswer(tester);
      expect([alarm.state, alarm.out, alarm.follow], [AlarmState.clearedUnsure, true, AlarmFollow.none]);
      console.silent = false;
      place.here = here;
      await finish(tester);
      expect(console.lines, ['sos', 'sos clear']);
    });

    testWidgets('an all-clear that a new alarm came after is still noted', (tester) async {
      await open(tester, on: false);
      await send(tester);
      console.silent = true;
      unawaited(alarm.allClear());
      await settle(tester);
      console.instead['sos'] = 'Error, not sent';
      unawaited(alarm.send());
      console.silent = false;
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'> sent: !ALLCLEAR bat78%'.codeUnits]);
      await settle(tester);
      expect([alarm.state, alarm.out], [AlarmState.waiting, false]);
      alarm.cancel();
      await finish(tester);
    });
  });

  group('the place of an alarm that is out', () {
    testWidgets('is still looked for after a short touch of the control', (tester) async {
      await open(tester);
      await send(tester);
      await next(tester, const Duration(seconds: 10));
      alarm.prepare();
      await next(tester, const Duration(seconds: 1));
      alarm.letGo();
      expect(place.searching, isTrue);
      place.arrive(here);
      place.here = null;
      await next(tester, const Duration(seconds: 50));
      await next(tester, Alarm.fresh);
      expect(console.lines, ['sos', line], reason: 'the place that came after the touch is used');
      await finish(tester);
    });

    testWidgets('is not put off by holds the radio refuses', (tester) async {
      await open(tester);
      await send(tester);
      console.instead['sos'] = tooSoon;
      place.here = null;
      await next(tester, const Duration(seconds: 30));
      await outcome(tester, alarm.send);
      await next(tester, const Duration(seconds: 25));
      await outcome(tester, alarm.send);
      place.arrive(here);
      await next(tester, const Duration(seconds: 6));
      expect(console.lines, ['sos', 'sos', 'sos', line], reason: 'one minute after the alarm that went');
      await finish(tester);
    });

    testWidgets('follows also when the answer was lost and a new hold is too soon', (tester) async {
      await open(tester);
      console.silent = true;
      unawaited(alarm.send());
      await next(tester, Alarm.glance);
      await next(tester, const Duration(seconds: 1)); // the radio's time to answer
      expect(alarm.state, AlarmState.waitingUnsure);
      console.silent = false;
      console.instead['sos'] = tooSoon;
      unawaited(alarm.send());
      await tester.pump(Alarm.glance);
      await next(tester, const Duration(seconds: 3));
      expect([alarm.state, alarm.follow], [AlarmState.tooSoon, AlarmFollow.looking]);
      place.here = here;
      await finish(tester);
      expect(console.lines, ['sos', 'sos', line]);
    });

    testWidgets('whose answer was lost with the radio is asked for again soon after, not sent twice', (tester) async {
      await open(tester);
      await send(tester);
      place.here = here;
      console.silent = true;
      await next(tester, Alarm.rest);
      expect(console.lines, ['sos', line]);
      final gone = radio;
      radio = null;
      await tester.pump(const Duration(seconds: 11));
      await settle(tester);
      for (var i = 0; i < 4; i++) {
        await next(tester, Alarm.again);
      }
      console.silent = false;
      console.instead[line] = tooSoon;
      radio = gone;
      await next(tester, Alarm.again);
      await next(tester, Alarm.again);
      expect([console.lines.length, alarm.follow], [3, AlarmFollow.sent]);
      await finish(tester);
      expect(console.lines, ['sos', line, line]);
    });

    testWidgets('follows a new alarm also when an earlier one had it, and the new one\'s answer was lost', (tester) async {
      await open(tester, at: here);
      expect(await send(tester), isTrue);
      place.here = null;
      await next(tester, const Duration(minutes: 5));
      console.silent = true;
      unawaited(alarm.send());
      await next(tester, Alarm.glance);
      await next(tester, const Duration(seconds: 1));
      expect(alarm.state, AlarmState.waitingUnsure);
      console.silent = false;
      console.instead['sos'] = tooSoon;
      await next(tester, Alarm.again);
      await next(tester, Alarm.again);
      expect([alarm.state, alarm.follow], [AlarmState.sent, AlarmFollow.looking]);
      place.here = (1, 2);
      await finish(tester);
      expect(console.lines.last, 'sos 1.00000,2.00000');
    });

    testWidgets('that comes due while the radio is away goes within seconds of its return', (tester) async {
      await open(tester);
      await send(tester);
      place.here = here;
      final gone = radio;
      radio = null;
      await next(tester, Alarm.rest);
      expect(console.lines, ['sos']);
      radio = gone;
      await next(tester, Alarm.again);
      expect(console.lines, ['sos', line]);
      await finish(tester);
    });

    testWidgets('follows a new alarm at once after one that had it: a restarted radio has no minute to keep', (tester) async {
      await open(tester, at: here);
      await send(tester);
      place.here = null;
      await next(tester, Alarm.keep); // the place is too old by then, and the first alarm long gone
      place.here = here;
      await send(tester);
      place.here = null;
      await next(tester, const Duration(seconds: 20));
      await alarm.setWithPlace(false); // forgets the place that was found
      await alarm.setWithPlace(true);
      expect(await send(tester), isFalse);
      expect(alarm.follow, AlarmFollow.looking);
      place.here = here;
      await finish(tester);
      expect(console.lines, [line, line, 'sos', line]);
    });

    testWidgets('does not follow one that had it when a new hold is too soon', (tester) async {
      await open(tester, at: here);
      await send(tester);
      place.here = null;
      console.instead['sos'] = tooSoon;
      await next(tester, const Duration(seconds: 20));
      expect(await outcome(tester, alarm.send), AlarmState.tooSoon);
      expect([alarm.follow, place.searching], [AlarmFollow.none, false]);
      await finish(tester);
      expect(console.lines, [line, 'sos']);
    });

    testWidgets('that went while an all-clear waited does not go once more when the all-clear is refused', (tester) async {
      await open(tester);
      await send(tester);
      place.here = here;
      console.silent = true;
      await next(tester, Alarm.rest);
      unawaited(alarm.allClear());
      console.silent = false;
      console.instead['sos clear'] = 'Error, not sent';
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'> sent: !SOS bat78%'.codeUnits]);
      await settle(tester);
      expect([alarm.state, alarm.follow, alarm.out], [AlarmState.notCleared, AlarmFollow.none, true]);
      await finish(tester);
      expect(console.lines, ['sos', line, 'sos clear']);
    });
  });

  group('"less than a minute ago"', () {
    testWidgets('after an all-clear is about the alarm before it: the new one is tried until it goes', (tester) async {
      await open(tester, on: false);
      await send(tester);
      await outcome(tester, alarm.allClear);
      console.instead['sos'] = tooSoon;
      expect(await outcome(tester, alarm.send), AlarmState.waiting);
      await next(tester, Alarm.again);
      expect([alarm.state, alarm.out], [AlarmState.waiting, false], reason: 'nobody was told of this one');
      console.instead.clear();
      await next(tester, Alarm.again);
      expect([alarm.state, alarm.out], [AlarmState.sent, true]);
      await finish(tester);
    });

    testWidgets('more than a minute after it is about an alarm that is out', (tester) async {
      await open(tester, on: false);
      await send(tester);
      await outcome(tester, alarm.allClear);
      await next(tester, Alarm.rest);
      console.instead['sos'] = tooSoon;
      expect(await outcome(tester, alarm.send), AlarmState.tooSoon);
      await finish(tester);
    });
  });

  group('a radio that goes', () {
    testWidgets('in the middle of an alarm stops nothing: it is tried again', (tester) async {
      await open(tester, on: false);
      console.broken = true;
      expect(await outcome(tester, alarm.send), AlarmState.waitingUnsure);
      await next(tester, Alarm.again);
      expect(console.lines, ['sos', 'sos'], reason: 'the second error did not end it either');
      console.broken = false;
      await next(tester, Alarm.again);
      expect(alarm.state, AlarmState.sent);
      await finish(tester);
    });

    testWidgets('in the middle of an all-clear leaves it to be sent again', (tester) async {
      await open(tester, on: false);
      await send(tester);
      console.broken = true;
      expect(await outcome(tester, alarm.allClear), AlarmState.clearedUnsure);
      console.broken = false;
      expect(await outcome(tester, alarm.allClear), AlarmState.cleared);
      await finish(tester);
    });

    testWidgets('and is known to be away was given nothing: the alarm has not gone out', (tester) async {
      await open(tester, on: false);
      (radio!.session.link as ScriptedLink).drop();
      expect(await outcome(tester, alarm.send), AlarmState.waiting);
      expect([alarm.out, console.lines], [false, isEmpty]);
      expect(await outcome(tester, alarm.allClear), AlarmState.notCleared);
      await finish(tester);
    });
  });

  group('Android ends the app, and it is started again', () {
    /// A new alarm over the same store and radio, as the next start makes it. The old one is
    /// gone without a word, as when the process is killed.
    Future<void> startAgain(WidgetTester tester, {Duration after = Duration.zero, bool radioThere = true}) async {
      final gone = radio;
      radio = null; // what the old one still does reaches no radio
      final old = alarm;
      store = await tester.runAsync(() async {
        final next = SometimesFull();
        for (final key in [Alarm.placeKey, Alarm.noteKey]) {
          await next.putSetting(key, await store.setting(key));
        }
        return next;
      }) as SometimesFull;
      alarm = Alarm(store, place: place, radio: () => radio, now: () => phoneNow(tester));
      unawaited(old.dispose());
      await tester.pump(after);
      if (radioThere) radio = gone;
      await alarm.read();
      await settle(tester);
    }

    testWidgets('nothing was sent: nothing is said and nothing goes', (tester) async {
      await open(tester);
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.none, false]);
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('an alarm that went is still out, and can be cleared for good', (tester) async {
      await open(tester);
      await send(tester);
      await startAgain(tester, after: const Duration(hours: 3));
      expect([alarm.state, alarm.out], [AlarmState.sent, true]);
      expect(await outcome(tester, alarm.allClear), AlarmState.cleared);
      await finish(tester);
      expect(console.lines, ['sos', 'sos clear'], reason: 'the alarm is not sent again');
    });

    testWidgets('after an all-clear nothing is left of the alarm', (tester) async {
      await open(tester);
      await send(tester);
      await outcome(tester, alarm.allClear);
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.none, false]);
      await finish(tester);
    });

    testWidgets('one that is being tried is tried on, but not longer than its ten minutes', (tester) async {
      await open(tester);
      final there = radio;
      radio = null;
      await send(tester);
      await next(tester, const Duration(minutes: 1));
      await startAgain(tester, after: const Duration(minutes: 4));
      expect([alarm.state, alarm.out], [AlarmState.waiting, false]);
      await next(tester, const Duration(minutes: 4));
      expect(alarm.state, AlarmState.waiting);
      radio = there;
      await next(tester, Alarm.again);
      expect([alarm.state, console.lines], [AlarmState.sent, ['sos']]);
      await finish(tester);
    });

    testWidgets('and gives up ten minutes after the alarm was asked for, not after the start', (tester) async {
      await open(tester);
      radio = null;
      await send(tester);
      await startAgain(tester, after: const Duration(minutes: 8));
      expect(alarm.state, AlarmState.waiting);
      for (var i = 0; i < 26; i++) {
        await next(tester, Alarm.again);
      }
      expect(alarm.state, AlarmState.gaveUp);
      await finish(tester);
    });

    testWidgets('one that was asked for longer ago is only said, and never goes by itself', (tester) async {
      await open(tester);
      final there = radio;
      radio = null;
      await send(tester);
      await startAgain(tester, after: Alarm.limit);
      radio = there;
      expect([alarm.state, alarm.out], [AlarmState.gaveUp, false]);
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('one stopped by the person is not taken up', (tester) async {
      await open(tester);
      final there = radio;
      radio = null;
      await send(tester);
      alarm.cancel();
      await settle(tester);
      await startAgain(tester);
      radio = there;
      expect(alarm.state, AlarmState.none);
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('one without an answer may be out: that is said, and "too soon" then means it went', (tester) async {
      await open(tester);
      console.silent = true;
      unawaited(alarm.send());
      await next(tester, Alarm.glance);
      await next(tester, const Duration(seconds: 1));
      expect(alarm.state, AlarmState.waitingUnsure);
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.waitingUnsure, true]);
      console.silent = false;
      console.instead['sos'] = tooSoon;
      await next(tester, Alarm.again);
      await next(tester, const Duration(seconds: 1)); // the radio's quiet after the lost answer
      expect(alarm.state, AlarmState.sent);
      await finish(tester);
    });

    testWidgets('one that may be out and was stopped is not said to have gone', (tester) async {
      await open(tester);
      console.silent = true;
      unawaited(alarm.send());
      await next(tester, Alarm.glance);
      await next(tester, const Duration(seconds: 1));
      alarm.cancel();
      await settle(tester);
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.gaveUp, true]);
      await finish(tester);
    });

    testWidgets('one stopped while the radio was asked once more is not taken up either', (tester) async {
      await stopped(tester);
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.gaveUp, true]);
      await finish(tester);
    });

    testWidgets('while the radio had it and had not answered: it may be out, and is tried again', (tester) async {
      await open(tester);
      console.silent = true;
      unawaited(alarm.send());
      await next(tester, Alarm.glance);
      expect(console.lines, ['sos']);
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.waitingUnsure, true]);
      console.silent = false;
      await next(tester, Alarm.again);
      await next(tester, const Duration(seconds: 1)); // the radio's quiet after the lost answer
      expect(alarm.state, AlarmState.sent);
      await finish(tester);
    });

    testWidgets('one the radio said no to is not out', (tester) async {
      await open(tester);
      console.instead['sos'] = 'Error, not sent';
      await send(tester);
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.waiting, false]);
      await finish(tester);
    });

    testWidgets('just after an all-clear, "too soon" is still about the alarm before it', (tester) async {
      await open(tester);
      await send(tester);
      await outcome(tester, alarm.allClear);
      console.instead['sos'] = tooSoon;
      await send(tester);
      expect(alarm.state, AlarmState.waiting);
      await startAgain(tester, after: const Duration(seconds: 5));
      await next(tester, Alarm.again);
      expect(alarm.state, AlarmState.waiting);
      console.instead.clear();
      await next(tester, Alarm.again);
      expect(alarm.state, AlarmState.sent);
      await finish(tester);
    });

    testWidgets('what the app knows is one note, so it cannot end between two', (tester) async {
      await open(tester);
      final asked = tester.binding.clock.now().millisecondsSinceEpoch;
      console.silent = true;
      unawaited(alarm.send());
      await next(tester, Alarm.glance);
      expect(await store.setting(Alarm.noteKey), 'try=$asked maybe');
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'> sent: !SOS bat78%'.codeUnits]);
      await settle(tester);
      expect(await store.setting(Alarm.noteKey), 'out');
      console.silent = false;
      final cleared = tester.binding.clock.now().millisecondsSinceEpoch;
      await outcome(tester, alarm.allClear);
      expect(await store.setting(Alarm.noteKey), 'cleared=$cleared');
      await finish(tester);
    });

    testWidgets('no note ever says that an alarm that went is still to be tried', (tester) async {
      await open(tester);
      await send(tester);
      expect(store.notes, hasLength(greaterThan(1)));
      expect(store.notes.last, 'out');
      expect(store.notes.where((note) => note.contains('try=') && note.contains('out')), isEmpty);
      await finish(tester);
    });

    testWidgets('a late yes to a stopped alarm is no answer for the new one', (tester) async {
      await stopped(tester);
      unawaited(alarm.send());
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'> sent: !SOS no GPS bat78%'.codeUnits]);
      await settle(tester);
      expect(await store.setting(Alarm.noteKey), matches(RegExp(r'^try=\d+ maybe$')));
      await finish(tester);
    });

    testWidgets('an all-clear answered after a new alarm was asked for is known too', (tester) async {
      await open(tester, on: false);
      await send(tester);
      console.silent = true;
      unawaited(alarm.allClear());
      await settle(tester);
      expect(console.lines, ['sos', 'sos clear']);
      unawaited(alarm.send());
      await settle(tester);
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'> sent: !ALLCLEAR bat78%'.codeUnits]);
      await settle(tester);
      expect(console.lines, ['sos', 'sos clear', 'sos']);
      await startAgain(tester);
      console
        ..silent = false
        ..instead['sos'] = tooSoon;
      await next(tester, Alarm.again);
      await next(tester, const Duration(seconds: 1)); // the radio's quiet after the lost answer
      expect(alarm.state, isNot(AlarmState.sent), reason: 'the radio speaks of the alarm before the all-clear');
      await finish(tester);
    });

    testWidgets('an alarm that went still did when nobody answers for its place', (tester) async {
      await open(tester);
      await send(tester);
      expect(alarm.state, AlarmState.sent);
      place.here = here;
      console.silent = true;
      await next(tester, Alarm.rest);
      await next(tester, const Duration(seconds: 1));
      expect(console.lines.length, 2, reason: 'the place was given to the radio');
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.sent, true]);
      await finish(tester);
    });

    testWidgets('an alarm asked for after one that went is tried on, also when it was the first that was sure', (tester) async {
      await open(tester);
      await send(tester);
      await next(tester, const Duration(minutes: 5));
      final there = radio;
      radio = null;
      await send(tester);
      await startAgain(tester);
      radio = there;
      expect(alarm.state, AlarmState.waitingUnsure);
      await next(tester, Alarm.again);
      expect(console.lines, ['sos', 'sos']);
      await finish(tester);
    });

    testWidgets('one that was given up is not said to have gone because one before it did', (tester) async {
      await open(tester);
      await send(tester);
      await next(tester, const Duration(minutes: 5));
      radio = null;
      await send(tester);
      alarm.cancel();
      await settle(tester);
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.gaveUp, true]);
      await finish(tester);
    });

    for (final (how, act) in [
      ('stopped while the radio was away', () async => alarm.cancel()),
      ('followed by an all-clear that did not go', () => alarm.allClear()),
    ]) {
      testWidgets('nor when it was $how', (tester) async {
        await open(tester, on: false);
        await send(tester);
        await next(tester, const Duration(minutes: 5));
        radio = null;
        await send(tester);
        await outcome(tester, act);
        await startAgain(tester);
        expect([alarm.state, alarm.out], [AlarmState.gaveUp, true]);
        await finish(tester);
      });
    }

    testWidgets('a store that failed when the alarm was stopped is told again', (tester) async {
      await open(tester, on: false);
      final there = radio;
      radio = null;
      await send(tester);
      store.failing = true;
      alarm.cancel();
      await settle(tester);
      expect(await store.setting(Alarm.noteKey), startsWith('try='));
      await next(tester, Alarm.again);
      store.failing = false;
      await next(tester, Alarm.again);
      await startAgain(tester);
      radio = there;
      expect(alarm.state, AlarmState.none);
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('but not with an old note once there is a newer one', (tester) async {
      await open(tester, on: false);
      store.failing = true;
      radio = null;
      await send(tester);
      store.failing = false;
      alarm.cancel();
      await settle(tester);
      await next(tester, Alarm.again);
      expect(await store.setting(Alarm.noteKey), isEmpty);
      await finish(tester);
    });

    testWidgets('the store that fails holds no alarm up', (tester) async {
      await open(tester);
      store.failing = true;
      await send(tester);
      expect(alarm.state, AlarmState.sent);
      await outcome(tester, alarm.allClear);
      expect(console.lines, ['sos', 'sos clear']);
      store.failing = false;
      await finish(tester);
    });

    testWidgets('a clock set back meanwhile, or a note nobody can read, sends nothing', (tester) async {
      await open(tester);
      await store.putSetting(Alarm.noteKey, 'try=${tester.binding.clock.now().add(const Duration(hours: 1)).millisecondsSinceEpoch}');
      await startAgain(tester);
      expect(alarm.state, AlarmState.gaveUp);
      await finish(tester);
      await open(tester);
      await store.putSetting(Alarm.noteKey, 'try=x cleared= ?');
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.none, false]);
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    /// An alarm that is tried for its ten minutes with no radio there.
    Future<LouSettings?> neverWent(WidgetTester tester) async {
      await open(tester, on: false);
      final there = radio;
      radio = null;
      await send(tester);
      for (var i = 0; i < 11; i++) {
        await next(tester, const Duration(minutes: 1));
      }
      expect([alarm.state, alarm.out], [AlarmState.gaveUp, false]);
      return there;
    }

    testWidgets('one that never went is said at each start for a day, and never goes by itself', (tester) async {
      radio = await neverWent(tester);
      final there = radio;
      for (final after in const [Duration(hours: 1), Duration(hours: 22)]) {
        await startAgain(tester, after: after);
        radio = there;
        expect([alarm.state, alarm.out], [AlarmState.gaveUp, false], reason: 'after $after');
      }
      await startAgain(tester, after: const Duration(hours: 1));
      expect(alarm.state, AlarmState.none, reason: 'a day has passed');
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('one found too old at a start is notified there, and still said at the start after it', (tester) async {
      await open(tester, on: false);
      radio = null;
      await send(tester);
      final notifier = FakeNotifier();
      Future<void> told(int times) async {
        final notice = AlarmGivenUp(alarm, notifier);
        await settle(tester);
        expect(notifier.said('alarm given up:'), hasLength(times));
        unawaited(notice.dispose());
      }

      final sent = phoneNow(tester);
      await startAgain(tester, after: const Duration(days: 2));
      expect(alarm.state, AlarmState.gaveUp);
      await told(1);
      final day = strings.nameDay(sent, phoneNow(tester));
      expect(day, isNot(strings.nameDay(phoneNow(tester), phoneNow(tester))));
      expect(notifier.alarmGivenUp!.text, startsWith('The alarm is from $day, '));
      await startAgain(tester);
      expect(alarm.state, AlarmState.gaveUp);
      await told(1);
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('a new alarm that goes is all that is known after one that never went', (tester) async {
      radio = await neverWent(tester);
      await send(tester);
      expect(await store.setting(Alarm.noteKey), 'out');
      await startAgain(tester);
      expect([alarm.state, alarm.out], [AlarmState.sent, true]);
      await finish(tester);
    });

    testWidgets('while the all-clear was on its way: "too soon" for a new alarm is not taken for its going', (tester) async {
      await open(tester, on: false);
      await send(tester);
      console.silent = true;
      unawaited(alarm.allClear());
      await settle(tester);
      expect(await store.setting(Alarm.noteKey), startsWith('out cleared='));
      await startAgain(tester, radioThere: false);
      expect([alarm.state, alarm.out], [AlarmState.sent, true], reason: 'nobody knows that it was cleared');
      await tester.runAsync(() async => (console, radio) = await settings());
      console.lines.clear();
      console.instead['sos'] = tooSoon;
      await send(tester);
      expect(alarm.state, AlarmState.waiting);
      console.instead.clear();
      await next(tester, Alarm.again);
      expect([alarm.state, console.lines], [AlarmState.sent, ['sos', 'sos']]);
      await finish(tester);
    });

    testWidgets('an all-clear the radio refused is not noted as one', (tester) async {
      await open(tester, on: false);
      await send(tester);
      console.instead['sos clear'] = 'Error, not sent';
      expect(await outcome(tester, alarm.allClear), AlarmState.notCleared);
      expect(await store.setting(Alarm.noteKey), 'out');
      await finish(tester);
    });

    testWidgets('a refused all-clear takes nothing from the one after it', (tester) async {
      await open(tester, on: false);
      await send(tester);
      console.silent = true;
      unawaited(alarm.allClear());
      await settle(tester);
      unawaited(alarm.send());
      await settle(tester);
      unawaited(alarm.allClear());
      await settle(tester);
      (radio!.session.link as ScriptedLink).fromRadio([29, ...'Error, not sent'.codeUnits]);
      await settle(tester);
      expect(await store.setting(Alarm.noteKey), contains('cleared='), reason: 'the second is still on its way');
      await noAnswer(tester);
      await finish(tester);
    });

    testWidgets('one that never went is not said for ever when the clock was set back', (tester) async {
      await open(tester, on: false);
      for (final (days, state) in [(-300, AlarmState.none), (0, AlarmState.gaveUp), (300, AlarmState.gaveUp)]) {
        final at = phoneNow(tester).add(Duration(days: days, minutes: 5)).millisecondsSinceEpoch;
        await store.putSetting(Alarm.noteKey, 'lost=$at');
        await startAgain(tester);
        expect(alarm.state, state, reason: '$days days');
      }
      // The last one, from a clock 300 days ahead, is said for a day like any other.
      await startAgain(tester, after: const Duration(hours: 23));
      expect(alarm.state, AlarmState.gaveUp);
      await startAgain(tester, after: const Duration(hours: 2));
      expect(alarm.state, AlarmState.none);
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('a clock corrected a little backwards does not end the tries', (tester) async {
      await open(tester, on: false);
      final there = radio;
      radio = null;
      await send(tester);
      shift = const Duration(seconds: -30);
      await startAgain(tester, radioThere: false);
      expect(alarm.state, AlarmState.waiting);
      radio = there;
      await next(tester, Alarm.again);
      expect([alarm.state, console.lines], [AlarmState.sent, ['sos']]);
      await finish(tester);
    });

    testWidgets('a clock set back while it was tried gives it no more than its ten minutes', (tester) async {
      await open(tester, on: false);
      final there = radio;
      radio = null;
      await send(tester);
      for (var i = 0; i < 48; i++) {
        await next(tester, Alarm.again); // four minutes
      }
      shift = const Duration(minutes: -6);
      await next(tester, Alarm.again);
      await startAgain(tester, after: const Duration(minutes: 5), radioThere: false);
      expect(alarm.state, AlarmState.waiting, reason: 'nine minutes');
      await next(tester, const Duration(minutes: 2));
      expect(alarm.state, AlarmState.gaveUp);
      radio = there;
      await finish(tester);
      expect(console.lines, isEmpty);
    });

    testWidgets('nor does one set back during its first try', (tester) async {
      await open(tester, on: false);
      console.silent = true;
      unawaited(alarm.send());
      await next(tester, Alarm.glance);
      shift = const Duration(minutes: -6);
      await noAnswer(tester);
      expect(alarm.state, AlarmState.waitingUnsure);
      await startAgain(tester, after: const Duration(minutes: 9), radioThere: false);
      await next(tester, const Duration(minutes: 2));
      expect(alarm.state, AlarmState.gaveUp);
      await finish(tester);
    });

    testWidgets('one from a clock that was days ahead is said without a time', (tester) async {
      await open(tester, on: false);
      await store.putSetting(Alarm.noteKey, 'try=${phoneNow(tester).add(const Duration(days: 3)).millisecondsSinceEpoch}');
      await startAgain(tester);
      expect(alarm.state, AlarmState.gaveUp);
      expect(alarm.givenUpFrom, isNull);
      final notifier = FakeNotifier();
      final notice = AlarmGivenUp(alarm, notifier);
      addTearDown(notice.dispose);
      expect(notifier.alarmGivenUp!.text, startsWith('Stafett has stopped trying.'));
      await finish(tester);
    });

    testWidgets('one given up because the clock jumped days ahead is said at the next start', (tester) async {
      await open(tester, on: false);
      radio = null;
      await send(tester);
      shift = const Duration(days: 2);
      await next(tester, Alarm.again);
      expect(alarm.state, AlarmState.gaveUp);
      await startAgain(tester);
      expect(alarm.state, AlarmState.gaveUp);
      await finish(tester);
    });

    testWidgets('an all-clear from a clock that was ahead is not "just now" for ever', (tester) async {
      await open(tester, on: false);
      final ahead = phoneNow(tester).add(const Duration(days: 3)).millisecondsSinceEpoch;
      await store.putSetting(Alarm.noteKey, 'cleared=$ahead');
      await startAgain(tester);
      await next(tester, const Duration(minutes: 2));
      console.instead['sos'] = tooSoon;
      await send(tester);
      expect([alarm.state, alarm.out], [AlarmState.tooSoon, true]);
      await finish(tester);
    });

    testWidgets('a second reading of the switch changes nothing about the alarm', (tester) async {
      await open(tester);
      await send(tester);
      await outcome(tester, alarm.allClear);
      await store.putSetting(Alarm.noteKey, 'out');
      await alarm.read();
      expect([alarm.state, alarm.out], [AlarmState.cleared, false]);
      await finish(tester);
    });
  });

  testWidgets('a second hold while the first is being sent sends nothing more', (tester) async {
    await open(tester);
    unawaited(alarm.send());
    await send(tester);
    expect(console.lines, ['sos']);
    await finish(tester);
  });

  testWidgets('a second hold while the radio has not answered the first sends nothing more', (tester) async {
    await open(tester);
    console.silent = true;
    unawaited(alarm.send());
    await next(tester, Alarm.glance);
    expect(alarm.state, AlarmState.sending);
    unawaited(alarm.send());
    console.silent = false;
    (radio!.session.link as ScriptedLink).fromRadio([29, ...'> sent: !SOS bat78%'.codeUnits]);
    await settle(tester);
    await next(tester, Alarm.glance);
    expect(alarm.state, AlarmState.sent);
    await finish(tester);
    expect(console.lines, ['sos']);
  });

  testWidgets('a place that comes while the all-clear is on its way does not line up behind it', (tester) async {
    await open(tester);
    await send(tester);
    await tester.pump(Alarm.rest);
    await settle(tester);
    place.late = true;
    unawaited(alarm.allClear());
    place.arrive(here);
    await finish(tester);
    expect(console.lines, ['sos', 'sos clear']);
  });

  testWidgets('with no radio the all-clear says that it did not go', (tester) async {
    await open(tester, on: false);
    radio = null;
    expect(await outcome(tester, alarm.allClear), AlarmState.notCleared);
  });
}
