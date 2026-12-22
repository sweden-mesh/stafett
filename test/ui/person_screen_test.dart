import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/person_notes.dart';
import 'package:stafett/src/ui/screens/chat_screen.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/screens/group_screen.dart';
import 'package:stafett/src/ui/screens/new_chat_screen.dart';
import 'package:stafett/src/ui/screens/person_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/sender_picture.dart';

import '../radio/support.dart';
import 'chat_screen_test.dart' show openChat, picturesInList, threeSenders;
import 'screens_test.dart' show openPeoplePicker, really, show, showPeople;
import 'support.dart';

/// Tall-7 Mobile with a position: 57.782614 north, 14.1619 east.
List<int> tallWithPlace() => contactFrame(seed: 80, name: tall, lat: 57782614, lon: 14161900);

/// What the app put on the phone's clipboard.
List<String> clipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
}

/// The direct chat with Karin, opened from the list, and then her page from the top bar.
Future<Scene> pageFromChat(WidgetTester tester, {ThemeMode mode = ThemeMode.light}) async {
  final scene = await really(tester, () => Scene.open());
  await scene.heardFrom(hillContact, 'Are you there?');
  await openChat(tester, scene, hill, mode: mode);
  await tester.tap(find.byKey(const Key('bar-person')));
  await tester.pumpAndSettle();
  return scene;
}

/// "New chat", and a long press on [name] in its people.
Future<Scene> pageFromPeople(WidgetTester tester, {Scene? scene, String name = tall, ThemeMode mode = ThemeMode.light}) async {
  final Scene shown = scene ?? await really<Scene>(tester, () => Scene.open());
  await show(tester, shown.bench.app, mode: mode);
  await showPeople(tester);
  await openPeoplePicker(tester, shown.bench.app, null);
  await tester.longPress(find.descendant(of: find.byType(NewChatScreen), matching: find.text(name)));
  await tester.pumpAndSettle();
  return shown;
}

String nameOnPage(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('person-name'))).data!;

void main() {
  setUpAll(loadFonts);

  group('where the page opens from', () {
    testWidgets('a tap on a direct chat\'s top bar; "Message <name>" goes back to that chat', (tester) async {
      await pageFromChat(tester);
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(nameOnPage(tester), hill);
      expect(
        find.descendant(of: find.byKey(const Key('person-messages')), matching: find.text('Message $hill')),
        findsOneWidget,
        reason: 'the words of the sheet about a group message\'s writer, as chat apps say it',
      );
      await tester.tap(find.byKey(const Key('person-messages')));
      await tester.pumpAndSettle();
      expect(find.byType(PersonScreen), findsNothing);
      expect(find.byType(ChatScreen), findsOneWidget, reason: 'the same chat, not a second one over it');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ConversationsScreen), findsOneWidget);
    });

    testWidgets('a group\'s top bar opens the group\'s page, not a person\'s', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      expect(find.byKey(const Key('bar-person')), findsNothing);
      await tester.tap(find.byKey(const Key('bar-group')));
      await tester.pumpAndSettle();
      expect(find.byType(PersonScreen), findsNothing);
      expect(find.byType(GroupScreen), findsOneWidget);
    });

    testWidgets('a long press on a person in "New chat"; "Message <name>" opens the chat with them', (tester) async {
      final scene = await pageFromPeople(tester);
      expect(nameOnPage(tester), tall);
      expect(find.descendant(of: find.byKey(const Key('person-messages')), matching: find.text('Message $tall')), findsOneWidget);
      await tester.tap(find.byKey(const Key('person-messages')));
      await tester.pumpAndSettle();
      expect(find.byType(PersonScreen), findsNothing);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text(tall)), findsOneWidget);
      expect((await scene.store.conversation(ConversationId.contact(tallContact)))!.title, tall);
    });

    testWidgets('a long press on a group sender\'s name, and on their picture', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text(lake));
      await tester.pumpAndSettle();
      expect(nameOnPage(tester), lake);
      await tester.tap(find.byKey(const Key('person-messages')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AppBar), matching: find.text(lake)), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('#vandring')), findsOneWidget, reason: 'back is the group');

      final pictures = tester.widgetList<SenderPicture>(picturesInList).toList();
      await tester.longPress(picturesInList.at(pictures.indexWhere((p) => p.name == tall)));
      await tester.pumpAndSettle();
      expect(nameOnPage(tester), tall);
    });

    testWidgets('a sender the radio knows by no name, or by two, has no page: a long press on the name is the message\'s', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts.add(contactFrame(seed: 200, name: hill))));
      await scene.heardOnChannel(trailSlot, '$hill: Which of us am I?');
      await scene.heardOnChannel(trailSlot, 'SE-XXX-Bog-A0A1: Hello');
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text(hill));
      await tester.pumpAndSettle();
      expect(find.byType(PersonScreen), findsNothing);
      expect(find.byKey(const Key('sheet-name')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('SE-XXX-Bog-A0A1'));
      await tester.pumpAndSettle();
      expect(find.byType(PersonScreen), findsNothing);
      expect(find.byKey(const Key('sheet-name')), findsOneWidget);
    });

    testWidgets('a swipe right goes back, as from a chat', (tester) async {
      await pageFromChat(tester);
      await tester.fling(find.byKey(const Key('person-place')), const Offset(200, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.byType(PersonScreen), findsNothing);
      expect(find.byType(ChatScreen), findsOneWidget);
    });
  });

  group('what the page shows', () {
    testWidgets('the position with three decimals, or that none was shared', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts[0] = tallWithPlace()));
      await pageFromPeople(tester, scene: scene);
      expect(tester.widget<Text>(find.byKey(const Key('person-place'))).data, '57.783, 14.162');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.longPress(find.descendant(of: find.byType(NewChatScreen), matching: find.text(lake)));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('person-place'))).data, 'No position shared');
    });

    testWidgets('a position on one line only, west or south, is still a position', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts[0] = contactFrame(seed: 80, name: tall, lon: -14161900)));
      await pageFromPeople(tester, scene: scene);
      expect(tester.widget<Text>(find.byKey(const Key('person-place'))).data, '0.000, -14.162');
    });

    testWidgets('the names their radio had before, with the day each changed; nothing for one with one name', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts[0] = contactFrame(seed: 80, name: 'Tall-6 Van')));
      await really(tester, () async {
        scene.bench.radio.contacts[0] = contactFrame(seed: 80, name: tall);
        await scene.bench.hear([0x80, ...key(80)]);
      });
      await pageFromPeople(tester, scene: scene);
      expect(nameOnPage(tester), tall);
      expect(find.text('Earlier names'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('person-earlier-name'))).data, 'Tall-6 Van, until 3 Dec');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.longPress(find.descendant(of: find.byType(NewChatScreen), matching: find.text(lake)));
      await tester.pumpAndSettle();
      expect(find.text('Earlier names'), findsNothing);
      expect(find.byKey(const Key('person-earlier-name')), findsNothing);
    });

    testWidgets('when they were last heard, in the words of the chat\'s top bar', (tester) async {
      await pageFromChat(tester);
      expect(tester.widget<Text>(find.byKey(const Key('person-heard'))).data, startsWith('Last heard'));
    });

    testWidgets('the whole address is under the fold, and "Copy the address" copies it', (tester) async {
      final copied = clipboard(tester);
      await pageFromChat(tester);
      expect(find.byKey(const Key('person-key')), findsNothing, reason: 'folded at first');
      await tester.tap(find.byKey(const Key('advanced')));
      await tester.pumpAndSettle();
      final hex = hillContact.publicKey.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      expect(tester.widget<Text>(find.byKey(const Key('person-key'))).data!.replaceAll(RegExp(r'\s'), ''), hex);
      await tester.tap(find.byKey(const Key('person-copy-key')));
      await tester.pumpAndSettle();
      expect(copied, [hex]);
      expect(find.byKey(const Key('person-key-copied')), findsOneWidget);
    });
  });

  group('the notes', () {
    testWidgets('kept on this phone: saved as typed, and there again when the page opens again', (tester) async {
      final scene = await pageFromChat(tester);
      final sent = scene.bench.link.sent.length;
      await tester.enterText(find.byKey(const Key('person-notes')), 'Lives by the lake.\nSolar radio on the roof.');
      await tester.pump();
      await really(tester, pumpEventQueue);
      expect(await PersonNotes.read(scene.store, hillContact.publicKey), 'Lives by the lake.\nSolar radio on the roof.');
      expect(scene.bench.link.sent.length, sent, reason: 'nothing is sent');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bar-person')));
      await tester.pumpAndSettle();
      await really(tester, pumpEventQueue);
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const Key('person-notes'))).controller!.text, 'Lives by the lake.\nSolar radio on the roof.');
    });

    testWidgets('each person has their own', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await really(tester, () => PersonNotes.write(scene.store, tallContact.publicKey, 'Drives the blue van.'));
      await pageFromPeople(tester, scene: scene, name: lake);
      await really(tester, pumpEventQueue);
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const Key('person-notes'))).controller!.text, '');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.longPress(find.descendant(of: find.byType(NewChatScreen), matching: find.text(tall)));
      await tester.pumpAndSettle();
      await really(tester, pumpEventQueue);
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const Key('person-notes'))).controller!.text, 'Drives the blue van.');
    });
  });

  group('two people with one name (NEWCOMER-APP-25)', () {
    // Karin (seed 1) is on the radio from the start; seed 200 is Kalle, who takes the name two days
    // later.
    final otherKarin = person(200, hill);

    Future<Scene> twoKarins(WidgetTester tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts.add(contactFrame(seed: 200, name: 'Kalle'))));
      await really(tester, () async {
        await scene.bench.pass(const Duration(days: 2));
        scene.bench.radio.contacts[4] = contactFrame(seed: 200, name: hill);
        await scene.bench.hear([0x80, ...key(200)]);
        await scene.heardFrom(hillContact, 'Are you there?');
        await scene.heardFrom(otherKarin, 'Who is asking?', time: 1700000300);
      });
      return scene;
    }

    Finder clashOf(Finder row) => find.descendant(of: row, matching: find.byKey(const Key('name-clash')));

    String clashWords(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('person-clash'))).data!;

    testWidgets('both are marked in the list, in "New chat" and in each chat\'s top bar; nobody else is', (tester) async {
      final scene = await twoKarins(tester);
      await show(tester, scene.bench.app);
      await showPeople(tester);
      expect(find.byKey(const Key('name-clash')), findsNWidgets(2), reason: 'the two chats with a Karin');
      expect(find.bySemanticsLabel(RegExp('Another person has the same name')), findsNWidgets(2));
      await openPeoplePicker(tester, scene.bench.app, null);
      final picks = find.descendant(of: find.byType(NewChatScreen), matching: find.byKey(const Key('name-clash')));
      expect(picks, findsNWidgets(2));
      expect(clashOf(find.ancestor(of: find.text(tall), matching: find.byType(InkWell)).first), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text(hill).at(i));
        await tester.pumpAndSettle();
        expect(clashOf(find.byType(AppBar)), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('the page says so: the first one had the name first and no other; the later one shows its earlier name and day', (tester) async {
      final scene = await twoKarins(tester);
      await show(tester, scene.bench.app);
      await showPeople(tester);
      await openPeoplePicker(tester, scene.bench.app, null);
      final karins = find.descendant(of: find.byType(NewChatScreen), matching: find.text(hill));
      final words = <String>[];
      for (var i = 0; i < 2; i++) {
        await tester.longPress(karins.at(i));
        await tester.pumpAndSettle();
        words.add(clashWords(tester));
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(words, unorderedEquals([
        'Another person your radio knows has the same name. This person has had no other name. This person had the name first.',
        'Another person your radio knows has the same name. Before, this person was called Kalle, until 5 Dec. '
            'Another person had the name first. This one took it later.',
      ]));
      await tester.longPress(find.descendant(of: find.byType(NewChatScreen), matching: find.text(lake)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('person-clash')), findsNothing, reason: 'nobody else has her name');
    });

    testWidgets('a rename ends it: the marks go by themselves', (tester) async {
      final scene = await twoKarins(tester);
      await show(tester, scene.bench.app);
      await showPeople(tester);
      expect(find.byKey(const Key('name-clash')), findsNWidgets(2));
      await really(tester, () async {
        scene.bench.radio.contacts[4] = contactFrame(seed: 200, name: 'Karin B');
        await scene.bench.hear([0x80, ...key(200)]);
      });
      await tester.pumpAndSettle();
      expect(find.text('Karin B'), findsOneWidget);
      expect(find.byKey(const Key('name-clash')), findsNothing);
      await tester.tap(find.text(hill));
      await tester.pumpAndSettle();
      expect(clashOf(find.byType(AppBar)), findsNothing);
    });

    testWidgets('one name written two ways (an invisible character) is the same name', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts.add(contactFrame(seed: 200, name: '$hill\u200B'))));
      await show(tester, scene.bench.app);
      await showPeople(tester);
      await openPeoplePicker(tester, scene.bench.app, null);
      expect(find.descendant(of: find.byType(NewChatScreen), matching: find.byKey(const Key('name-clash'))), findsNWidgets(2));
      await tester.longPress(find.descendant(of: find.byType(NewChatScreen), matching: find.text(hill)));
      await tester.pumpAndSettle();
      expect(clashWords(tester), endsWith('Both had the name when Stafett first saw them.'), reason: 'both first seen at the same start');
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('the later one\'s page, ${mode.name}', (tester) async {
        final scene = await twoKarins(tester);
        await show(tester, scene.bench.app, mode: mode);
        await showPeople(tester);
        await openPeoplePicker(tester, scene.bench.app, null);
        final karins = find.descendant(of: find.byType(NewChatScreen), matching: find.text(hill));
        for (var i = 0; i < 2; i++) {
          await tester.longPress(karins.at(i));
          await tester.pumpAndSettle();
          if (clashWords(tester).contains('Kalle')) break;
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/person_name_clash_${mode.name}.png'));
      });
    }
  });

  group('the star by the name (NEWCOMER-APP-49)', () {
    IconButton star(WidgetTester tester) => tester.widget<IconButton>(find.byKey(const Key('person-favourite')));

    Future<void> tapStar(WidgetTester tester, Scene scene) async {
      await tester.tap(find.byKey(const Key('person-favourite')));
      await really(tester, scene.bench.settle);
      await tester.pumpAndSettle();
    }

    testWidgets('beside the name; a tap makes the person a favourite on the radio, a second tap clears it', (tester) async {
      final scene = await pageFromChat(tester);
      expect(tester.getCenter(find.byKey(const Key('person-favourite'))).dy, closeTo(tester.getCenter(find.byKey(const Key('person-name'))).dy, Space.l));
      expect(star(tester).tooltip, 'Add to favourites');
      expect((star(tester).icon as Icon).icon, Icons.star_border);
      await tapStar(tester, scene);
      expect(star(tester).tooltip, 'Remove from favourites');
      expect((star(tester).icon as Icon).icon, Icons.star);
      expect(star(tester).isSelected, isTrue);
      expect(scene.bench.radio.contacts.singleWhere((c) => c[1] == 1)[34] & 0x01, 0x01, reason: 'the bit is on the radio');
      expect(await really(tester, () => scene.store.setting(AppState.favouritesKey)), isNull);
      await tapStar(tester, scene);
      expect((star(tester).icon as Icon).icon, Icons.star_border);
      expect(scene.bench.radio.contacts.singleWhere((c) => c[1] == 1)[34] & 0x01, 0);
    });

    testWidgets('a person the radio no longer has is a favourite on this phone', (tester) async {
      final scene = await pageFromChat(tester);
      await really(tester, () async {
        scene.bench.radio.contacts.removeWhere((c) => c[1] == 1);
        await scene.bench.hear([0x8F, ...key(1)]);
      });
      await tapStar(tester, scene);
      expect((star(tester).icon as Icon).icon, Icons.star);
      expect(await really(tester, () => scene.store.setting(AppState.favouritesKey)), ConversationId.contact(hillContact).value);
    });
  });

  group('how the page looks', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('with a position, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts[0] = tallWithPlace()));
        await really(tester, () => PersonNotes.write(scene.store, tallContact.publicKey, 'Drives the blue van. Usually at the shelter on Sundays.'));
        await pageFromPeople(tester, scene: scene, mode: mode);
        await really(tester, pumpEventQueue);
        await tester.pump();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/person_place_${mode.name}.png'));
      });

      testWidgets('with no position, the fold open, ${mode.name}', (tester) async {
        await pageFromChat(tester, mode: mode);
        await tester.tap(find.byKey(const Key('advanced')));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/person_no_place_${mode.name}.png'));
      });
    }
  });
}
