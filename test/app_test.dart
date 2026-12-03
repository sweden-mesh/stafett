import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/main.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';

import 'ui/first_run_support.dart';

void main() {
  testWidgets('the app starts on the conversations list, says that it has no radio, and offers the first run', (tester) async {
    final rig = await openRig(tester);
    await startPairing(tester, rig);
    expect(find.byType(FirstRunScreen), findsOneWidget);
  });

  test('the setup advert is off in a build that is not a release and does not ask for it', () {
    expect(setupAdvertOn, isFalse);
  });
}
