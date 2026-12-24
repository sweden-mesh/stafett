import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/group_notes.dart';
import 'package:stafett/src/ui/screens/chat_screen.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/screens/group_code_screen.dart';
import 'package:stafett/src/ui/screens/group_screen.dart';
import 'package:stafett/src/ui/screens/new_chat_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/widgets/group_region_sheet.dart';

import '../radio/support.dart';
import 'chat_screen_test.dart' show openChat, rowOf, threeSenders, trailId;
import 'person_screen_test.dart' show clipboard;
import 'screens_test.dart' show newChatButton, really, show;
import 'support.dart';

/// An invented key: no real group's.
final familyKey = List<int>.generate(16, (i) => i);

/// The page of the group called [title], from its chat's top bar.
Future<void> openPage(WidgetTester tester, Scene scene, String title, {ThemeMode mode = ThemeMode.light, double textScale = 1}) async {
  await openChat(tester, scene, title, mode: mode, textScale: textScale);
  await tester.tap(find.byKey(const Key('bar-group')));
  await tester.pumpAndSettle();
  expect(find.byType(GroupScreen), findsOneWidget);
}

/// MeshCore's own Public group, with the key every radio has.
final meshPublic = ChannelSlot.parse(Uint8List.fromList(channelFrame(0, 'Public', secret: ChannelSlot.publicGroupSecret)));

/// A radio with the private group "Family" and MeshCore's own Public, and a message in Family.
Future<Scene> withFamily(WidgetTester tester) async {
  final radio = meshRadio()
    ..slots[0] = channelFrame(0, 'Public', secret: ChannelSlot.publicGroupSecret)
    ..slots[1] = channelFrame(1, 'Family', secret: familyKey);
  final scene = await really(tester, () => Scene.open(radio: radio));
  final family = scene.bench.app.channels.inUse.firstWhere((s) => s.name == 'Family');
  await scene.heardOnChannel(family, '$lake: Dinner at six');
  return scene;
}

Future<void> tapOn(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await really(tester, pumpEventQueue);
  await tester.pumpAndSettle();
}

String wordsOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  setUpAll(loadFonts);

  group('where the page opens from', () {
    testWidgets('a tap on the top bar of every kind of group: by name, MeshCore\'s Public, and private', (tester) async {
      final scene = await withFamily(tester);
      await threeSenders(scene);
      await scene.heardOnChannel(meshPublic, '$hill: Morning');
      for (final (title, open) in [('#vandring', true), ('Public', true), ('Family', false)]) {
        await openPage(tester, scene, title);
        expect(wordsOf(tester, 'group-name'), title);
        expect(find.byKey(const Key('group-open')), open ? findsOneWidget : findsNothing, reason: title);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a group open to anyone says so in plain words, and the way back is the chat', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      expect(wordsOf(tester, 'group-open'), 'Anyone who knows the group\'s name can join it and read what is written here.');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
    });
  });

  group('the region', () {
    testWidgets('the row says the region in use and opens "Region for this group"; a choice there is on the row after', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      expect(wordsOf(tester, 'group-page-region-words'), 'In use now: none, the same as the app.');
      await tapOn(tester, 'group-page-region');
      expect(find.byType(GroupRegionSheet), findsOneWidget);
      await tester.tap(find.byKey(const Key('group-region-none')));
      await tester.pump();
      await tester.tapAt(const Offset(195, 20));
      await tester.pumpAndSettle();
      expect(find.byType(GroupRegionSheet), findsNothing);
      expect(wordsOf(tester, 'group-page-region-words'), 'In use now: none, chosen by you.');
    });
  });

  group('the notes', () {
    testWidgets('are kept for this group only, on this phone, and are there when the page opens again', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      final sent = scene.bench.link.sent.length;
      await openPage(tester, scene, '#vandring');
      await tester.enterText(find.byKey(const Key('group-notes')), 'Meet at the second bridge');
      await really(tester, pumpEventQueue);
      expect(await GroupNotes.read(scene.store, trailId), 'Meet at the second bridge');
      expect(await GroupNotes.read(scene.store, ConversationId.channel(publicSlot)), '');
      expect(scene.bench.link.sent, hasLength(sent), reason: 'nothing is sent');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bar-group')));
      await tester.pumpAndSettle();
      await really(tester, pumpEventQueue);
      await tester.pump();
      expect(find.text('Meet at the second bridge'), findsOneWidget);
    });

    testWidgets('notes of nothing but spaces are no notes', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      await tester.enterText(find.byKey(const Key('group-notes')), 'x');
      await really(tester, pumpEventQueue);
      await tester.enterText(find.byKey(const Key('group-notes')), '   ');
      await really(tester, pumpEventQueue);
      expect(await scene.store.setting(GroupNotes.settingKey(trailId)), isNull);
    });
  });

  group('mute', () {
    testWidgets('asks for how long: 1, 4, 8 or 24 hours, or until unmuted; each mutes until then', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      expect(wordsOf(tester, 'group-mute-words'), 'A notification comes with each new message.');
      for (final (key, until, words) in [
        ('mute-1', noon.add(const Duration(hours: 1)), 'Muted until 13:00.'),
        ('mute-4', noon.add(const Duration(hours: 4)), 'Muted until 16:00.'),
        ('mute-8', noon.add(const Duration(hours: 8)), 'Muted until 20:00.'),
        ('mute-24', noon.add(const Duration(hours: 24)), 'Muted until tomorrow at 12:00.'),
        ('mute-forever', null, 'Muted until you unmute it.'),
      ]) {
        await tapOn(tester, 'group-mute');
        expect(find.text('Mute for how long?'), findsOneWidget);
        expect(find.text('For 1 hour'), findsOneWidget);
        expect(find.text('For 4 hours'), findsOneWidget);
        expect(find.text('Until I unmute it'), findsOneWidget);
        await tapOn(tester, key);
        final kept = (await scene.store.conversation(trailId))!;
        expect(kept.muted, isTrue, reason: key);
        expect(kept.mutedUntil, until, reason: key);
        expect(wordsOf(tester, 'group-mute-words'), words);
        expect(find.descendant(of: find.byKey(const Key('group-mute')), matching: find.text('Unmute')), findsOneWidget);
        await tapOn(tester, 'group-mute');
        expect((await scene.store.conversation(trailId))!.muted, isFalse, reason: 'Unmute');
        expect(wordsOf(tester, 'group-mute-words'), 'A notification comes with each new message.');
      }
    });

    testWidgets('"Cancel" mutes nothing', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      await tapOn(tester, 'group-mute');
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect((await scene.store.conversation(trailId))!.muted, isFalse);
    });

    testWidgets('a mute whose end has passed is off by itself: the page and the chat\'s mark say so', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      await tapOn(tester, 'group-mute');
      await tapOn(tester, 'mute-1');
      expect(find.byType(MutedMark), findsNothing, reason: 'the page has no bar mark');
      scene.time = noon.add(const Duration(hours: 1));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await really(tester, () => scene.store.keepConversation(trailId, title: '#vandring'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: rowOf('#vandring'), matching: find.byType(MutedMark)), findsNothing);
      expect((await scene.store.conversation(trailId))!.muted, isFalse);
    });

    testWidgets('the three dots\' "Mute" asks the same, and mutes for the hours chosen', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mute'));
      await tester.pumpAndSettle();
      await tapOn(tester, 'mute-4');
      expect((await scene.store.conversation(trailId))!.mutedUntil, noon.add(const Duration(hours: 4)));
      expect(find.descendant(of: find.byType(AppBar), matching: find.byType(MutedMark)), findsOneWidget);
    });
  });

  group('invite someone', () {
    testWidgets('a group by name: tell them its name; no code and no link', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      expect(wordsOf(tester, 'group-share-name'), 'Tell them the group\'s name: #vandring');
      expect(find.byKey(const Key('group-page-code')), findsNothing);
      expect(find.byKey(const Key('group-link-copy')), findsNothing);
      expect(find.byKey(const Key('group-one-radio')), findsNothing, reason: 'a group by name goes to every radio');
    });

    testWidgets('a private group: its QR code, and its link to copy', (tester) async {
      final copied = clipboard(tester);
      final scene = await withFamily(tester);
      await openPage(tester, scene, 'Family');
      expect(find.byKey(const Key('group-share-name')), findsNothing);
      await tapOn(tester, 'group-link-copy');
      expect(copied, ['meshcore://channel/add?name=Family&secret=000102030405060708090a0b0c0d0e0f']);
      expect(wordsOf(tester, 'group-link-copied'), 'Copied.');
      await tapOn(tester, 'group-page-code');
      expect(tester.widget<GroupCodeScreen>(find.byType(GroupCodeScreen)).group.link, copied.single);
    });

    testWidgets('at twice the text size "Copy the group\'s link" stays on the screen', (tester) async {
      final scene = await withFamily(tester);
      await openPage(tester, scene, 'Family', textScale: 2);
      await tester.scrollUntilVisible(find.byKey(const Key('group-link-copy')), 200, scrollable: find.byType(Scrollable).first);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(const Key('group-link-copy'))).right, lessThanOrEqualTo(390));
    });

    testWidgets('a private group says it stays on this radio (NEWCOMER-APP-55)', (tester) async {
      final scene = await withFamily(tester);
      await openPage(tester, scene, 'Family');
      expect(
        wordsOf(tester, 'group-one-radio'),
        'A private group stays on this radio only. Groups anyone can join by name are added to every radio you connect.',
      );
    });
  });

  group('archive and delete', () {
    testWidgets('"Archive" takes the group out of the Groups list, leaves it on the radio, and a new message brings it back', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      final sent = scene.bench.link.sent.length;
      await tapOn(tester, 'group-archive');
      expect(find.byType(GroupScreen), findsNothing);
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.text('#vandring'), findsNothing);
      expect(rowOf('Public'), findsOneWidget, reason: 'the other groups stay');
      final kept = (await scene.store.conversation(trailId))!;
      expect(kept.archived, isTrue);
      expect(await scene.store.messages(trailId), hasLength(6), reason: 'its messages are kept');
      expect(scene.bench.link.sent, hasLength(sent), reason: 'nothing is said to the radio');
      expect(scene.bench.app.channels.inUse.map((slot) => slot.name), contains('#vandring'));
      await really(tester, () => scene.bench.receive(channelMessageFrame(channel: 2, text: '$lake: Anyone still up there?', time: 1700009000)));
      await tester.pumpAndSettle();
      expect(rowOf('#vandring'), findsOneWidget);
      expect((await scene.store.conversation(trailId))!.archived, isFalse);
    });

    testWidgets('an archived group is listed first under the Groups plus, and a tap brings it back and opens it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      await tapOn(tester, 'group-archive');
      await tester.tap(newChatButton);
      await tester.pumpAndSettle();
      expect(find.byType(NewChatScreen), findsOneWidget);
      final archived = find.byKey(Key('archived-$trailId'));
      expect(archived, findsOneWidget);
      expect(find.byKey(Key('archived-${ConversationId.channel(publicSlot)}')), findsNothing, reason: 'only the archived ones');
      expect(find.text('Archived'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Archived')).dy, lessThan(tester.getTopLeft(find.text('Join a group by name')).dy));
      await tester.tap(archived);
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect((await scene.store.conversation(trailId))!.archived, isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(rowOf('#vandring'), findsOneWidget);
    });

    testWidgets('a group by name brought back from the archive is put on the radio again (NEWCOMER-APP-55)', (tester) async {
      final testSlot = ChannelSlot.parse(Uint8List.fromList(channelFrame(1, '#test', secret: sha256.convert(utf8.encode('#test')).bytes.sublist(0, 16))));
      final testId = ConversationId.channel(testSlot);
      final scene = await really(tester, () async {
        final scene = await Scene.open(connect: false, radio: meshRadio()..slots = {0: channelFrame(0, 'Public', secret: publicSecret)});
        await scene.store.keepConversation(testId, title: '#test');
        await scene.store.setArchived(testId, archived: true);
        await scene.bench.app.connect();
        await scene.bench.settle();
        return scene;
      });
      expect(scene.bench.app.channels.inUse.map((slot) => slot.name), ['Public'], reason: 'an archived group is not put on a radio');
      await show(tester, scene.bench.app, people: false);
      await tester.tap(newChatButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('archived-$testId')));
      for (var i = 0; i < 4; i++) {
        await really(tester, pumpEventQueue);
        await tester.pumpAndSettle();
      }
      expect(scene.bench.app.channels.inUse.map((slot) => slot.name), ['Public', '#test']);
    });

    testWidgets('archiving the only group leaves the Groups list empty, and its "Open" brings the group back', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..slots = {2: channelFrame(2, '#vandring', secret: trailSecret)}));
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      await tapOn(tester, 'group-archive');
      expect(find.text('No group chats yet.\nSay hello in the group #vandring.'), findsOneWidget);
      await tester.tap(find.text('Open #vandring'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect((await scene.store.conversation(trailId))!.archived, isFalse);
    });

    testWidgets('"Delete chat" asks first; "Cancel" keeps it, yes deletes it, from the radio too (NEWCOMER-APP-55)', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openPage(tester, scene, '#vandring');
      await tapOn(tester, 'group-delete');
      expect(find.text('Delete this chat?'), findsOneWidget);
      expect(
        wordsOf(tester, 'delete-what'),
        'The chat and its messages are removed from this phone and from your radio. Your other radios lose the group the next time they connect. You can add it again under Add a group.',
      );
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(GroupScreen), findsOneWidget);
      expect(await scene.store.conversation(trailId), isNotNull);
      await tapOn(tester, 'group-delete');
      await tapOn(tester, 'delete-yes');
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.byType(ChatScreen), findsNothing);
      expect(await scene.store.conversation(trailId), isNull);
      // The radio's part is AppState's (app_state_test): here, that it was asked for.
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(await really(tester, () => scene.store.setting(AppState.deletedGroupsKey)), trailId.value);
    });
  });

  group('how the page looks', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('a group by name, muted for 4 hours, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await threeSenders(scene);
        await scene.store.setMuted(trailId, muted: true, until: noon.add(const Duration(hours: 4)));
        await openPage(tester, scene, '#vandring', mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/group_page_${mode.name}.png'));
      });

      testWidgets('a private group, scrolled to its invitation and archive, ${mode.name}', (tester) async {
        final scene = await withFamily(tester);
        await openPage(tester, scene, 'Family', mode: mode);
        await tester.scrollUntilVisible(
          find.byKey(const Key('group-delete')),
          200,
          scrollable: find.descendant(of: find.byType(GroupScreen), matching: find.byType(Scrollable)).first,
        );
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/group_page_private_${mode.name}.png'));
      });
    }
  });
}
