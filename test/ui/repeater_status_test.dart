import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/repeater_control.dart';
import 'package:stafett/src/ui/screens/repeater_owner.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import '../app/fake_repeater.dart';
import 'my_radio_service_test.dart' show changed, text;
import 'repeater_card_test.dart';
import 'support.dart';

Future<CardRig> openOwner(WidgetTester tester, {double textScale = 1, ThemeMode mode = ThemeMode.light, void Function(CardRig card)? before}) async {
  final card = await openCard(tester, mode: mode, textScale: textScale, remembered: 'hemligt');
  before?.call(card);
  await tapLogIn(tester);
  await changed(tester);
  // The owner's controls read their settings one line at a time, the clock last.
  for (var round = 0; round < 30 && !card.far.lines.contains('clock'); round++) {
    await changed(tester);
  }
  await changed(tester);
  return card;
}

Color? valueColour(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('status-Battery'))).style!.color;
Color? labelColour(WidgetTester tester) => tester.widget<Text>(find.text('Battery')).style!.color;

/// The owner's status and neighbours (NEWCOMER-APP-27, answer 4; mockups 06-08).
void main() {
  setUpAll(loadFonts);

  group('the words', () {
    test('spans: days and hours, hours and minutes, minutes; just now under a minute', () {
      expect(spanWords(const Duration(days: 6, hours: 3, minutes: 9)), '6 days 3 h');
      expect(spanWords(const Duration(days: 1)), '1 day 0 h');
      expect(spanWords(const Duration(hours: 1, minutes: 12)), '1 h 12 min');
      expect(spanWords(const Duration(minutes: 12)), '12 min');
      expect(agoWords(const Duration(seconds: 59)), 'just now');
      expect(agoWords(const Duration(hours: 7)), '7 h 0 min ago');
    });

    test('the age of the last answer: plain to 6 h, yellow over 6, red over 12', () {
      expect(answerAge(const Duration(hours: 6)), AnswerAge.fresh);
      expect(answerAge(const Duration(hours: 6, minutes: 1)), AnswerAge.old);
      expect(answerAge(const Duration(hours: 12)), AnswerAge.old);
      expect(answerAge(const Duration(hours: 12, minutes: 1)), AnswerAge.stale);
    });

    test('the rows, with airtime as a share of the time it ran', () {
      final rows = Map.fromEntries(statusRows(RepeaterStatus.parse(Uint8List.fromList(statsBytes()))).map((r) => MapEntry(r.$1, r.$2)));
      expect(rows['Battery'], '4.12 V');
      expect(rows['Running for'], '6 days 3 h');
      expect(rows['Airtime sent'], '1 h 12 min · 0.8 %');
      expect(rows['Airtime heard'], '9 h 40 min · 6.6 %');
      expect(rows['Noise floor'], '−112 dBm');
      expect(rows['Last heard signal'], '−98 dBm · SNR 6.25 dB');
      expect(rows['Errors'], '2');
    });
  });

  testWidgets('after the login: logged in as owner, the firmware, and the status read once', (tester) async {
    final card = await openOwner(tester);
    expect(text(tester, 'owner'), 'You are logged in as owner');
    expect(text(tester, 'owner-firmware'), 'Firmware lou-23-rc');
    expect(text(tester, 'status-Battery'), '4.12 V');
    expect(text(tester, 'status-read-at'), 'Read at 12:00, just now');
    expect(card.far.lines.first, 'ver');
    expect(valueColour(tester), isNot(labelColour(tester)));
    expect(find.text('Log in as owner'), findsNothing);
  });

  testWidgets('at twice the text size a value goes under its label, whole', (tester) async {
    await openOwner(tester, textScale: 2);
    final label = find.text('Airtime sent');
    await tester.ensureVisible(label);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(label).height, lessThan(80), reason: 'on one line');
    expect(tester.getRect(find.byKey(const Key('status-Airtime sent'))).top, greaterThanOrEqualTo(tester.getRect(label).bottom));
  });

  testWidgets('at twice the text size "Status" is whole, with "Refresh" under it', (tester) async {
    await openOwner(tester, textScale: 2);
    final heading = tester.getRect(find.text('Status'));
    expect(heading.height, lessThan(80), reason: 'on one line');
    expect(tester.getRect(find.byKey(const Key('status-refresh'))).top, greaterThanOrEqualTo(heading.bottom));
    expect(tester.getRect(find.byKey(const Key('status-refresh'))).left, heading.left, reason: 'under it, not beside it');
  });

  testWidgets('Refresh with no answer: "No answer", the last answer\'s time and age, its values muted', (tester) async {
    final card = await openOwner(tester);
    card.far.silent = true;
    await tester.tap(find.byKey(const Key('status-refresh')));
    await changed(tester);
    card.rig.timers.elapse(const Duration(seconds: 14));
    await changed(tester);
    expect(text(tester, 'status-no-answer'), 'No answer at 12:00.');
    expect(find.text('The last answer, from 12:00'), findsOneWidget);
    expect(find.byKey(const Key('status-age-fresh')), findsOneWidget);
    expect(find.byKey(const Key('status-read-at')), findsNothing, reason: 'nothing says the old values are fresh');
    expect(valueColour(tester), labelColour(tester), reason: 'muted, as the labels');
  });

  testWidgets('at twice the text size the neighbours\' heading has the whole width, "Refresh" under it', (tester) async {
    await openOwner(tester, textScale: 2);
    await tester.ensureVisible(find.byKey(const Key('neighbours')));
    await tester.tap(find.byKey(const Key('neighbours')));
    await changed(tester);
    final heading = tester.getRect(find.text('Repeaters SE-JKG-Ängsmark hears directly'));
    expect(tester.getRect(find.byKey(const Key('neighbours-refresh'))).top, greaterThanOrEqualTo(heading.bottom));
  });

  testWidgets('neighbours: names the radio knows, the start of a key it does not, strongest first', (tester) async {
    await openOwner(tester);
    await tester.ensureVisible(find.byKey(const Key('neighbours')));
    await tester.tap(find.byKey(const Key('neighbours')));
    await changed(tester);
    expect(find.text('Repeaters SE-JKG-Ängsmark hears directly'), findsOneWidget);
    final top = tester.getTopLeft(find.byKey(const Key('neighbour-05060708'))).dy;
    final mid = tester.getTopLeft(find.byKey(const Key('neighbour-03040506'))).dy;
    final low = tester.getTopLeft(find.byKey(const Key('neighbour-7d75335d'))).dy;
    expect(top < mid && mid < low, isTrue);
    expect(find.text('SE-JKP-LOUTEST'), findsOneWidget);
    expect(find.text('<7d75335d…>'), findsOneWidget);
    expect(find.text('11.25 dB'), findsOneWidget);
    expect(find.text('Heard 2 min ago'), findsOneWidget);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how the owner\'s status looks, ${mode.name}', (tester) async {
      await openOwner(tester, mode: mode);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_status_${mode.name}.png'));
    });
  }

  testWidgets('how no answer and the neighbours look', (tester) async {
    final card = await openOwner(tester);
    card.far.silent = true;
    await tester.tap(find.byKey(const Key('status-refresh')));
    await changed(tester);
    card.rig.timers.elapse(const Duration(seconds: 14));
    await changed(tester);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_status_no_answer_light.png'));
    card.far.silent = false;
    await tester.ensureVisible(find.byKey(const Key('neighbours')));
    await tester.tap(find.byKey(const Key('neighbours')));
    await changed(tester);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_neighbours_light.png'));
  });
}
