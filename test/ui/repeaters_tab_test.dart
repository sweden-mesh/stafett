import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/ui/screens/repeaters_list.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';

import '../radio/support.dart';
import 'first_run_support.dart';
import 'my_radio_service_test.dart' show changed, kept;
import 'support.dart';

Contact contact(int seed, String name, {int type = 2, int pathLength = 0xFF, int lastAdvert = 1700000000, int? lastModified}) =>
    Contact.parse(Uint8List.fromList(contactFrame(seed: seed, name: name, type: type, pathLength: pathLength, lastAdvert: lastAdvert, lastModified: lastModified ?? lastAdvert)));

/// The third tab (NEWCOMER-APP-27): repeaters, rooms and sensors, the one heard last first.
void main() {
  setUpAll(loadFonts);

  group('the rows', () {
    final person = contact(1, 'Karin', type: 1, lastAdvert: 1700000900);
    final mast = contact(2, 'SE-JKG-Söder', lastAdvert: 1700000100);
    final room = contact(3, 'Rabbitwalker BBS', type: 3, pathLength: 2, lastAdvert: 1700000500);
    final sensor = contact(4, 'Väder Bråneryd', type: 4, lastAdvert: 1700000300);
    final near = contact(5, 'SE-JKG-Hästskon', pathLength: 0, lastAdvert: 1700000500);

    test('every contact but a person\'s, the one heard last first, ties in the radio\'s order', () {
      expect(repeatersNamed([person, mast, room, sensor, near], '', noon), [room, near, sensor, mast]);
    });

    test('a repeater whose own clock is wrong is placed by when your radio heard it', () {
      final lost = contact(6, 'SE-JKG-Granarp', lastAdvert: 1600000000, lastModified: 1700000900);
      final ahead = contact(7, 'SE-JKG-Kilallen', lastAdvert: 1900000000, lastModified: 1700000200);
      expect(repeatersNamed([mast, ahead, near, lost], '', noon), [lost, near, ahead, mast]);
    });

    test('what is typed narrows them by name, in any case', () {
      expect(repeatersNamed([person, mast, room, sensor, near], ' se-jkg ', noon), [near, mast]);
      expect(repeatersNamed([person, mast], 'karin', noon), isEmpty);
    });

    test('the way: direct, through so many radios, or not known', () {
      expect(routeWords(near), 'Direct · your radio hears it');
      expect(routeWords(room), 'Through 2 relays');
      expect(routeWords(contact(6, 'x', pathLength: 1)), 'Through 1 relay');
      expect(routeWords(contact(6, 'x', pathLength: 0x41)), 'Through 1 relay', reason: 'two bytes a hop, one hop');
      expect(routeWords(mast), 'Way not known yet');
    });

    test('a room and a sensor are labelled, a repeater is not', () {
      expect(repeaterLabel(ContactType.room), 'room');
      expect(repeaterLabel(ContactType.sensor), 'sensor');
      expect(repeaterLabel(ContactType.repeater), isNull);
    });
  });

  Future<Rig> openTab(WidgetTester tester, {ThemeMode mode = ThemeMode.light, double textScale = 1}) async {
    final rig = (await tester.runAsync(() => Rig.open(kept: kept)))!;
    final now = noon.millisecondsSinceEpoch ~/ 1000;
    rig.radio.rest.contacts = [
      contactFrame(seed: 1, name: hill, lastAdvert: now - 60, lastModified: now - 60),
      contactFrame(seed: 2, name: 'SE-JKG-Hästskon', type: 2, pathLength: 0, lastAdvert: now - 600, lastModified: now - 600),
      contactFrame(seed: 3, name: 'Rabbitwalker BBS', type: 3, pathLength: 2, lastAdvert: now - 9000, lastModified: now - 9000),
      contactFrame(seed: 4, name: 'Väder Bråneryd', type: 4, lastAdvert: now - 90000, lastModified: now - 90000),
      contactFrame(seed: 5, name: 'SE-JKG-Söder', type: 2, pathLength: 1, lastAdvert: now - 3000, lastModified: now - 3000),
    ];
    await tester.runAsync(() => rig.app.setShowsRepeaters(true));
    await showShell(tester, rig, mode: mode, textScale: textScale);
    await tester.tap(find.byKey(const Key('tab-2')));
    await changed(tester);
    // The plus button goes with its own short exit.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    return rig;
  }

  testWidgets('no repeater heard yet: the empty tab says how an owner starts (NEWCOMER-APP-59)', (tester) async {
    final rig = (await tester.runAsync(() => Rig.open(kept: kept)))!;
    rig.radio.rest.contacts = [contactFrame(seed: 1, name: hill)];
    await tester.runAsync(() => rig.app.setShowsRepeaters(true));
    await showShell(tester, rig);
    await tester.tap(find.byKey(const Key('tab-2')));
    await changed(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('empty-repeaters'))).data,
      'No repeaters yet. Your radio lists each one it hears. To check your own, open it here, log in as owner, then check its settings.',
    );
  });

  group('off until switched on (NEWCOMER-APP-51)', () {
    testWidgets('a new install has Groups and People only', (tester) async {
      final rig = (await tester.runAsync(() => Rig.open(kept: kept)))!;
      await showShell(tester, rig);
      expect(find.byKey(const Key('tab-0')), findsOneWidget);
      expect(find.byKey(const Key('tab-1')), findsOneWidget);
      expect(find.byKey(const Key('tab-2')), findsNothing);
      expect(find.text('Repeaters'), findsNothing);
      await tester.tap(find.byKey(const Key('tab-1')));
      await changed(tester);
      await tester.drag(find.byKey(const Key('tabs-view')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(tester.getSemantics(find.byKey(const Key('tab-1'))), isSemantics(isSelected: true, isButton: true), reason: 'no list past People');
    });

    testWidgets('switched on, the tab is there at once', (tester) async {
      final rig = (await tester.runAsync(() => Rig.open(kept: kept)))!;
      await showShell(tester, rig);
      await tester.runAsync(() => rig.app.setShowsRepeaters(true));
      await changed(tester);
      expect(find.byKey(const Key('tab-2')), findsOneWidget);
    });

    testWidgets('switched off while it is in view, Groups is', (tester) async {
      final rig = await openTab(tester);
      await tester.runAsync(() => rig.app.setShowsRepeaters(false));
      await changed(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('tab-2')), findsNothing);
      expect(find.byKey(const Key('repeater-SE-JKG-Söder')), findsNothing);
      expect(find.byKey(const Key('new-chat')), findsOneWidget, reason: 'the button is on Groups only');
      expect(tester.getSemantics(find.byKey(const Key('tab-0'))), isSemantics(isSelected: true, isButton: true));
      expect(tester.widget<PageView>(find.byKey(const Key('tabs-view'))).controller!.page, 0, reason: 'the Groups list is in view');
    });
  });

  testWidgets('at twice the text size a sensor keeps its name, and the tab its whole word', (tester) async {
    await openTab(tester, textScale: 2);
    expect(tester.getSize(find.text('Väder Bråneryd')).width, greaterThan(80));
    expect(tester.getRect(find.text('sensor')).top, greaterThanOrEqualTo(tester.getRect(find.text('Väder Bråneryd')).bottom));
    final tab = tester.getRect(find.byKey(const Key('tab-2')));
    final word = tester.getRect(find.descendant(of: find.byKey(const Key('tab-2')), matching: find.text('Repeaters')));
    expect(word.left >= tab.left && word.right <= tab.right, isTrue);
    expect(tester.renderObject<RenderParagraph>(find.descendant(of: find.byKey(const Key('tab-2')), matching: find.byType(RichText)).last).didExceedMaxLines, isFalse);
  });

  testWidgets('the tab lists the repeaters, the room and the sensor, with no button to add one', (tester) async {
    await openTab(tester);
    expect(find.text('Repeaters'), findsOneWidget);
    for (final name in ['SE-JKG-Hästskon', 'SE-JKG-Söder', 'Rabbitwalker BBS', 'Väder Bråneryd']) {
      expect(find.byKey(Key('repeater-$name')), findsOneWidget, reason: name);
    }
    expect(find.byKey(const Key('repeater-$hill')), findsNothing, reason: 'a person is in People');
    expect(find.text('room'), findsOneWidget);
    expect(find.text('sensor'), findsOneWidget);
    expect(find.text('Direct · your radio hears it'), findsOneWidget);
    expect(find.byKey(const Key('new-chat')), findsNothing);
    final top = tester.getTopLeft(find.byKey(const Key('repeater-SE-JKG-Hästskon'))).dy;
    final next = tester.getTopLeft(find.byKey(const Key('repeater-SE-JKG-Söder'))).dy;
    expect(top, lessThan(next), reason: 'heard last first');
  });

  // At the phone's largest text both of these were "SE-JKG-...".
  for (final textScale in [1.0, 1.5, 2.0]) {
    testWidgets('names that begin alike can be told apart, text $textScale', (tester) async {
      await openTab(tester, textScale: textScale);
      for (final name in ['SE-JKG-Hästskon', 'SE-JKG-Söder']) {
        expect(tester.renderObject<RenderParagraph>(find.descendant(of: find.byKey(Key('repeater-$name')), matching: find.text(name))).didExceedMaxLines, isFalse, reason: name);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the time is beside the name', (tester) async {
    await openTab(tester);
    expect(find.text('11:10'), findsOneWidget);
    expect(find.text('Through 1 relay'), findsOneWidget);
  });

  testWidgets('at the largest text the time goes under the name, before the way', (tester) async {
    await openTab(tester, textScale: 2);
    expect(find.text('11:10'), findsNothing);
    expect(find.text('11:10 · Through 1 relay'), findsOneWidget);
  });

  Future<void> showRow(WidgetTester tester, Contact of, double textScale) async {
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: StafettTheme.light,
        home: MediaQuery(
          data: MediaQueryData(size: const Size(390, 844), textScaler: TextScaler.linear(textScale)),
          child: Material(child: RepeaterRow(of, now: noon, onTap: () {})),
        ),
      ),
    );
  }

  testWidgets('a repeater with no time is listed without one, at both text sizes', (tester) async {
    for (final textScale in [1.0, 2.0]) {
      await showRow(tester, contact(7, 'SE-JKG-Granarp', lastAdvert: 0), textScale);
      final words = [for (final text in tester.widgetList<Text>(find.byType(Text))) text.data];
      expect(words, ['SE-JKG-Granarp', 'Way not known yet'], reason: 'text $textScale');
    }
  });

  testWidgets('the row\'s time is when your radio heard the repeater, not what the repeater\'s clock says', (tester) async {
    final heard = noon.millisecondsSinceEpoch ~/ 1000 - 600;
    await showRow(tester, contact(7, 'SE-JKG-Granarp', lastAdvert: 1717200000, lastModified: heard), 1);
    expect(find.text('1 Jun 2024'), findsNothing);
    expect(find.textContaining('11:50'), findsOneWidget);
  });

  testWidgets('at the largest text nothing in a row is cut, with the longest name a radio keeps', (tester) async {
    // 31 characters: the radio's field holds 32 bytes, the last one a zero.
    await showRow(tester, contact(7, 'SE-JKG-Forserum-MobilRp-Norra-7', type: 4), 2);
    for (final line in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
      expect(line.didExceedMaxLines, isFalse, reason: line.text.toPlainText());
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('People lists chats with people only: a chat with a room is not there', (tester) async {
    final rig = await openTab(tester);
    final room = contact(3, 'Rabbitwalker BBS', type: 3);
    final person = contact(1, hill, type: 1);
    await tester.runAsync(() async {
      await rig.store.keepConversation(ConversationId.contact(room), title: room.name);
      await rig.store.keepConversation(ConversationId.contact(person), title: person.name);
    });
    await tester.tap(find.byKey(const Key('tab-1')));
    await changed(tester);
    expect(find.text(hill), findsOneWidget);
    expect(find.text('Rabbitwalker BBS'), findsNothing);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how it looks, ${mode.name}', (tester) async {
      await openTab(tester, mode: mode);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeaters_tab_${mode.name}.png'));
    });
  }
}
