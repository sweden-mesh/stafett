import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/main.dart';

void main() {
  testWidgets('the app starts', (tester) async {
    await tester.pumpWidget(const StafettApp());
    expect(find.text('Stafett'), findsOneWidget);
  });
}
