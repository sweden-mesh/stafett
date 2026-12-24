import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/delivery_mark.dart';

import 'support.dart' show loadFonts;

/// What is drawn and said for each state, written out here so that a change fails: in a chat
/// with one person, and in a group.
const person = {
  DeliveryState.sending: (Tick.clock, 'Sending'),
  DeliveryState.sent: (Tick.one, 'Sent'),
  DeliveryState.delivered: (Tick.two, 'Delivered'),
  // A message to one person is never "repeated": if the state came all the same, it got out.
  DeliveryState.repeated: (Tick.one, 'Sent'),
  DeliveryState.heardNearby: (Tick.one, 'Sent'),
  DeliveryState.notConfirmed: (Tick.unsure, 'May not have arrived'),
  DeliveryState.failed: (Tick.failed, 'Not sent'),
};
const inGroup = {
  DeliveryState.sending: (Tick.clock, 'Sending'),
  // Your radio sent it, and that says nothing a person can use: the clock stays.
  DeliveryState.sent: (Tick.clock, 'Sending'),
  DeliveryState.repeated: (Tick.one, 'Passed on'),
  DeliveryState.heardNearby: (Tick.one, 'Heard nearby'),
  // Nobody answers a group message: if the state came all the same, it is still one tick.
  DeliveryState.delivered: (Tick.one, 'Passed on'),
  DeliveryState.notConfirmed: (Tick.unsure, 'May not have arrived'),
  DeliveryState.failed: (Tick.failed, 'Not sent'),
};

/// Every state in a chat of either kind.
final cases = [
  for (final group in [false, true])
    for (final state in DeliveryState.values) (state, group, (group ? inGroup : person)[state]!.$1, (group ? inGroup : person)[state]!.$2),
];

Future<void> loadTypeface() => loadFonts();

Widget inApp(Widget child, {ThemeData? theme, double textScale = 1}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: theme ?? StafettTheme.light,
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
    child: Scaffold(body: Center(child: child)),
  ),
);

/// Every mark as a message goes through them, with its words: first with one person, then in a group.
class Sheet extends StatelessWidget {
  const Sheet({super.key});

  @override
  Widget build(BuildContext context) {
    Widget row(DeliveryState state, {required bool group}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Row(
        children: [
          SizedBox(
            width: 48,
            child: Align(
              alignment: Alignment.centerLeft,
              child: DeliveryMark(state: state, group: group, showWords: false),
            ),
          ),
          DeliveryMark(state: state, group: group),
        ],
      ),
    );
    return Container(
      color: StafettColors.of(context).paper,
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final state in [DeliveryState.sending, DeliveryState.sent, DeliveryState.delivered, DeliveryState.notConfirmed, DeliveryState.failed])
            row(state, group: false),
          const SizedBox(height: Space.m),
          for (final state in [DeliveryState.sent, DeliveryState.repeated]) row(state, group: true),
        ],
      ),
    );
  }
}

void main() {
  setUpAll(loadTypeface);

  test('the test knows every state, in both kinds of chat', () {
    expect(person.keys.toSet(), DeliveryState.values.toSet());
    expect(inGroup.keys.toSet(), DeliveryState.values.toSet());
  });

  group('what a state is drawn as', () {
    test('every state, with one person and in a group', () {
      for (final (state, group, tick, _) in cases) {
        expect(tickFor(state, group: group), tick, reason: '${state.name}, group $group');
      }
    });

    test('two ticks are drawn for one thing only: a message to one person that their radio has got', () {
      for (final (state, group, _, _) in cases) {
        final two = tickFor(state, group: group) == Tick.two;
        expect(two, state == DeliveryState.delivered && !group, reason: '${state.name}, group $group');
      }
    });

    test('in a group the clock stays from the moment of sending until another radio has passed the message on', () {
      expect(tickFor(DeliveryState.sending, group: true), Tick.clock);
      expect(tickFor(DeliveryState.sent, group: true), Tick.clock);
      expect(tickFor(DeliveryState.repeated, group: true), Tick.one);
    });

    test('with one person: a clock, then one tick when the radio has sent it, then two', () {
      expect(tickFor(DeliveryState.sending, group: false), Tick.clock);
      expect(tickFor(DeliveryState.sent, group: false), Tick.one);
      expect(tickFor(DeliveryState.delivered, group: false), Tick.two);
    });

    test('the two failures are drawn the same in both kinds of chat', () {
      for (final group in [false, true]) {
        expect(tickFor(DeliveryState.notConfirmed, group: group), Tick.unsure);
        expect(tickFor(DeliveryState.failed, group: group), Tick.failed);
      }
    });
  });

  group('what a state is called', () {
    test('every state, with one person and in a group', () {
      for (final (state, group, _, words) in cases) {
        expect(deliveryWords(state, group: group), words, reason: '${state.name}, group $group');
      }
    });

    test('the words follow the drawing: in one kind of chat, two states that are drawn the same are called the same, and two that are not are not', () {
      for (final group in [false, true]) {
        for (final a in DeliveryState.values) {
          for (final b in DeliveryState.values) {
            // The one tick with two names: it got out, but no relay was heard, and the words say so.
            if (group && a != b && (a == DeliveryState.heardNearby || b == DeliveryState.heardNearby)) continue;
            expect(
              deliveryWords(a, group: group) == deliveryWords(b, group: group),
              tickFor(a, group: group) == tickFor(b, group: group),
              reason: '${a.name} and ${b.name}, group $group',
            );
          }
        }
      }
    });

    test('one tick is "Sent" with one person and "Passed on" in a group; "Delivered" is never said in a group', () {
      expect(deliveryWords(DeliveryState.sent, group: false), 'Sent');
      expect(deliveryWords(DeliveryState.repeated, group: true), 'Passed on');
      for (final state in DeliveryState.values) {
        expect(deliveryWords(state, group: true), isNot('Delivered'), reason: state.name);
      }
    });

    test('no word in them is a radio person\'s: a repeater is "a radio" here', () {
      for (final (state, group, _, _) in cases) {
        expect(deliveryWords(state, group: group).toLowerCase(), isNot(contains('repeat')));
        expect(deliveryWords(state, group: group).toLowerCase(), isNot(contains('confirm')));
      }
    });
  });

  for (final (state, group, _, words) in cases) {
    final where = group ? 'in a group' : 'with one person';
    testWidgets('${state.name} $where: the words are shown and are the screen reader\'s label', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(inApp(DeliveryMark(state: state, group: group)));
      expect(find.text(words), findsOneWidget);
      expect(find.bySemanticsLabel(words), findsOneWidget);
      expect(tester.getSemantics(find.byType(DeliveryMark)).label, words);
      handle.dispose();
    });

    testWidgets('${state.name} $where: without the words the label is still read, once', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(inApp(DeliveryMark(state: state, group: group, showWords: false)));
      expect(find.text(words), findsNothing);
      expect(find.bySemanticsLabel(words), findsOneWidget);
      expect(tester.getSize(find.byType(DeliveryMark)).height, DeliveryMark.height);
      handle.dispose();
    });
  }

  testWidgets('the width of each drawing: a clock or a disc, one tick, two ticks, a triangle with a question mark', (tester) async {
    const expected = {Tick.clock: 16.0, Tick.failed: 16.0, Tick.one: 14.0, Tick.unsure: 16.0, Tick.two: 24.0};
    expect(expected.keys.toSet(), Tick.values.toSet());
    for (final (state, group, tick, _) in cases) {
      await tester.pumpWidget(inApp(DeliveryMark(state: state, group: group, showWords: false)));
      expect(tester.getSize(find.byType(DeliveryMark)).width, expected[tick], reason: '${state.name}, group $group');
    }
  });

  testWidgets('no two drawings are the same in one colour', (tester) async {
    // One state for each drawing, all in the same ink, so that only the shape can tell them apart.
    const shown = {
      Tick.clock: DeliveryState.sending,
      Tick.one: DeliveryState.sent,
      Tick.two: DeliveryState.delivered,
      Tick.unsure: DeliveryState.notConfirmed,
      Tick.failed: DeliveryState.failed,
    };
    expect(shown.keys.toSet(), Tick.values.toSet());
    final drawn = <Tick, List<int>>{};
    for (final MapEntry(key: tick, value: state) in shown.entries) {
      expect(tickFor(state, group: false), tick);
      await tester.pumpWidget(
        inApp(
          RepaintBoundary(
            child: SizedBox(
              width: 32,
              height: DeliveryMark.height,
              child: Align(
                alignment: Alignment.centerLeft,
                child: DeliveryMark(state: state, group: false, showWords: false, color: const Color(0xFF000000)),
              ),
            ),
          ),
        ),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).last);
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!.buffer.asUint8List().toList();
      });
      // What is not drawn on is see-through, so the fourth byte of a dot says how much ink it has.
      drawn[tick] = [for (var i = 3; i < bytes!.length; i += 4) bytes[i]];
      expect(drawn[tick]!.where((ink) => ink > 192).length, greaterThanOrEqualTo(16), reason: '${tick.name} draws something');
    }
    int differing(Tick a, Tick b) {
      var count = 0;
      for (var i = 0; i < drawn[a]!.length; i++) {
        // Clearly ink in one and clearly none in the other: the soft edge of a line does not count.
        final inkA = drawn[a]![i], inkB = drawn[b]![i];
        if ((inkA > 192 && inkB < 64) || (inkB > 192 && inkA < 64)) count++;
      }
      return count;
    }

    for (final a in Tick.values) {
      for (final b in Tick.values) {
        if (a.index >= b.index) continue;
        expect(differing(a, b), greaterThanOrEqualTo(8), reason: '${a.name} and ${b.name}');
      }
    }
  });

  testWidgets('the disc that stands for a fault that is no message\'s is the disc of "Not sent", without words', (tester) async {
    await tester.pumpWidget(inApp(const DeliveryMark.fault()));
    final mark = tester.widget<DeliveryMark>(find.byType(DeliveryMark));
    expect(tickFor(mark.state, group: mark.group), Tick.failed);
    expect(mark.showWords, isFalse);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('in a bubble the mark takes the colour it is given, for the drawing and the words', (tester) async {
    const given = Color(0xFF123456);
    await tester.pumpWidget(inApp(const DeliveryMark(state: DeliveryState.failed, group: false, color: given)));
    expect(tester.widget<Text>(find.text('Not sent')).style!.color, given);
  });

  testWidgets('the colour follows the drawing and the theme: muted while more can come, ink at the last word, the warning for "Not sent" only', (tester) async {
    for (final (theme, c) in [(StafettTheme.light, StafettColors.light), (StafettTheme.dark, StafettColors.dark)]) {
      for (final (state, group, tick, words) in cases) {
        final expected = switch (tick) {
          Tick.clock => c.inkMuted,
          // With one person a second tick can still come; in a group one tick is the end.
          Tick.one => group ? c.ink : c.inkMuted,
          Tick.two => c.ink,
          // Not a fault: it went out and may have arrived. The quiet tone, not the warning's red.
          Tick.unsure => c.inkMuted,
          Tick.failed => c.warning,
        };
        await tester.pumpWidget(inApp(DeliveryMark(state: state, group: group), theme: theme));
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(find.text(words)).style!.color, expected, reason: '${state.name}, group $group');
      }
    }
  });

  testWidgets('"Not sent" is said in bold, the rest in the regular weight, "May not have arrived" too', (tester) async {
    for (final (state, group, tick, words) in cases) {
      await tester.pumpWidget(inApp(DeliveryMark(state: state, group: group)));
      expect(
        tester.widget<Text>(find.text(words)).style!.fontWeight,
        tick == Tick.failed ? StafettType.bold : StafettType.regular,
        reason: '${state.name}, group $group',
      );
    }
  });

  testWidgets('the drawing grows with the phone\'s text size', (tester) async {
    await tester.pumpWidget(inApp(const DeliveryMark(state: DeliveryState.delivered, group: false, showWords: false), textScale: 2));
    expect(tester.getSize(find.byType(DeliveryMark)).height, 2 * DeliveryMark.height);
  });

  for (final (name, theme) in [('light', StafettTheme.light), ('dark', StafettTheme.dark)]) {
    testWidgets('the marks in the $name theme look as they did', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 320);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: const Scaffold(
            body: Align(alignment: Alignment.topLeft, child: RepaintBoundary(child: Sheet())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(find.byType(Sheet), matchesGoldenFile('goldens/delivery_marks_$name.png'));
    });
  }
}
