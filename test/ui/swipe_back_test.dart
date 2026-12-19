import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/ui/widgets/swipe_back.dart';

void main() {
  // A list screen that opens a page wrapped in SwipeBack. The test screen is 800 wide.
  Future<void> openPage(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => SwipeBack(
                  child: Scaffold(
                    body: ListView(children: [for (var i = 0; i < 40; i++) ListTile(title: Text('message $i'))]),
                  ),
                ),
              )),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('message 3'), findsOneWidget);
  }

  double shift(WidgetTester tester) => tester
      .widget<Transform>(find.descendant(of: find.byType(SwipeBack), matching: find.byType(Transform)).first)
      .transform
      .getTranslation()
      .x;

  bool onPage() => find.text('message 3').evaluate().isNotEmpty;

  testWidgets('a slow drag to the right past a third of the screen, from the middle, goes back', (tester) async {
    await openPage(tester);
    await tester.timedDrag(find.text('message 5'), const Offset(300, 0), const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(onPage(), isFalse);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a short slow drag puts the page back', (tester) async {
    await openPage(tester);
    await tester.timedDrag(find.text('message 5'), const Offset(120, 0), const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(onPage(), isTrue);
    expect(shift(tester), 0, reason: 'back where it was');
  });

  testWidgets('a short quick flick to the right goes back', (tester) async {
    await openPage(tester);
    await tester.fling(find.text('message 5'), const Offset(120, 0), 1500);
    await tester.pumpAndSettle();
    expect(onPage(), isFalse);
  });

  testWidgets('a drag to the left does nothing, and the page never moves left', (tester) async {
    await openPage(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.text('message 5')));
    await gesture.moveBy(const Offset(-40, 0));
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();
    expect(shift(tester), 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(onPage(), isTrue);
  });

  testWidgets('a drag up or down scrolls the list and stays on the page', (tester) async {
    await openPage(tester);
    await tester.fling(find.text('message 5'), const Offset(30, -400), 1500);
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsOneWidget);
    expect(find.text('open'), findsNothing);
  });

  testWidgets('the page follows the finger while it is dragged', (tester) async {
    await openPage(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.text('message 5')));
    await gesture.moveBy(const Offset(40, 0));
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    expect(shift(tester), greaterThanOrEqualTo(100), reason: "the sideways part after the touch slop");
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
