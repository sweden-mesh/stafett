import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/ui/widgets/label_row.dart';

void main() {
  Future<bool> stacked(WidgetTester tester, double width, double textScale) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: Size(width, 844), textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: LabelRow(
            label: const Text('Battery'),
            value: const Text('4.12 V'),
            beside: (label, value) => Row(children: [Expanded(child: label), value]),
          ),
        ),
      ),
    );
    return find.byType(Row).evaluate().isEmpty;
  }

  testWidgets('a value goes under its label when the text is large for the phone\'s width', (tester) async {
    for (final (width, textScale, want) in [
      (390.0, 1.0, false), (390.0, 1.5, false), (390.0, 1.6, true), (390.0, 2.0, true),
      (360.0, 1.0, false), (360.0, 1.3, false), (360.0, 1.5, true),
      (320.0, 1.0, false), (320.0, 1.15, false), (320.0, 1.3, true),
    ]) {
      expect(await stacked(tester, width, textScale), want, reason: '$width wide, text $textScale');
    }
  });
}
