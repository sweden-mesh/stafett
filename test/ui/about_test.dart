import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/version.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import '../report/support.dart';
import 'first_run_support.dart';
import 'my_radio_service_test.dart' show changed, kept, openMyRadio, text;
import 'support.dart';

/// "About Stafett", from Settings (NEWCOMER-APP-29).
void main() {
  setUpAll(loadFonts);

  Future<FakeOutside> openAbout(WidgetTester tester, {ThemeMode mode = ThemeMode.light}) async {
    final rig = (await tester.runAsync(() => Rig.open(kept: kept)))!;
    final outside = FakeOutside();
    await showShell(tester, rig, mode: mode, outside: outside);
    await openMyRadio(tester);
    await tester.ensureVisible(find.byKey(const Key('about-app')));
    await tester.tap(find.descendant(of: find.byKey(const Key('about-app')), matching: find.byType(Text)));
    await changed(tester);
    return outside;
  }

  testWidgets('says who makes it, the privacy line, the version and the licence', (tester) async {
    await openAbout(tester);
    expect(find.text('About Stafett'), findsOneWidget, reason: 'the title');
    expect(text(tester, 'about-maker'), 'Made by the_louie');
    expect(
      text(tester, 'about-maker-words'),
      'I fix things that annoy me, and share the fixes. Stafett is free and open source, and runs on evenings, spare parts and curiosity.',
    );
    expect(text(tester, 'about-privacy'), 'No ads, no account, no personal data.');
    expect(text(tester, 'about-version'), 'Running Stafett v$stafettVersion');
    expect(text(tester, 'about-licence'), 'Free and open source under the MIT License.');
  });

  testWidgets('Ko-fi and the source open in the browser, and nothing else is opened', (tester) async {
    final outside = await openAbout(tester);
    expect(outside.opened, isEmpty);
    await tester.tap(find.byKey(const Key('about-kofi')));
    await tester.pump();
    expect(outside.opened, [Uri.parse('https://ko-fi.com/H8P62CRRAT')]);
    await tester.tap(find.byKey(const Key('about-source')));
    await tester.pump();
    expect(outside.opened.last, Uri.parse('https://github.com/sweden-mesh/stafett'));
    expect(outside.opened.every((link) => link.scheme == 'https'), isTrue);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how it looks, ${mode.name}', (tester) async {
      await openAbout(tester, mode: mode);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/about_${mode.name}.png'));
    });
  }
}
