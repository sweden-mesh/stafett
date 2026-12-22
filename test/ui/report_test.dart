import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/radio_map.dart';
import 'package:stafett/src/link/no_link.dart';
import 'package:stafett/src/report/reports.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/screens/report_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/stafett_shell.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';

import '../radio/support.dart';
import '../report/support.dart';
import 'first_run_support.dart' show openRig;
import 'support.dart';

/// For this test only, a golden may differ from the stored image by up to [fraction] of its pixels
/// (0.001 = 0.1 %), then the comparator before is put back. GitHub's runner draws the typed text of
/// the report form 61 pixels (0.02 %) differently from the machine the goldens were made on
/// (operator 2026-12-13: "1 yes").
void tolerateGoldenPixels(double fraction) {
  final before = goldenFileComparator as LocalFileComparator;
  goldenFileComparator = _TolerantComparator(before.basedir.resolve('report_test.dart'), fraction);
  addTearDown(() => goldenFileComparator = before);
}

class _TolerantComparator extends LocalFileComparator {
  _TolerantComparator(super.testFile, this.fraction);

  final double fraction;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(imageBytes, await getGoldenBytes(golden));
    if (result.passed || result.diffPercent <= fraction) return true;
    throw FlutterError(await generateFailureOutput(result, golden, basedir));
  }
}

/// Runs what needs the real event loop (the bench waits on it), then lets the screen catch up.
Future<T> really<T>(WidgetTester tester, Future<T> Function() work) async {
  final result = await tester.runAsync(work);
  await tester.pump();
  await tester.pump();
  return result as T;
}

/// The report an earlier run kept, as `reportText` writes one.
const kept =
    'Stafett problem report\n'
    'Time: 2026-12-02 19:41 UTC\n'
    'Stafett: 0.1.0 (1)\n'
    'Android: 14 (API 34)\n'
    'Phone: Acme Phone 7\n'
    'Radio: Heltec V3\n'
    'Radio firmware: v1.17.1 (14 Aug 2026)\n'
    '\n'
    'Error: RangeError\n'
    'Caught by: widgets library\n'
    '#0      List.[] (dart:core-patch/growable_array.dart)\n'
    '#1      _ChatScreenState._bubbles (package:stafett/src/ui/screens/chat_screen.dart:412:31)\n'
    '#2      _ChatScreenState.build (package:stafett/src/ui/screens/chat_screen.dart:233:18)\n'
    '#3      StatefulElement.build (package:flutter/src/widgets/framework.dart:5841:27)\n'
    '#4      ComponentElement.performRebuild (package:flutter/src/widgets/framework.dart:5733:15)\n'
    '#5      Element.rebuild (package:flutter/src/widgets/framework.dart:5445:7)\n'
    '#6      BuildScope._tryRebuild (package:flutter/src/widgets/framework.dart:2704:15)';

/// The app on a phone screen, with a clock the test sets.
class Shown {
  Shown(this.outside, this.reports);

  final FakeOutside outside;
  final Reports? reports;
  DateTime clock = noon;
}

Future<Shown> show(
  WidgetTester tester,
  AppState app, {
  bool hasRadio = true,
  bool withReports = true,
  String? waiting,
  String? country = 'SE',
  ThemeMode mode = ThemeMode.light,
}) async {
  phone(tester);
  final outside = FakeOutside();
  final reports = !withReports
      ? null
      : await really(tester, () async {
          if (waiting != null) await app.store.putSetting(Reports.settingKey, waiting);
          return Reports.start(app.store, outside, radio: () => app.session.deviceInfo, now: () => noon);
        });
  final shown = Shown(outside, reports);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        alwaysUse24HourFormat: true,
        platformBrightness: mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
      ),
      child: StafettApp(
        app: app,
        hasRadio: hasRadio,
        onPairRadio: () {},
        onOpenRadio: () {},
        reports: reports,
        outside: outside,
        mapLink: radioMapLink(country, languageCode: 'en'),
        now: () => shown.clock,
        useInheritedMediaQuery: true,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return shown;
}

/// Lets [span] pass, by the phone's clock and for the screen's own timer.
Future<void> pass(WidgetTester tester, Shown shown, Duration span) async {
  shown.clock = shown.clock.add(span);
  await tester.pump(span);
  await tester.pump();
}

String reportOnScreen(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('report-text'))).data!;

const waitingWords = 'Stafett stopped working last time. Send a report?';
const noRadiosWords = 'No relay heard for over 10 minutes. There may be none within reach.';

void main() {
  setUpAll(loadFonts);

  group('a report that waits', () {
    testWidgets('one quiet band under the header, with two answers and no cross: an answer is what takes it away', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, waiting: kept);
      expect(find.text(waitingWords), findsOneWidget);
      final line = tester.widget<Text>(find.byKey(const Key('report-waiting')));
      expect(line.style!.fontSize, StafettType.meta.fontSize);
      expect(line.style!.color, StafettColors.light.ink, reason: 'quiet: the ink of the rest, no colour');
      expect(find.byKey(const Key('band')), findsOneWidget);
      expect(find.byKey(const Key('band-hide')), findsNothing);
      final send = find.widgetWithText(OutlinedButton, 'Send report');
      final no = find.widgetWithText(OutlinedButton, 'No thanks');
      expect(tester.getSize(send).height, greaterThanOrEqualTo(kMinInteractiveDimension), reason: 'a pill, and a full touch target');
      expect(tester.getSize(no).height, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(tester.getTopLeft(send).dx, Space.m, reason: 'the first pill starts at the margin');
      expect(tester.getTopLeft(find.byKey(const Key('report-waiting'))).dy, greaterThan(tester.getBottomLeft(find.byKey(const Key('status-line'))).dy));
      expect(tester.getBottomLeft(send).dy, lessThanOrEqualTo(tester.getTopLeft(find.byKey(const Key('tabs-view'))).dy + 1), reason: 'the chats are under it');
    });

    testWidgets('"No thanks" takes it away for good, and nothing is handed to the phone', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final shown = await show(tester, scene.bench.app, waiting: kept);
      await tester.tap(find.text('No thanks'));
      await really(tester, pumpEventQueue);
      expect(find.text(waitingWords), findsNothing);
      expect(await scene.store.setting(Reports.settingKey), isNull);
      expect(shown.outside.shared, isEmpty);
      expect(find.byType(ReportScreen), findsNothing);
    });

    testWidgets('"Send report" shows the whole text first, and only "Send this text" hands it to the phone', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final shown = await show(tester, scene.bench.app, waiting: kept);
      await tester.tap(find.text('Send report'));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.byType(ReportScreen), findsOneWidget);
      expect(reportOnScreen(tester), kept, reason: 'the text as it was kept, every line of it');
      expect(
        find.text('This text is all that is sent. Stafett puts no messages, no names and no position in it, and you choose where it goes.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('report-did')), findsNothing, reason: 'the two lines to write are for a report by hand');
      expect(shown.outside.shared, isEmpty, reason: 'looking at it sends nothing');
      expect(await scene.store.setting(Reports.settingKey), isNull, reason: 'the answer took it away');
      await tester.tap(find.widgetWithText(FilledButton, 'Send this text'));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(shown.outside.shared, [(text: kept, subject: 'Stafett problem report', email: '')]);
      expect(find.byType(ReportScreen), findsNothing, reason: 'back at the list');
      expect(find.text(waitingWords), findsNothing);
    });

    testWidgets('going back from the text without sending: the line is gone all the same', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final shown = await show(tester, scene.bench.app, waiting: kept);
      await tester.tap(find.text('Send report'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(waitingWords), findsNothing);
      expect(shown.outside.shared, isEmpty);
    });

    testWidgets('a phone with nothing to send it with says so, and the text stays to be read', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final shown = await show(tester, scene.bench.app, waiting: kept);
      shown.outside.hasApp = false;
      await tester.tap(find.text('Send report'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('report-no-way')), findsNothing);
      await tester.tap(find.text('Send this text'));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.text('The phone found no app to send it with.'), findsOneWidget);
      expect(find.byType(ReportScreen), findsOneWidget);
    });

    testWidgets('it is on the welcome too, before any radio or chat', (tester) async {
      final app = await really(tester, () => AppState.open(NoLink(), MemoryChatStore(now: () => noon)));
      await show(tester, app, hasRadio: false, waiting: kept);
      expect(find.byKey(const Key('welcome')), findsOneWidget);
      expect(find.text(waitingWords), findsOneWidget);
      await tester.tap(find.text('No thanks'));
      await tester.pump();
      expect(find.text(waitingWords), findsNothing);
      expect(find.byKey(const Key('welcome')), findsOneWidget);
    });

    testWidgets('with no report kept there is no line', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app);
      expect(find.byKey(const Key('report-waiting')), findsNothing);
      expect(find.text('No thanks'), findsNothing);
    });
  });

  group('"Report a problem", behind the three dots', () {
    Future<Shown> open(WidgetTester tester, {bool withReports = true}) async {
      final scene = await really(tester, () => Scene.open());
      final shown = await show(tester, scene.bench.app, withReports: withReports);
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      return shown;
    }

    testWidgets('is in the menu, between the ticks and the licences', (tester) async {
      await open(tester);
      final entries = tester.widgetList<Text>(find.descendant(of: find.byType(PopupMenuItem<VoidCallback>), matching: find.byType(Text)));
      expect(entries.map((entry) => entry.data), ['Settings', 'What the ticks mean', 'Report a problem', 'Licences']);
    });

    testWidgets('is not there where nothing can be reported with', (tester) async {
      await open(tester, withReports: false);
      expect(find.text('Report a problem'), findsNothing);
      expect(find.text('Licences'), findsOneWidget);
    });

    testWidgets('the same text without an error, and what the person writes is in it as they type', (tester) async {
      final shown = await open(tester);
      await tester.tap(find.text('Report a problem'));
      await tester.pumpAndSettle();
      expect(find.byType(ReportScreen), findsOneWidget);
      expect(reportOnScreen(tester).split('\n'), [
        'Stafett problem report',
        'Time: 2026-12-03 ${noon.toUtc().hour.toString().padLeft(2, '0')}:00 UTC',
        'Stafett: 0.1.0 (1)',
        'Android: 14 (API 34)',
        'Phone: Acme Phone 7',
        'Radio: Heltec V3',
        'Radio firmware: v1.17.1 (14 Aug 2026)',
        '',
        'What I was doing: ',
        'What went wrong: ',
      ]);
      // Each question stands over its line, and is still there when the line is written.
      expect(tester.getBottomLeft(find.text('What were you doing?')).dy, lessThan(tester.getTopLeft(find.byKey(const Key('report-did'))).dy));
      expect(tester.getBottomLeft(find.text('What went wrong?')).dy, lessThan(tester.getTopLeft(find.byKey(const Key('report-happened'))).dy));
      await tester.enterText(find.byKey(const Key('report-did')), 'Opened the group');
      await tester.enterText(find.byKey(const Key('report-happened')), 'The list was empty');
      await tester.pump();
      expect(reportOnScreen(tester), endsWith('What I was doing: Opened the group\nWhat went wrong: The list was empty'));
      expect(find.text('What were you doing?'), findsOneWidget);
      expect(find.text('What went wrong?'), findsOneWidget);
      final onScreen = reportOnScreen(tester);
      await tester.tap(find.text('Send this text'));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(shown.outside.shared.single.text, onScreen, reason: 'what was on the screen is what is handed over');
      expect(find.byType(ReportScreen), findsNothing);
    });
  });

  group('no other radio heard', () {
    Future<(Scene, Shown)> connected(WidgetTester tester, {String? country = 'SE', ThemeMode mode = ThemeMode.light}) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      return (scene, await show(tester, scene.bench.app, country: country, mode: mode));
    }

    testWidgets('after 10 minutes connected: one calm sentence in the band under the header, and the link', (tester) async {
      final (_, shown) = await connected(tester);
      expect(find.byKey(const Key('no-radios')), findsNothing);
      await pass(tester, shown, const Duration(minutes: 9, seconds: 59));
      expect(find.byKey(const Key('no-radios')), findsNothing, reason: 'not before the 10 minutes are up');
      await pass(tester, shown, const Duration(seconds: 1));
      expect(find.text(noRadiosWords), findsOneWidget);
      final sentence = tester.widget<Text>(find.byKey(const Key('no-radios')));
      expect(sentence.style!.color, StafettColors.light.ink);
      expect(sentence.style!.fontSize, StafettType.meta.fontSize, reason: 'calm: smaller than the line over it');
      expect(sentence.style!.fontWeight, StafettType.regular);
      expect(tester.getTopLeft(find.byKey(const Key('no-radios'))).dy, greaterThanOrEqualTo(tester.getBottomLeft(find.byKey(const Key('status-line'))).dy));
      final link = find.widgetWithText(OutlinedButton, 'See where relays are');
      expect(tester.getSize(link).height, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(shown.outside.opened, isEmpty);
      await tester.tap(link);
      await tester.pump();
      expect(shown.outside.opened, [Uri.parse('https://meshcoresverige.se/en/')], reason: 'the site, and nothing after it');
    });

    testWidgets('in a country with no site of its own: the sentence, and the link goes to its MeshMapper area (NEWCOMER-APP-46)', (tester) async {
      final (_, shown) = await connected(tester, country: 'VN');
      await pass(tester, shown, const Duration(minutes: 10));
      expect(find.text(noRadiosWords), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'See where relays are'));
      await tester.pump();
      expect(shown.outside.opened, [Uri.parse('https://vina.meshmapper.net/')]);
    });

    testWidgets('it goes when a radio is heard', (tester) async {
      final (scene, shown) = await connected(tester);
      await pass(tester, shown, const Duration(minutes: 10));
      expect(find.byKey(const Key('no-radios')), findsOneWidget);
      await really(tester, () => scene.bench.hear(heardFrame(path: [0x4c], payload: [1, 2])));
      expect(find.byKey(const Key('no-radios')), findsNothing);
      expect(find.text('See where relays are'), findsNothing);
      expect(tester.widget<Text>(find.byKey(const Key('status-line'))).data, 'Connected · 1 relay nearby');
    });

    testWidgets('it can be closed, and is said again only after a radio was heard and none again for 10 minutes', (tester) async {
      final (scene, shown) = await connected(tester);
      await pass(tester, shown, const Duration(minutes: 10));
      await tester.tap(find.byKey(const Key('band-hide')));
      await tester.pump();
      expect(find.byKey(const Key('band')), findsNothing);
      await pass(tester, shown, const Duration(minutes: 20));
      expect(find.byKey(const Key('no-radios')), findsNothing, reason: 'closed is closed while nothing changed');
      await really(tester, () => scene.bench.hear(heardFrame(path: [0x4c], payload: [1, 2])));
      await really(tester, () => scene.bench.pass(const Duration(minutes: 30)));
      await pass(tester, shown, const Duration(minutes: 10));
      expect(find.text(noRadiosWords), findsOneWidget);
    });

    testWidgets('a report that waits comes first: one band at a time, and the hint follows the answer', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      final shown = await show(tester, scene.bench.app, waiting: kept);
      await pass(tester, shown, const Duration(minutes: 10));
      expect(find.byKey(const Key('band')), findsOneWidget);
      expect(find.byKey(const Key('report-waiting')), findsOneWidget);
      expect(find.byKey(const Key('no-radios')), findsNothing);
      await tester.tap(find.text('No thanks'));
      await tester.pump();
      expect(find.byKey(const Key('report-waiting')), findsNothing);
      expect(find.text(noRadiosWords), findsOneWidget);
    });

    testWidgets('a radio heard before the 10 minutes are up: it never shows', (tester) async {
      final (scene, shown) = await connected(tester);
      await pass(tester, shown, const Duration(minutes: 9));
      await really(tester, () => scene.bench.hear(heardFrame(path: [0x4c], payload: [1, 2])));
      await pass(tester, shown, const Duration(minutes: 5));
      expect(find.byKey(const Key('no-radios')), findsNothing);
    });

    testWidgets('a radio that is not connected does not say it: the status line says what is wrong', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      final shown = await show(tester, scene.bench.app);
      await pass(tester, shown, const Duration(minutes: 30));
      expect(find.byKey(const Key('no-radios')), findsNothing);
    });
  });

  group('the app as it starts', () {
    Future<ConversationsScreen> listOf(WidgetTester tester, {required String? country, Locale? phone}) async {
      if (phone != null) {
        tester.platformDispatcher.localeTestValue = phone;
        addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      }
      final rig = await openRig(tester, country: country);
      final outside = FakeOutside();
      final reports = await really(tester, () => Reports.start(rig.app.store, outside, radio: () => null, now: () => noon));
      await tester.pumpWidget(
        StafettShell(app: rig.app, link: rig.link, firstRun: rig.firstRun, reports: reports, outside: outside, now: () => noon),
      );
      await tester.pump();
      final list = tester.widget<ConversationsScreen>(find.byType(ConversationsScreen));
      expect(list.reports, same(reports));
      expect(list.outside, same(outside));
      return list;
    }

    testWidgets('hands the list the link of the country the first run goes by, in English for a phone that is not in Swedish', (tester) async {
      expect((await listOf(tester, country: 'SE')).mapLink, Uri.parse('https://meshcoresverige.se/en/'));
    });

    testWidgets('a phone in Swedish gets the Swedish front page', (tester) async {
      expect((await listOf(tester, country: 'SE', phone: const Locale('sv', 'SE'))).mapLink, Uri.parse('https://meshcoresverige.se/'));
    });

    testWidgets('a country with no site gets its MeshMapper area, and one with no area MeshMapper\'s front page', (tester) async {
      expect((await listOf(tester, country: 'NO')).mapLink, Uri.parse('https://no.meshmapper.net/'));
      expect((await listOf(tester, country: 'DE')).mapLink, Uri.parse('https://meshmapper.net/'));
    });
  });

  group('how it looks', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      Future<void> golden(WidgetTester tester, String name) =>
          expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/${name}_${mode.name}.png'));

      testWidgets('the list with a report that waits, and the text before it is sent, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.fiveConversations();
        await really(tester, () async {
          for (final repeater in [0x4c, 0x5a, 0x73]) {
            await scene.bench.hear(heardFrame(path: [repeater], payload: [1, 2]));
          }
        });
        await show(tester, scene.bench.app, waiting: kept, mode: mode);
        await golden(tester, 'list_report_waiting');
        await tester.tap(find.text('Send report'));
        await tester.pumpAndSettle();
        await golden(tester, 'report_preview');
      });

      testWidgets('a report by hand, with the two lines written, ${mode.name}', (tester) async {
        tolerateGoldenPixels(0.001);
        final scene = await really(tester, () => Scene.open());
        await show(tester, scene.bench.app, mode: mode);
        await tester.tap(find.byKey(const Key('menu')));
        await tester.pumpAndSettle();
        await golden(tester, 'menu_report');
        await tester.tap(find.text('Report a problem'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('report-did')), 'Opened the group #vandring');
        await tester.enterText(find.byKey(const Key('report-happened')), 'The newest messages were missing');
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await golden(tester, 'report_by_hand');
      });

      testWidgets('no other radio heard for 10 minutes, with the button to a map, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.fiveConversations();
        final shown = await show(tester, scene.bench.app, mode: mode);
        await pass(tester, shown, const Duration(minutes: 10));
        await golden(tester, 'list_no_radios_link');
      });
    }
  });
}
