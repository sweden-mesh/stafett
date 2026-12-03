import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/main.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/link/no_link.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/stafett_app.dart';

void main() {
  testWidgets('the app starts on the conversations list, and says that it has no radio', (tester) async {
    final link = chooseLink();
    expect(link, isA<NoLink>(), reason: 'until the first run can pair one');
    final app = (await tester.runAsync(() => AppState.open(link, MemoryChatStore())))!;
    await tester.pumpWidget(StafettApp(app: app, hasRadio: link is! NoLink));
    await tester.pump();
    expect(find.text('Stafett'), findsOneWidget);
    expect(find.text('No radio yet.'), findsOneWidget);
  });
}
