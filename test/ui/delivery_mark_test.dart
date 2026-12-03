import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/delivery_mark.dart';

/// The words of each state, written out here so that a changed word fails.
const words = {
  DeliveryState.sending: 'Sending',
  DeliveryState.sent: 'Sent',
  DeliveryState.repeated: 'Passed on by 3 repeaters',
  DeliveryState.delivered: 'Delivered',
  DeliveryState.notConfirmed: 'Not confirmed',
  DeliveryState.failed: 'Not sent',
};

Future<void> loadTypeface() async {
  final loader = FontLoader(StafettType.family);
  for (final weight in ['Regular', 'Bold']) {
    final bytes = File('assets/fonts/AtkinsonHyperlegibleNext-$weight.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

Widget inApp(Widget child, {ThemeData? theme, double textScale = 1}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: theme ?? StafettTheme.light,
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
    child: Scaffold(body: Center(child: child)),
  ),
);

/// Every state twice: with its words, as under the newest message, and alone, as under older ones.
class Sheet extends StatelessWidget {
  const Sheet({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: StafettColors.of(context).paper,
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final state in DeliveryState.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.s),
              child: Row(
                children: [
                  SizedBox(
                    width: 48,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: DeliveryMark(state: state, showWords: false),
                    ),
                  ),
                  DeliveryMark(state: state, repeats: 3),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

void main() {
  setUpAll(loadTypeface);

  test('there are words for every state, and the test knows them all', () {
    expect(words.keys.toSet(), DeliveryState.values.toSet());
  });

  for (final state in DeliveryState.values) {
    testWidgets('${state.name}: the words are shown and are the screen reader\'s label', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(inApp(DeliveryMark(state: state, repeats: 3)));
      expect(find.text(words[state]!), findsOneWidget);
      expect(find.bySemanticsLabel(words[state]!), findsOneWidget);
      expect(tester.getSemantics(find.byType(DeliveryMark)).label, words[state]);
      handle.dispose();
    });

    testWidgets('${state.name}: without the words the label is still read, once', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(inApp(DeliveryMark(state: state, repeats: 3, showWords: false)));
      expect(find.text(words[state]!), findsNothing);
      expect(find.bySemanticsLabel(words[state]!), findsOneWidget);
      expect(tester.getSize(find.byType(DeliveryMark)).height, DeliveryMark.height);
      handle.dispose();
    });
  }

  test('the repeater count: none counted, one, several', () {
    expect(deliveryWords(DeliveryState.repeated), 'Passed on by a repeater');
    expect(deliveryWords(DeliveryState.repeated, repeats: 1), 'Passed on by 1 repeater');
    expect(deliveryWords(DeliveryState.repeated, repeats: 2), 'Passed on by 2 repeaters');
    expect(deliveryWords(DeliveryState.delivered, repeats: 2), 'Delivered');
  });

  testWidgets('the drawing of each state has its own width, but for the three that are one bar', (tester) async {
    // One bar: hollow, filled, or hollow and struck through (see the goldens).
    const expected = {
      DeliveryState.sending: 14.0,
      DeliveryState.sent: 14.0,
      DeliveryState.failed: 14.0,
      DeliveryState.notConfirmed: 28.0,
      DeliveryState.repeated: 31.0,
      DeliveryState.delivered: 37.0,
    };
    for (final state in DeliveryState.values) {
      await tester.pumpWidget(inApp(DeliveryMark(state: state, showWords: false)));
      expect(tester.getSize(find.byType(DeliveryMark)).width, expected[state], reason: state.name);
    }
  });

  testWidgets('the colour follows the state and the theme', (tester) async {
    for (final (theme, c) in [(StafettTheme.light, StafettColors.light), (StafettTheme.dark, StafettColors.dark)]) {
      final expected = {
        DeliveryState.sending: c.inkMuted,
        DeliveryState.sent: c.inkMuted,
        DeliveryState.repeated: c.ink,
        DeliveryState.delivered: c.ink,
        DeliveryState.notConfirmed: c.warning,
        DeliveryState.failed: c.warning,
      };
      for (final state in DeliveryState.values) {
        await tester.pumpWidget(inApp(DeliveryMark(state: state, repeats: 3), theme: theme));
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(find.text(words[state]!)).style!.color, expected[state], reason: state.name);
      }
    }
  });

  testWidgets('a problem is said in bold, the rest in the regular weight', (tester) async {
    for (final state in DeliveryState.values) {
      await tester.pumpWidget(inApp(DeliveryMark(state: state, repeats: 3)));
      final problem = state == DeliveryState.notConfirmed || state == DeliveryState.failed;
      expect(
        tester.widget<Text>(find.text(words[state]!)).style!.fontWeight,
        problem ? StafettType.bold : StafettType.regular,
        reason: state.name,
      );
    }
  });

  testWidgets('the drawing grows with the phone\'s text size', (tester) async {
    await tester.pumpWidget(inApp(const DeliveryMark(state: DeliveryState.delivered, showWords: false), textScale: 2));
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
