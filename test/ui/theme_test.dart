import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';

/// The relative luminance of WCAG 2.
double luminance(Color c) {
  double linear(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
}

/// The contrast ratio of WCAG 2, from 1 to 21.
double contrast(Color a, Color b) {
  final la = luminance(a), lb = luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  test('the contrast measure itself: black on white is 21, a colour on itself is 1', () {
    expect(contrast(const Color(0xFF000000), const Color(0xFFFFFFFF)), closeTo(21, 0.001));
    expect(contrast(const Color(0xFF777777), const Color(0xFF777777)), 1);
    expect(contrast(const Color(0xFF767676), const Color(0xFFFFFFFF)), closeTo(4.54, 0.01));
  });

  for (final (name, c) in [('light', StafettColors.light), ('dark', StafettColors.dark)]) {
    group('the $name colours', () {
      // Text that is read outdoors: 7:1.
      final outdoor = {
        'ink on paper': (c.ink, c.paper),
        'ink on surface': (c.ink, c.surface),
        'muted ink on paper': (c.inkMuted, c.paper),
        'muted ink on surface': (c.inkMuted, c.surface),
        'ink on the accent': (c.onAccent, c.accent),
        'the warning on paper': (c.warning, c.paper),
        'text on a warning fill': (c.onWarning, c.warning),
        'the mark of a waiting message': (c.markWaiting, c.paper),
        'the mark of a message that got somewhere': (c.markDone, c.paper),
        'the mark of a problem': (c.markProblem, c.paper),
        'the mark of a message that may not have arrived': (c.markUnsure, c.paper),
      };
      outdoor.forEach((what, pair) {
        test('$what is at least 7:1', () => expect(contrast(pair.$1, pair.$2), greaterThanOrEqualTo(7)));
      });

      test('a message bubble: its text, its time and its ticks are at least 7:1', () {
        expect(contrast(c.onBubbleOwn, c.bubbleOwn), greaterThanOrEqualTo(7));
        expect(contrast(c.problemOnBubbleOwn, c.bubbleOwn), greaterThanOrEqualTo(3), reason: 'the disc of "Not sent" is a drawing, and has to be seen in the bubble');
        expect(contrast(c.ink, c.bubbleTheirs), greaterThanOrEqualTo(7));
        expect(contrast(c.inkMuted, c.bubbleTheirs), greaterThanOrEqualTo(7));
      });

      test('a sender\'s colour is at least 4.5:1 on the bubble and on paper, and under paper-coloured letters', () {
        expect(c.senders, hasLength(6));
        expect(c.senders.toSet(), hasLength(6));
        for (final sender in c.senders) {
          expect(contrast(sender, c.bubbleTheirs), greaterThanOrEqualTo(4.5), reason: '$sender');
          expect(contrast(sender, c.paper), greaterThanOrEqualTo(4.5), reason: '$sender');
          expect(sender.a, 1);
        }
      });

      test('the warning on a surface is at least 4.5:1', () {
        expect(contrast(c.warning, c.surface), greaterThanOrEqualTo(4.5));
      });

      test('the outline of a control is at least 3:1 on paper and on a surface', () {
        expect(contrast(c.rule, c.paper), greaterThanOrEqualTo(3));
        expect(contrast(c.rule, c.surface), greaterThanOrEqualTo(3));
      });

      test('a yellow fill has an edge that is at least 3:1 on paper', () {
        expect(contrast(c.accentEdge, c.paper), greaterThanOrEqualTo(3));
      });

      test('no colour is see-through', () {
        for (final colour in [c.paper, c.surface, c.ink, c.inkMuted, c.rule, c.divider, c.accent, c.warning, c.bubbleOwn, c.onBubbleOwn, c.problemOnBubbleOwn, c.bubbleTheirs]) {
          expect(colour.a, 1);
        }
      });
    });
  }

  test('"may not have arrived" is not in the warning\'s red: red is for "not sent" and for a radio that is away', () {
    for (final c in [StafettColors.light, StafettColors.dark]) {
      expect(c.markUnsure, c.inkMuted);
      expect(c.markUnsure, isNot(c.warning));
      expect(c.markProblem, c.warning);
    }
  });

  test('one colour is seen through, and only to dim the chat behind the sheet', () {
    for (final c in [StafettColors.light, StafettColors.dark]) {
      expect(c.scrim.a, inExclusiveRange(0.2, 0.6));
    }
  });

  test('by night every yellow is a dark bronze of the yellow\'s own hue, for eyes that are used to the dark', () {
    final day = StafettColors.light.accent, night = StafettColors.dark.accent;
    expect(luminance(night) / luminance(day), lessThan(0.1), reason: 'a full yellow takes the night vision');
    expect((HSLColor.fromColor(night).hue - HSLColor.fromColor(day).hue).abs(), lessThan(2), reason: 'the yellow\'s own hue');
    expect(contrast(StafettColors.dark.onAccent, night), greaterThanOrEqualTo(7));
    expect(contrast(StafettColors.dark.accentEdge, StafettColors.dark.paper), greaterThanOrEqualTo(3), reason: 'the bronze is close to the paper: its edge is what is seen');
  });

  test('your bubble is the accent itself, by day and by night', () {
    for (final c in [StafettColors.light, StafettColors.dark]) {
      expect(c.bubbleOwn, c.accent);
      expect(contrast(c.onBubbleOwn, c.bubbleOwn), greaterThanOrEqualTo(7));
    }
  });

  test('each theme carries its own colour set, and the phone\'s own typeface: no family is named', () {
    expect(StafettTheme.light.extension<StafettColors>(), same(StafettColors.light));
    expect(StafettTheme.dark.extension<StafettColors>(), same(StafettColors.dark));
    expect(StafettTheme.light.brightness, Brightness.light);
    expect(StafettTheme.dark.brightness, Brightness.dark);
    for (final theme in [StafettTheme.light, StafettTheme.dark]) {
      expect(theme.textTheme.bodyMedium!.fontFamily, 'Roboto', reason: 'what Material gives on Android when the app names none');
      expect(theme.textTheme.bodyMedium!.color, theme.extension<StafettColors>()!.ink);
      expect(theme.scaffoldBackgroundColor, theme.extension<StafettColors>()!.paper);
    }
  });

  test('four text sizes, each at least a fifth larger than the one below, none under 15', () {
    final sizes = [StafettType.meta, StafettType.body, StafettType.title, StafettType.display].map((s) => s.fontSize!).toList();
    expect(sizes.first, greaterThanOrEqualTo(15));
    for (var i = 1; i < sizes.length; i++) {
      expect(sizes[i] / sizes[i - 1], greaterThanOrEqualTo(1.2));
    }
    expect(StafettType.bodyBold.fontSize, StafettType.body.fontSize);
    expect(StafettType.metaBold.fontSize, StafettType.meta.fontSize);
  });

  test('one size stands under those four: the time in a bubble, at 13', () {
    expect(StafettType.small.fontSize, 13);
    expect(StafettType.small.fontFamily, isNull);
  });

  test('the spacing scale rises, and a touch target is larger than the platform minimum of 48', () {
    const scale = [Space.xs, Space.s, Space.m, Space.l, Space.xl, Space.xxl];
    for (var i = 1; i < scale.length; i++) {
      expect(scale[i], greaterThan(scale[i - 1]));
    }
    expect(Shape.touch, greaterThan(48));
  });

  testWidgets('a filled button is yellow with ink text, at least 56 high, round at both ends, with an ink edge in the light theme', (tester) async {
    for (final (theme, c) in [(StafettTheme.light, StafettColors.light), (StafettTheme.dark, StafettColors.dark)]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(child: FilledButton(onPressed: () {}, child: const Text('Pair'))),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(FilledButton)).height, greaterThanOrEqualTo(Shape.touch));
      final material = tester.widget<Material>(find.descendant(of: find.byType(FilledButton), matching: find.byType(Material)));
      expect(material.color, c.accent);
      expect((material.shape! as RoundedRectangleBorder).side.color, c.accentEdge);
      expect(material.textStyle!.color, c.onAccent);
    }
  });

  testWidgets('every button with words has the one shape, and a field has the message field\'s corner', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: StafettTheme.light,
        home: Scaffold(
          body: Column(
            children: [
              FilledButton(onPressed: () {}, child: const Text('A')),
              OutlinedButton(onPressed: () {}, child: const Text('B')),
              TextButton(onPressed: () {}, child: const Text('C')),
              const TextField(),
            ],
          ),
        ),
      ),
    );
    for (final type in [FilledButton, OutlinedButton, TextButton]) {
      final material = tester.widget<Material>(find.descendant(of: find.byType(type), matching: find.byType(Material)));
      // Half the least height: round at both ends on one line, and inside the outline on three.
      expect((material.shape! as RoundedRectangleBorder).borderRadius, BorderRadius.circular(Shape.touch / 2), reason: '$type');
    }
    final field = tester.widget<InputDecorator>(find.byType(InputDecorator));
    final border = StafettTheme.light.inputDecorationTheme.enabledBorder! as OutlineInputBorder;
    expect(border.borderRadius, BorderRadius.circular(Shape.field));
    expect(field.decoration.filled ?? StafettTheme.light.inputDecorationTheme.filled, isTrue);
    expect(Shape.field, 24);
  });

  testWidgets('a question box stands out from the page behind it, by day and by night', (tester) async {
    for (final (theme, want) in [
      (StafettTheme.light, StafettColors.light.paper),
      (StafettTheme.dark, StafettColors.dark.surface),
    ]) {
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: theme, home: const AlertDialog(title: Text('Sure?'))));
      final box = tester.widget<Material>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Material)).first);
      expect(box.color, want);
    }
  });
}
