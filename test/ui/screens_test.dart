import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/no_link.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/screens/chat_screen.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/screens/new_chat_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/delivery_mark.dart';

import '../radio/support.dart';
import 'support.dart';

const cmdSetChannel = 32;

/// Runs what needs the real event loop (the bench waits on it), then lets the screen catch up.
Future<T> really<T>(WidgetTester tester, Future<T> Function() work) async {
  final result = await tester.runAsync(work);
  await tester.pump();
  await tester.pump();
  return result as T;
}

/// Presses "Join" and waits for the radio's answers, which come on the real event loop.
Future<void> pressJoin(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(OutlinedButton, 'Join'));
  for (var i = 0; i < 3; i++) {
    await really(tester, pumpEventQueue);
  }
  await tester.pumpAndSettle();
}

Future<void> show(
  WidgetTester tester,
  AppState app, {
  bool hasRadio = true,
  VoidCallback? onPairRadio,
  VoidCallback? onOpenRadio,
  ThemeMode mode = ThemeMode.light,
}) async {
  phone(tester);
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
        onPairRadio: onPairRadio,
        onOpenRadio: onOpenRadio,
        now: () => noon,
        useInheritedMediaQuery: true,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

String statusLine(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('status-line'))).data!;

Future<AppState> noRadioApp(WidgetTester tester) =>
    really(tester, () => AppState.open(NoLink(), MemoryChatStore(now: () => noon)));

void main() {
  setUpAll(loadFonts);

  group('with no radio', () {
    testWidgets('the list is empty, says what the app needs, and offers the pairing', (tester) async {
      var pairings = 0;
      await show(tester, await noRadioApp(tester), hasRadio: false, onPairRadio: () => pairings++);
      expect(statusLine(tester), 'No radio yet. Tap to pair one.');
      expect(find.text('Stafett sends messages through a MeshCore radio. Switch yours on and keep it close to the phone.'), findsOneWidget);
      expect(find.text('New chat'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Pair a radio'));
      expect(pairings, 1);
      await tester.tap(find.byKey(const Key('status-line')));
      expect(pairings, 2, reason: 'the status line opens the pairing too');
    });

    testWidgets('while there is no pairing to open, nothing offers it', (tester) async {
      await show(tester, await noRadioApp(tester), hasRadio: false);
      expect(statusLine(tester), 'No radio yet.');
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('conversations the store holds are still listed', (tester) async {
      final app = await noRadioApp(tester);
      await app.store.keepConversation(ConversationId.channel(publicSlot), title: 'Public');
      await show(tester, app, hasRadio: false);
      expect(find.text('Public'), findsOneWidget);
      expect(find.text('No messages yet'), findsOneWidget);
    });
  });

  group('the status line on the screen', () {
    testWidgets('follows the radio: connecting, connected, repeaters heard, out of reach', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await show(tester, scene.bench.app);
      expect(statusLine(tester), 'Not connected.');

      await really(tester, () async {
        await scene.bench.app.connect();
        await scene.bench.settle();
      });
      expect(statusLine(tester), 'Connected. No repeaters heard yet.');

      await really(tester, () => scene.bench.hear(heardFrame(path: [0x4c], payload: [1, 2])));
      expect(statusLine(tester), 'Connected. 1 repeater heard.');
      await really(tester, () => scene.bench.hear(heardFrame(path: [0x5a], payload: [1, 2])));
      expect(statusLine(tester), 'Connected. 2 repeaters heard.');

      await really(tester, () => scene.bench.pass(const Duration(minutes: 30)));
      expect(statusLine(tester), 'Connected. No repeaters heard yet.');

      await really(tester, () async {
        scene.bench.link.drop(LinkFault.outOfRange);
        await scene.bench.settle();
      });
      expect(statusLine(tester), 'Radio out of reach. Trying again.');
    });

    testWidgets('a fault is bold, in the warning colour, with the struck bar before it; a plain line is not', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app);
      var line = tester.widget<Text>(find.byKey(const Key('status-line')));
      expect(line.style!.color, StafettColors.light.ink);
      expect(line.style!.fontWeight, StafettType.regular);
      expect(find.byType(DeliveryMark), findsNothing);

      await really(tester, () async {
        scene.bench.link.drop(LinkFault.bluetoothOff);
        await scene.bench.settle();
      });
      line = tester.widget<Text>(find.byKey(const Key('status-line')));
      expect(line.data, 'Bluetooth is off.');
      expect(line.style!.color, StafettColors.light.warning);
      expect(line.style!.fontWeight, StafettType.bold);
      expect(tester.widget<DeliveryMark>(find.byType(DeliveryMark)).state, DeliveryState.failed);
    });

    testWidgets('a tap opens "My radio" when there is one to open', (tester) async {
      final scene = await really(tester, () => Scene.open());
      var opened = 0;
      await show(tester, scene.bench.app, onOpenRadio: () => opened++);
      await tester.tap(find.byKey(const Key('status-line')));
      expect(opened, 1);
    });

    testWidgets('the line is one line, and the header is at least a thumb high', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app);
      expect(tester.getSize(find.byKey(const Key('status-line'))).height, 20);
      expect(tester.getSize(find.byType(AppBar)).height, greaterThanOrEqualTo(Shape.touch));
    });
  });

  group('the conversations list', () {
    testWidgets('with a radio and no conversations: one sentence and "New chat"', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app);
      expect(find.text('No chats yet. Write to someone your radio has heard, or on a channel.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'New chat'), findsOneWidget);
      expect(find.text('Pair a radio'), findsNothing);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('the rows are in the order of the latest message, newest first', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      final titles = [tall, hill, '#vandring', lake, 'Public'];
      final tops = [for (final title in titles) tester.getTopLeft(find.text(title)).dy];
      expect(tops, [...tops]..sort());
      expect(find.text('No chats yet. Write to someone your radio has heard, or on a channel.'), findsNothing);
    });

    testWidgets('a row has the title, the latest message in one line, and when it came', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      expect(find.text('Kettle is on if you pass by'), findsOneWidget);
      expect(find.text('On the ridge, wind from the west'), findsNothing);
      expect(find.text('$mast: Anyone on from the north side?'), findsOneWidget, reason: 'a channel message says who wrote it');
      expect(find.text('Back at the cabin now'), findsOneWidget);
      expect(find.text('11:42'), findsOneWidget);
      expect(find.text('08:15'), findsOneWidget);
      expect(find.text('2 Dec'), findsOneWidget);
      expect(find.text('1 Dec'), findsOneWidget);
      expect(find.text('28 Nov'), findsOneWidget);
      for (final title in [tall, hill, '#vandring', lake, 'Public']) {
        expect(tester.getSize(find.ancestor(of: find.text(title), matching: find.byType(InkWell))).height, Shape.row, reason: title);
      }
      expect(
        tester.getTopLeft(find.text('08:15')).dy - tester.getTopLeft(find.text(hill)).dy,
        tester.getTopLeft(find.text('11:42')).dy - tester.getTopLeft(find.text(tall)).dy,
        reason: 'the time stands on the name\'s line, with an unread count under it or not',
      );
    });

    testWidgets('the unread count stands in a yellow box, only on the row that has unread messages', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      expect(find.text('2'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('2 unread messages')), findsOneWidget);
      final box = tester.widget<Container>(find.ancestor(of: find.text('2'), matching: find.byType(Container)).first);
      expect((box.decoration! as BoxDecoration).color, StafettColors.light.accent);
      expect((box.decoration! as BoxDecoration).border!.top.color, StafettColors.light.accentEdge);
      expect(tester.getTopLeft(find.text('2')).dy, greaterThan(tester.getTopLeft(find.text('11:42')).dy));
      expect(tester.getTopRight(find.text('11:42')).dx, 390 - Space.m, reason: 'the time ends at the margin');
      expect(tester.widget<Text>(find.text('Kettle is on if you pass by')).style!.color, StafettColors.light.ink);
      expect(tester.widget<Text>(find.text('Back at the cabin now')).style!.color, StafettColors.light.inkMuted);
      handle.dispose();
    });

    testWidgets('a message of yours starts with its mark; one that was not sent says so in words', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      final marks = tester.widgetList<DeliveryMark>(find.byType(DeliveryMark)).toList();
      expect(marks.map((m) => m.state), [DeliveryState.failed, DeliveryState.repeated]);
      expect(marks.every((m) => !m.showWords), isTrue);
      expect(find.textContaining('Not sent. Are you coming up today?', findRichText: true), findsOneWidget);
      expect(find.textContaining('Trail is clear up to the ridge', findRichText: true), findsOneWidget);
      expect(find.textContaining('Not sent. Trail', findRichText: true), findsNothing);
    });

    testWidgets('a message that was not confirmed says that', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(ConversationId.contact(lakeContact), lake, 'Hello?', DeliveryState.notConfirmed, outboxId: 1);
      await show(tester, scene.bench.app);
      expect(find.textContaining('Not confirmed. Hello?', findRichText: true), findsOneWidget);
    });

    testWidgets('a message that comes in shows at once, and its conversation moves to the top', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      scene.time = noon.add(const Duration(minutes: 1));
      await really(tester, () => scene.bench.receive(channelMessageFrame(channel: 0, text: '$tall: Radio check', time: 1700000700)));
      expect(find.text('$tall: Radio check'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Public')).dy, lessThan(tester.getTopLeft(find.text(hill)).dy));
      expect(find.text('1'), findsOneWidget);
    });

    testWidgets('a title follows a rename on the radio', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      await really(tester, () async {
        scene.bench.radio.contacts = [contactFrame(seed: 1, name: 'SE-XXX-Ridge-1A2B')];
        await scene.bench.app.contacts.refresh();
        await scene.bench.settle();
      });
      expect(find.text('SE-XXX-Ridge-1A2B'), findsOneWidget);
      expect(find.text(hill), findsNothing);
    });

    testWidgets('a tap on a row opens the conversation, with its title', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      await tester.tap(find.text(lake));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text(lake)), findsOneWidget);
    });

    testWidgets('an open conversation\'s title follows a rename too', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      await tester.tap(find.text(lake));
      await tester.pumpAndSettle();
      await scene.store.keepConversation(ConversationId.contact(lakeContact), title: 'SE-XXX-Shore-9C0D');
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('SE-XXX-Shore-9C0D')), findsOneWidget);
    });

    testWidgets('"New chat" opens the picking screen', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app);
      await tester.tap(find.text('New chat'));
      await tester.pumpAndSettle();
      expect(find.byType(NewChatScreen), findsOneWidget);
    });

    testWidgets('the one button is at least a thumb high and as wide as the screen allows', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app);
      final size = tester.getSize(find.byType(FilledButton));
      expect(size.height, greaterThanOrEqualTo(Shape.touch));
      expect(size.width, 390 - 2 * Space.m);
    });

    testWidgets('the dark theme is used when the phone is set to dark', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app, mode: ThemeMode.dark);
      expect(Theme.of(tester.element(find.byType(ConversationsScreen))).brightness, Brightness.dark);
    });
  });

  group('new chat', () {
    Future<Scene> opened(WidgetTester tester, {Scene? scene}) async {
      final Scene shown = scene ?? await really<Scene>(tester, () => Scene.open());
      await show(tester, shown.bench.app);
      await tester.tap(find.text('New chat'));
      await tester.pumpAndSettle();
      return shown;
    }

    testWidgets('lists the radio\'s channels, then the people by name; a repeater is no one to write to', (tester) async {
      await opened(tester);
      final order = ['Channels', 'Public', '#vandring', 'People', hill, lake, tall];
      final tops = [for (final words in order) tester.getTopLeft(find.text(words)).dy];
      expect(tops, [...tops]..sort());
      expect(find.text(mast), findsNothing);
      expect(find.byKey(const Key('search')), findsNothing, reason: 'three people fit on one screen');
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('a name to pick is at least a thumb high', (tester) async {
      await opened(tester);
      for (final name in ['Public', hill]) {
        expect(tester.getSize(find.ancestor(of: find.text(name), matching: find.byType(InkWell))).height, greaterThanOrEqualTo(Shape.touch));
      }
    });

    testWidgets('picking a person makes the conversation and opens it in place of this screen', (tester) async {
      final scene = await opened(tester);
      await tester.tap(find.text(lake));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.byType(NewChatScreen), findsNothing);
      expect((await scene.store.conversation(ConversationId.contact(lakeContact)))!.title, lake);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.text(lake), findsOneWidget, reason: 'it is in the list from now on');
    });

    testWidgets('picking a channel opens its conversation', (tester) async {
      final scene = await opened(tester);
      await tester.tap(find.text('#vandring'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('#vandring')), findsOneWidget);
      expect(await scene.store.conversation(ConversationId.channel(trailSlot)), isNotNull);
    });

    testWidgets('joining a hashtag channel by name sets it on the radio and opens it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final sets = <List<int>>[];
      final answer = scene.bench.link.onSend!;
      scene.bench.link.onSend = (f) {
        if (f[0] != cmdSetChannel) return answer(f);
        sets.add(f);
        scene.bench.radio.slots[f[1]] = channelFrame(f[1], utf8.decode(f.sublist(2, f.indexOf(0, 2))), secret: f.sublist(34, 50));
        return [ok];
      };
      await opened(tester, scene: scene);
      await tester.enterText(find.byKey(const Key('channel-name')), 'Fiske');
      await pressJoin(tester);
      expect(sets, hasLength(1));
      expect(sets.single.sublist(34), sha256.convert(utf8.encode('#fiske')).bytes.sublist(0, 16));
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('#fiske')), findsOneWidget);
      expect((await scene.store.conversations()).single.title, '#fiske');
    });

    testWidgets('a name that is no channel name is said, and nothing is sent', (tester) async {
      final scene = await opened(tester);
      final sent = scene.bench.link.sent.length;
      await tester.enterText(find.byKey(const Key('channel-name')), 'two words');
      await pressJoin(tester);
      expect(find.text('That is not a channel name. Use letters a to z, digits and hyphens, at most 30.'), findsOneWidget);
      expect(scene.bench.link.sent, hasLength(sent));
      expect(find.byType(NewChatScreen), findsOneWidget);
    });

    testWidgets('a radio with no empty slot: the fault says what happened and what has to be done', (tester) async {
      final radio = meshRadio();
      for (final i in [1, 3]) {
        radio.slots[i] = channelFrame(i, '#full$i', secret: List.filled(16, i));
      }
      final scene = await really(tester, () => Scene.open(radio: radio));
      await opened(tester, scene: scene);
      await tester.enterText(find.byKey(const Key('channel-name')), 'fiske');
      await pressJoin(tester);
      expect(find.text('The radio has no room for another channel. One has to be removed before a new one fits.'), findsOneWidget);
    });

    testWidgets('a radio that refuses: the fault, and the button can be pressed again', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final answer = scene.bench.link.onSend!;
      scene.bench.link.onSend = (f) => f[0] == cmdSetChannel ? [[1, 4]] : answer(f);
      await opened(tester, scene: scene);
      await tester.enterText(find.byKey(const Key('channel-name')), 'fiske');
      await pressJoin(tester);
      expect(find.text('The radio did not answer. Check that it is connected, then try again.'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed, isNotNull);
    });

    testWidgets('the fault of one try is gone at the next', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final answer = scene.bench.link.onSend!;
      scene.bench.link.onSend = (f) => f[0] == cmdSetChannel ? [[1, 4]] : answer(f);
      await opened(tester, scene: scene);
      await tester.enterText(find.byKey(const Key('channel-name')), '??');
      await pressJoin(tester);
      expect(find.textContaining('That is not a channel name'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('channel-name')), 'fiske');
      await pressJoin(tester);
      expect(find.textContaining('That is not a channel name'), findsNothing);
      expect(find.textContaining('The radio did not answer'), findsOneWidget);
    });

    testWidgets('with nobody heard, a sentence stands where the people would', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts = [contactFrame(seed: 120, name: mast, type: 2)]));
      await opened(tester, scene: scene);
      expect(find.text('Nobody heard yet. A person shows here when your radio has heard theirs.'), findsOneWidget);
      expect(find.text('Public'), findsOneWidget);
    });

    testWidgets('with no radio connected and nothing known, one sentence and no field', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await opened(tester, scene: scene);
      expect(find.text('The radio is not connected. People and channels show here when it is.'), findsOneWidget);
      expect(find.byKey(const Key('channel-name')), findsNothing);
      expect(find.text('Channels'), findsNothing);
    });

    testWidgets('a person the radio hears while the screen is open shows', (tester) async {
      final scene = await opened(tester);
      await really(tester, () async {
        scene.bench.radio.contacts.add(contactFrame(seed: 160, name: 'SE-XXX-Bog-A0A1'));
        await scene.bench.app.contacts.refresh();
        await scene.bench.settle();
      });
      expect(find.text('SE-XXX-Bog-A0A1'), findsOneWidget);
    });

    testWidgets('more people than one screen holds: a search field, which narrows by any part of the name', (tester) async {
      final radio = meshRadio()
        ..contacts = [for (var i = 0; i < 9; i++) contactFrame(seed: 10 + 20 * i, name: i == 4 ? 'SE-XXX-Lake-9C0D' : 'SE-XXX-Node-$i')];
      final scene = await really(tester, () => Scene.open(radio: radio));
      await opened(tester, scene: scene);
      expect(find.byKey(const Key('search')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('search')), 'lake');
      await tester.pump();
      expect(find.text('SE-XXX-Lake-9C0D'), findsOneWidget);
      expect(find.textContaining('SE-XXX-Node'), findsNothing);
      await tester.enterText(find.byKey(const Key('search')), 'zzz');
      await tester.pump();
      expect(find.text('Nobody by that name.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('search')), ' ');
      await tester.pump();
      expect(find.text('SE-XXX-Node-0'), findsOneWidget);
    });

    testWidgets('eight people need no search field', (tester) async {
      final radio = meshRadio()..contacts = [for (var i = 0; i < 8; i++) contactFrame(seed: 10 + 20 * i, name: 'SE-XXX-Node-$i')];
      final scene = await really(tester, () => Scene.open(radio: radio));
      await opened(tester, scene: scene);
      expect(find.byKey(const Key('search')), findsNothing);
    });
  });

  group('how the screens look', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('the empty list with no radio, ${mode.name}', (tester) async {
        await show(tester, await noRadioApp(tester), hasRadio: false, onPairRadio: () {}, mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_empty_no_radio_${mode.name}.png'));
      });

      testWidgets('the list with five conversations, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.fiveConversations();
        await really(tester, () async {
          for (final repeater in [0x4c, 0x5a, 0x73]) {
            await scene.bench.hear(heardFrame(path: [repeater], payload: [1, 2]));
          }
        });
        await show(tester, scene.bench.app, onOpenRadio: () {}, mode: mode);
        expect(statusLine(tester), 'Connected. 3 repeaters heard.');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_five_${mode.name}.png'));
      });

      testWidgets('new chat, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await show(tester, scene.bench.app, mode: mode);
        await tester.tap(find.text('New chat'));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/new_chat_${mode.name}.png'));
      });
    }
  });
}
