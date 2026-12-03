import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/sender_picture.dart';

import 'support.dart';

Widget inApp(Widget child, {ThemeData? theme, double textScale = 1}) => MaterialApp(
  theme: theme ?? StafettTheme.light,
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  setUpAll(loadFonts);

  group('the initials of a name', () {
    const expected = {
      // The first letters of the first two words.
      'Tall-7 Mobile': 'TM',
      'Anna Berg': 'AB',
      'anna berg': 'AB',
      'Anna Maria Berg': 'AM',
      'Anna': 'A',
      'x': 'X',
      'Åsa Öberg': 'ÅÖ',
      // A part in capitals or digits is not a word: everybody nearby has the same ones.
      'SE-XXX-Hill-1A2B': 'H',
      'SE-XXX-Lake-9C0D': 'L',
      'SE-XXX-North_Hill.2': 'NH',
      'zKalle': 'Z',
      // No word at all: the first character of the first part.
      'SE-XXX-MAST': 'S',
      'AB1CDE-5': 'A',
      '7': '7',
      '42-north': 'N',
      'North2': 'N',
      '42': '4',
      'X': 'X',
      // An emoji is not a letter: the word beside it is used, and alone it stands for itself.
      '🏡 Gustav': 'G',
      'Gustav-a0 🏡': 'G',
      'zKalle🏠': 'Z',
      '🏡': '🏡',
      '👨‍👩‍👧 77': '👨‍👩‍👧',
      '山田': '山',
      // Nothing to show.
      '': '',
      '   ': '',
      '--': '',
    };
    expected.forEach((name, initials) {
      test('"$name" gives "$initials"', () => expect(initialsOf(name), initials));
    });

    test('never more than two characters', () {
      for (final name in expected.keys) {
        expect(initialsOf(name).characters.length, lessThanOrEqualTo(2), reason: name);
      }
    });
  });

  group('the colour of a name', () {
    test('is the same every time, and inside the set', () {
      for (final name in [hill, lake, tall, mast, '', '🏡', 'x']) {
        for (final tones in [1, 6, 7]) {
          final tone = senderTone(name, tones);
          expect(tone, inInclusiveRange(0, tones - 1), reason: name);
          expect(senderTone(name, tones), tone);
        }
      }
    });

    test('is written down here, so that a changed rule fails: a person keeps their colour', () {
      expect(senderTone('', 6), 0);
      expect(senderTone('a', 6), 97 % 6);
      expect(senderTone('ab', 6), (97 * 131 + 98) % 6);
      expect([for (final name in [hill, lake, tall]) senderTone(name, 6)], [2, 0, 3]);
    });

    test('a long name does not overflow the sum', () {
      expect(senderTone('SE-XXX-A-very-long-name-on-a-hill-1A2B' * 20, 6), inInclusiveRange(0, 5));
    });

    test('uses every colour of the set over many names, and no colour for more than a third of them', () {
      final counts = List.filled(6, 0);
      for (var i = 0; i < 600; i++) {
        counts[senderTone('SE-XXX-Hill-${i.toRadixString(16).toUpperCase().padLeft(4, '0')}', 6)]++;
      }
      for (final count in counts) {
        expect(count, inInclusiveRange(1, 200));
      }
    });

    test('differs between names that differ in one letter, more often than not', () {
      var differ = 0;
      for (var i = 0; i < 26; i++) {
        final a = 'Hill${String.fromCharCode(65 + i)}', b = 'Hill${String.fromCharCode(66 + i)}';
        if (senderTone(a, 6) != senderTone(b, 6)) differ++;
      }
      expect(differ, greaterThan(13));
    });
  });

  group('the picture', () {
    testWidgets('a person: the initials in the paper\'s colour on the name\'s colour, in a circle', (tester) async {
      for (final (theme, c) in [(StafettTheme.light, StafettColors.light), (StafettTheme.dark, StafettColors.dark)]) {
        await tester.pumpWidget(inApp(const SenderPicture(name: tall), theme: theme));
        await tester.pumpAndSettle();
        final box = tester.widget<Container>(find.descendant(of: find.byType(SenderPicture), matching: find.byType(Container)));
        final decoration = box.decoration! as BoxDecoration;
        expect(decoration.shape, BoxShape.circle);
        expect(decoration.color, c.senders[senderTone(tall, c.senders.length)]);
        expect(tester.widget<Text>(find.text('TM')).style!.color, c.paper);
        expect(tester.getSize(find.byType(SenderPicture)), const Size(32, 32));
      }
    });

    testWidgets('a group: two people drawn in ink on the quiet tone, whatever its name, and no "#"', (tester) async {
      for (final name in ['Public', '#vandring']) {
        await tester.pumpWidget(inApp(SenderPicture(name: name, channel: true, size: 40)));
        final box = tester.widget<Container>(find.descendant(of: find.byType(SenderPicture), matching: find.byType(Container)));
        expect((box.decoration! as BoxDecoration).color, StafettColors.light.bubbleTheirs);
        final mark = tester.widget<CustomPaint>(find.byKey(const Key('group-mark')));
        final painter = mark.painter! as GroupMarkPainter;
        expect(painter.color, StafettColors.light.ink);
        expect(painter.behind, StafettColors.light.bubbleTheirs);
        expect(tester.getSize(find.byKey(const Key('group-mark'))), const Size(24, 24));
        expect(find.descendant(of: find.byType(SenderPicture), matching: find.byType(Text)), findsNothing, reason: name);
        expect(tester.getSize(find.byType(SenderPicture)), const Size(40, 40));
      }
    });

    test('the group mark is drawn again only when a colour changes', () {
      const mark = GroupMarkPainter(color: Color(0xFF000000), behind: Color(0xFFFFFFFF));
      expect(mark.shouldRepaint(const GroupMarkPainter(color: Color(0xFF000000), behind: Color(0xFFFFFFFF))), isFalse);
      expect(mark.shouldRepaint(const GroupMarkPainter(color: Color(0xFF111111), behind: Color(0xFFFFFFFF))), isTrue);
      expect(mark.shouldRepaint(const GroupMarkPainter(color: Color(0xFF000000), behind: Color(0xFFEEEEEE))), isTrue);
    });

    testWidgets('a name with nothing to show gets the outline of a person', (tester) async {
      await tester.pumpWidget(inApp(const SenderPicture(name: '  ')));
      expect(find.descendant(of: find.byType(SenderPicture), matching: find.byIcon(Icons.person)), findsOneWidget);
      expect(find.descendant(of: find.byType(SenderPicture), matching: find.byType(Text)), findsNothing);
    });

    testWidgets('it does not grow with the phone\'s text size, and the letters stay inside it', (tester) async {
      await tester.pumpWidget(inApp(const SenderPicture(name: 'Anna Berg'), textScale: 2));
      expect(tester.getSize(find.byType(SenderPicture)), const Size(32, 32));
      expect(tester.getSize(find.text('AB')).width, lessThan(32));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a screen reader passes it by', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(inApp(const SenderPicture(name: 'Anna Berg')));
      expect(find.bySemanticsLabel('AB'), findsNothing);
      handle.dispose();
    });
  });
}
