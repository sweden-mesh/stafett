import 'dart:typed_data';

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxing2/qrcode.dart';
import 'package:stafett/src/app/android_version.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/radio/group_link.dart';
import 'package:stafett/src/ui/screens/group_code_screen.dart';
import 'package:stafett/src/ui/screens/chat_screen.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/strings.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/scope/group_region.dart';
import 'package:stafett/src/ui/widgets/delivery_mark.dart';
import 'package:stafett/src/ui/widgets/sender_picture.dart';

import '../radio/support.dart';
import 'screens_test.dart' show really, show, showGroups, showPeople;
import '../app/lou_console.dart';
import 'support.dart';
import '../app/app_state_test.dart' as app_test show Radio, second;

final hillId = ConversationId.contact(hillContact);
final lakeId = ConversationId.contact(lakeContact);
final trailId = ConversationId.channel(trailSlot);
const bog = 'SE-XXX-Bog-A0A1';

/// A person who changed the region part of their name: group messages from before carry the old one.
const ridgeOld = 'SE-XXX-Ridge-1A2B', ridgeNew = 'SE-YYY-Ridge-1A2B';

/// The row of the conversation named [title] in the list.
Finder rowOf(String title) => find.ancestor(of: find.text(title), matching: find.byType(InkWell));

/// A group whose name ends with a known region's.
final regionSecret = List<int>.generate(16, (i) => 0x60 + i);
final regionSlot = ChannelSlot.parse(Uint8List.fromList(channelFrame(3, '#test-se-jkp', secret: regionSecret)));

/// The radio of [meshRadio] with one more group, [regionSlot].
app_test.Radio regionRadio() {
  final radio = meshRadio();
  return radio..slots = {...radio.slots, 3: channelFrame(3, '#test-se-jkp', secret: regionSecret)};
}

/// Shows the list and opens the conversation called [title].
Future<void> openChat(WidgetTester tester, Scene scene, String title, {ThemeMode mode = ThemeMode.light, double textScale = 1}) async {
  await show(tester, scene.bench.app, mode: mode, textScale: textScale);
  // A group is under the other tab.
  if (find.text(title).evaluate().isEmpty) await showGroups(tester);
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
  expect(find.byType(ChatScreen), findsOneWidget);
}

/// A long press on the message that says [text], then "How this message travelled" in its sheet.
Future<void> openWay(WidgetTester tester, String text) async {
  await tester.longPress(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('way-open')));
  await tester.pump();
}

/// Lets the radio's answers come, which they do on the real event loop.
Future<void> radioAnswers(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await really(tester, pumpEventQueue);
  }
  await tester.pumpAndSettle();
}

Future<void> write(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('message')), text);
  await tester.pump();
}

Future<void> pressSend(WidgetTester tester) async {
  await tester.tap(find.byType(FilledButton));
  await radioAnswers(tester);
}

FilledButton sendButton(WidgetTester tester) => tester.widget<FilledButton>(find.byType(FilledButton));

/// The bubble around a message.
Finder blockOf(String text) => find.ancestor(of: find.text(text), matching: find.byType(Container)).first;

/// The pictures beside the messages, without the one in the top bar.
final picturesInList = find.descendant(of: find.byType(ListView), matching: find.byType(SenderPicture));

BoxDecoration bubbleOf(WidgetTester tester, String text) => tester.widget<Container>(blockOf(text)).decoration! as BoxDecoration;

DeliveryMark markUnder(WidgetTester tester, String text) => tester.widget<DeliveryMark>(
  find.descendant(
    of: find.ancestor(of: find.text(text), matching: find.byType(Column)).first,
    matching: find.byType(DeliveryMark),
  ),
);

/// A direct chat that holds every state a direct message can be in, the newest one not sent.
Future<void> everyState(Scene scene) async {
  scene.time = DateTime(2026, 12, 2, 17, 31);
  await scene.heardFrom(hillContact, 'Are you coming up to the mast tomorrow?');
  scene.time = DateTime(2026, 12, 2, 17, 40);
  await scene.wrote(hillId, hill, 'Yes, around ten', DeliveryState.delivered, outboxId: 801);
  scene.time = DateTime(2026, 12, 2, 21, 5);
  await scene.wrote(hillId, hill, 'Is the gate open?', DeliveryState.notConfirmed, outboxId: 802);
  scene.time = DateTime(2026, 12, 3, 9, 48);
  await scene.wrote(hillId, hill, 'Leaving now', DeliveryState.sent, outboxId: 803);
  scene.time = DateTime(2026, 12, 3, 11, 20);
  await scene.wrote(hillId, hill, 'At the gate', DeliveryState.sending, outboxId: 804);
  scene.time = DateTime(2026, 12, 3, 11, 52);
  await scene.wrote(hillId, hill, 'I brought the spare antenna', DeliveryState.failed, outboxId: 805);
  scene.time = noon;
}

/// A channel with three people writing over two days, and two messages of your own.
Future<void> threeSenders(Scene scene) async {
  scene.time = DateTime(2026, 12, 2, 18, 2);
  await scene.heardOnChannel(trailSlot, '$hill: Snow on the north trail from the second bridge', time: 1);
  scene.time = DateTime(2026, 12, 2, 18, 9);
  await scene.heardOnChannel(trailSlot, '$tall: Thanks. Taking the south side then', time: 2);
  scene.time = DateTime(2026, 12, 2, 18, 15);
  await scene.wrote(trailId, '#vandring', 'South side is dry all the way', DeliveryState.repeated, outboxId: 811);
  scene.time = DateTime(2026, 12, 3, 10, 26);
  await scene.heardOnChannel(trailSlot, '$lake: Anyone at the shelter today?', time: 3);
  scene.time = DateTime(2026, 12, 3, 10, 41);
  await scene.heardOnChannel(trailSlot, '$hill: I am, until three', time: 4);
  scene.time = DateTime(2026, 12, 3, 11, 47);
  await scene.wrote(trailId, '#vandring', 'On my way up', DeliveryState.repeated, outboxId: 812);
  scene.time = noon;
}

void main() {
  setUpAll(loadFonts);

  group('the messages', () {
    testWidgets('stand with the oldest at the top', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      final texts = [
        'Snow on the north trail from the second bridge',
        'Thanks. Taking the south side then',
        'South side is dry all the way',
        'Anyone at the shelter today?',
        'I am, until three',
        'On my way up',
      ];
      final tops = [for (final text in texts) tester.getTopLeft(find.text(text)).dy];
      expect(tops, [...tops]..sort());
      expect(tops.toSet(), hasLength(6));
    });

    testWidgets('the chat opens at the newest message, and the older ones are a scroll away', (tester) async {
      final scene = await really(tester, () => Scene.open());
      for (var i = 1; i <= 40; i++) {
        await scene.heardFrom(lakeContact, 'Message number $i', time: i);
      }
      await openChat(tester, scene, lake);
      expect(find.text('Message number 40').hitTestable(), findsOneWidget);
      expect(find.text('Message number 1'), findsNothing);
      await tester.drag(find.byType(ListView), const Offset(0, 5000));
      await tester.pumpAndSettle();
      expect(find.text('Message number 1').hitTestable(), findsOneWidget);
    });

    testWidgets('more than one page: the page above is read when the top is reached', (tester) async {
      final scene = await really(tester, () => Scene.open());
      for (var i = 1; i <= ChatScreen.page + 5; i++) {
        await scene.heardFrom(lakeContact, 'Message number $i', time: i);
      }
      await openChat(tester, scene, lake);
      for (var i = 0; i < 4 && find.text('Message number 1').evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, 20000));
        await tester.pumpAndSettle();
      }
      expect(find.text('Message number 1'), findsOneWidget);
    });

    testWidgets('a message that comes while the chat is open shows', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(lakeContact, 'Back at the cabin now');
      await openChat(tester, scene, lake);
      await scene.heardFrom(lakeContact, 'Kettle is on', time: 9);
      await tester.pump();
      await tester.pump();
      expect(find.text('Kettle is on'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Kettle is on')).dy, greaterThan(tester.getTopLeft(find.text('Back at the cabin now')).dy));
    });

    testWidgets('each day starts with its name: today, yesterday, then the weekday and the date', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2025, 12, 30, 8);
      await scene.heardFrom(lakeContact, 'Last year', time: 1);
      scene.time = DateTime(2026, 11, 28, 9, 12);
      await scene.heardFrom(lakeContact, 'Last week', time: 2);
      scene.time = DateTime(2026, 12, 2, 23, 59);
      await scene.heardFrom(lakeContact, 'Late', time: 3);
      scene.time = DateTime(2026, 12, 3, 0, 1);
      await scene.heardFrom(lakeContact, 'Early', time: 4);
      await scene.heardFrom(lakeContact, 'Early too', time: 5);
      await openChat(tester, scene, lake);
      final order = ['Tuesday 30 December 2025', 'Last year', 'Saturday 28 November', 'Last week', 'Yesterday', 'Late', 'Today', 'Early', 'Early too'];
      final tops = [for (final text in order) tester.getTopLeft(find.text(text)).dy];
      expect(tops, [...tops]..sort());
      expect(find.text('Today'), findsOneWidget, reason: 'one line for a day, not one for a message');
    });

    testWidgets('a message says when it came, by the phone\'s clock setting', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2026, 12, 3, 9, 5);
      await scene.heardFrom(lakeContact, 'Morning');
      await openChat(tester, scene, lake);
      expect(find.text('09:05'), findsOneWidget);
    });

    testWidgets('yours is a bubble at the right in the accent, at most four fifths of the width', (tester) async {
      final scene = await really(tester, () => Scene.open());
      const long = 'A long one that has to be broken over more than one line to fit in its bubble';
      await scene.wrote(lakeId, lake, 'Ok', DeliveryState.sent, outboxId: 1);
      await scene.wrote(lakeId, lake, long, DeliveryState.sent, outboxId: 2);
      await openChat(tester, scene, lake);
      for (final text in ['Ok', long]) {
        final decoration = bubbleOf(tester, text);
        expect(decoration.color, StafettColors.light.bubbleOwn);
        expect(decoration.color, StafettColors.light.accent, reason: 'by day the bubble is the yellow itself');
        expect(decoration.border, isNull);
        expect(tester.widget<Text>(find.text(text)).style!.color, StafettColors.light.onBubbleOwn);
        final box = tester.getRect(blockOf(text));
        expect(box.right, 390 - Space.m);
        expect(box.width, lessThanOrEqualTo(390 * 0.8));
      }
      expect(tester.getRect(blockOf(long)).width, 390 * 0.8);
      expect(tester.getRect(blockOf('Ok')).width, lessThan(390 * 0.4), reason: 'a short message has a short bubble');
    });

    testWidgets('by night your bubble is the night\'s bronze, as every yellow is', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(lakeId, lake, 'Ok', DeliveryState.sent, outboxId: 1);
      await openChat(tester, scene, lake, mode: ThemeMode.dark);
      expect(bubbleOf(tester, 'Ok').color, StafettColors.dark.bubbleOwn);
      expect(StafettColors.dark.bubbleOwn, isNot(StafettColors.light.bubbleOwn));
      expect(tester.widget<Text>(find.text('Ok')).style!.color, StafettColors.dark.onBubbleOwn);
    });

    testWidgets('theirs is a bubble at the left on the quiet tone, at most four fifths of the width', (tester) async {
      final scene = await really(tester, () => Scene.open());
      const long = 'What somebody else wrote stands in a bubble too, and a long one is broken over more than one line';
      await scene.heardFrom(lakeContact, long);
      await scene.heardFrom(lakeContact, 'Ok', time: 9);
      await openChat(tester, scene, lake);
      for (final text in ['Ok', long]) {
        expect(bubbleOf(tester, text).color, StafettColors.light.bubbleTheirs);
        expect(tester.getRect(blockOf(text)).left, Space.m);
        expect(tester.widget<Text>(find.text(text)).style!.color, StafettColors.light.ink);
        expect(tester.widget<Text>(find.text(text)).style!.fontSize, 18);
      }
      expect(tester.getRect(blockOf(long)).width, 390 * 0.8);
      expect(tester.getRect(blockOf('Ok')).width, lessThan(390 * 0.4));
    });

    testWidgets('the time is inside the bubble: on a short message\'s line, under a long message', (tester) async {
      final scene = await really(tester, () => Scene.open());
      const long = 'A long one that has to be broken over more than one line and fills the last one too';
      scene.time = DateTime(2026, 12, 3, 9, 5);
      await scene.heardFrom(lakeContact, 'Ok', time: 1);
      scene.time = DateTime(2026, 12, 3, 9, 30);
      await scene.wrote(lakeId, lake, long, DeliveryState.sent, outboxId: 1);
      await openChat(tester, scene, lake);
      final short = tester.getRect(find.text('Ok'));
      final shortTime = tester.getRect(find.text('09:05'));
      final shortBubble = tester.getRect(blockOf('Ok'));
      expect(shortTime.left, greaterThan(short.right));
      expect(shortTime.bottom, lessThanOrEqualTo(short.bottom), reason: 'on the same line');
      expect(shortTime.right, shortBubble.right - Space.m);
      expect(shortBubble.height, 26 + 2 * Space.s, reason: 'one line high');
      final words = tester.getRect(find.text(long));
      final mark = tester.getRect(find.byType(DeliveryMark));
      final bubble = tester.getRect(blockOf(long));
      expect(tester.getRect(find.text('09:30')).top, greaterThanOrEqualTo(words.bottom - 26), reason: 'not over the text');
      expect(mark.right, bubble.right - Space.m);
      expect(mark.bottom, lessThanOrEqualTo(bubble.bottom - Space.s + 1));
      expect(tester.widget<Text>(find.text('09:30')).style!.fontSize, 13);
    });

    testWidgets('one corner of the last bubble of a run is small: the lower one on the writer\'s side', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(lakeContact, 'Theirs', time: 1);
      await scene.wrote(lakeId, lake, 'Mine', DeliveryState.sent, outboxId: 1);
      await openChat(tester, scene, lake);
      const round = Radius.circular(Shape.bubble), small = Radius.circular(Shape.bubbleTail);
      expect(bubbleOf(tester, 'Mine').borderRadius, const BorderRadius.only(topLeft: round, topRight: round, bottomLeft: round, bottomRight: small));
      expect(bubbleOf(tester, 'Theirs').borderRadius, const BorderRadius.only(topLeft: round, topRight: round, bottomLeft: small, bottomRight: round));
    });

    testWidgets('messages one person wrote within five minutes are one run: close together, one small corner', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2026, 12, 3, 9, 0);
      await scene.wrote(lakeId, lake, 'One', DeliveryState.sent, outboxId: 1);
      scene.time = DateTime(2026, 12, 3, 9, 5);
      await scene.wrote(lakeId, lake, 'Two', DeliveryState.sent, outboxId: 2);
      scene.time = DateTime(2026, 12, 3, 9, 10, 1);
      await scene.wrote(lakeId, lake, 'Three', DeliveryState.sent, outboxId: 3);
      scene.time = DateTime(2026, 12, 3, 9, 11);
      await scene.heardFrom(lakeContact, 'Four', time: 1);
      await openChat(tester, scene, lake);
      double gap(String over, String under) => tester.getRect(blockOf(under)).top - tester.getRect(blockOf(over)).bottom;
      expect(gap('One', 'Two'), Space.xs, reason: 'five minutes: the same run');
      expect(gap('Two', 'Three'), Space.m, reason: 'a second more than five minutes: a new run');
      expect(gap('Three', 'Four'), Space.m, reason: 'another writer: a new run');
      const round = Radius.circular(Shape.bubble);
      expect(bubbleOf(tester, 'One').borderRadius, const BorderRadius.all(round), reason: 'not the last of its run');
      expect(bubbleOf(tester, 'Two').borderRadius, isNot(const BorderRadius.all(round)));
    });

    testWidgets('a run does not reach over midnight', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2026, 12, 2, 23, 59);
      await scene.heardFrom(lakeContact, 'Late', time: 1);
      scene.time = DateTime(2026, 12, 3, 0, 1);
      await scene.heardFrom(lakeContact, 'Early', time: 2);
      await openChat(tester, scene, lake);
      expect(bubbleOf(tester, 'Late').borderRadius, isNot(const BorderRadius.all(Radius.circular(Shape.bubble))));
    });

    testWidgets('a day\'s name is a small label in the middle', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(lakeContact, 'Morning');
      await openChat(tester, scene, lake);
      final label = tester.getRect(find.text('Today'));
      expect(label.center.dx, 390 / 2);
      expect(tester.widget<Text>(find.text('Today')).style!.fontSize, 15);
      expect(bubbleOf(tester, 'Today').color, StafettColors.light.bubbleTheirs);
    });

    testWidgets('in a channel a sender\'s name stands over the first bubble of a run, in the sender\'s colour', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      expect(find.text(hill), findsNWidgets(2), reason: 'two runs');
      expect(find.text(tall), findsOneWidget);
      expect(find.text(lake), findsOneWidget);
      final name = tester.widget<Text>(find.text(tall));
      expect(name.style!.fontWeight, StafettType.bold);
      expect(name.style!.color, StafettColors.light.senders[senderTone(tall, StafettColors.light.senders.length)]);
      final bubble = tester.getRect(blockOf('Thanks. Taking the south side then'));
      expect(tester.getRect(find.text(tall)).bottom, lessThanOrEqualTo(bubble.top));
      expect(tester.getRect(find.text(tall)).left, bubble.left + Space.m, reason: 'in line with the text under it');
    });

    testWidgets('in a channel a run has the name once, over its first bubble, and the picture once, beside its last', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2026, 12, 3, 10, 0);
      await scene.heardOnChannel(trailSlot, '$tall: First', time: 1);
      scene.time = DateTime(2026, 12, 3, 10, 2);
      await scene.heardOnChannel(trailSlot, '$tall: Second', time: 2);
      scene.time = DateTime(2026, 12, 3, 10, 3);
      await scene.heardOnChannel(trailSlot, '$lake: Third', time: 3);
      await openChat(tester, scene, '#vandring');
      expect(find.text(tall), findsOneWidget);
      expect(tester.getRect(find.text(tall)).bottom, lessThanOrEqualTo(tester.getRect(blockOf('First')).top));
      expect(picturesInList, findsNWidgets(2), reason: 'one for each run');
      final pictures = tester.widgetList<SenderPicture>(picturesInList).toList();
      expect([for (final picture in pictures) picture.name], unorderedEquals([tall, lake]));
      final picture = tester.getRect(picturesInList.at(pictures.indexWhere((p) => p.name == tall)));
      final second = tester.getRect(blockOf('Second'));
      expect(picture.size, const Size(Shape.picture, Shape.picture));
      expect(picture.bottom, second.bottom);
      expect(picture.right, lessThan(second.left));
      expect(tester.getRect(blockOf('First')).left, second.left, reason: 'the bubbles of a run stand in line');
    });

    testWidgets('a channel message that carried no name shows without one', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, 'no name on this one');
      await openChat(tester, scene, '#vandring');
      expect(find.text('no name on this one'), findsOneWidget);
      final taps = tester.widgetList<InkWell>(
        find.descendant(of: find.descendant(of: find.byType(ChatScreen), matching: find.byType(ListView)), matching: find.byType(InkWell)),
      );
      expect(taps.single.onTap, isNull, reason: 'a tap on a bubble does nothing, as in chat apps');
      expect(taps.single.onLongPress, isNotNull);
      await tester.longPress(find.text('no name on this one'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sheet-name')), findsNothing, reason: 'nobody to offer a chat with');
      expect(find.byKey(const Key('copy-text')), findsOneWidget, reason: 'its text can still be copied');
    });

    testWidgets('a chat with no message yet says so, and the line goes with the first message', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      expect(find.text('No messages yet'), findsOneWidget, reason: 'the words of the chat\'s row in the list');
      await write(tester, 'Hello up there');
      await pressSend(tester);
      expect(find.text('Hello up there'), findsOneWidget);
      expect(find.byKey(const Key('no-messages')), findsNothing);
    });

    testWidgets('a chat with messages does not say it has none', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      expect(find.byKey(const Key('no-messages')), findsNothing);
    });

    testWidgets('in a direct chat no name stands over a message: the title says who', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(lakeContact, 'Back at the cabin now');
      await openChat(tester, scene, lake);
      expect(find.text(lake), findsOneWidget, reason: 'the title only');
      expect(picturesInList, findsNothing, reason: 'the top bar has the picture');
    });
  });

  group('delivery marks', () {
    testWidgets('each of your messages has the mark of its state, and somebody else\'s has none', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      expect(markUnder(tester, 'Yes, around ten').state, DeliveryState.delivered);
      expect(markUnder(tester, 'Is the gate open?').state, DeliveryState.notConfirmed);
      expect(markUnder(tester, 'Leaving now').state, DeliveryState.sent);
      expect(markUnder(tester, 'At the gate').state, DeliveryState.sending);
      expect(markUnder(tester, 'I brought the spare antenna').state, DeliveryState.failed);
      expect(find.byType(DeliveryMark), findsNWidgets(5));
    });

    testWidgets('every mark stands without words in its bubble; a message that did not get through says so in two or three words under it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      for (final mark in tester.widgetList<DeliveryMark>(find.byType(DeliveryMark))) {
        expect(mark.showWords, isFalse, reason: mark.state.name);
      }
      expect(find.widgetWithText(TextButton, 'Not sent'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'May not have arrived'), findsOneWidget);
      for (final words in ['Sent', 'Sending', 'Delivered']) {
        expect(find.text(words), findsNothing);
      }
    });

    testWidgets('a screen reader gets the ticks as words', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      const read = {
        'Yes, around ten': 'Delivered',
        'Is the gate open?': 'May not have arrived',
        'Leaving now': 'Sent',
        'At the gate': 'Sending',
        'I brought the spare antenna': 'Not sent',
      };
      read.forEach((text, words) {
        expect(find.bySemanticsLabel(RegExp('${RegExp.escape(text)}[\\s\\S]*\\b$words\\b')), findsWidgets, reason: words);
      });
      handle.dispose();
    });

    testWidgets('every mark is inside its bubble, after the time, also the mark of a message that did not get through; its words are under the bubble', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      for (final text in ['Yes, around ten', 'Leaving now', 'At the gate', 'Is the gate open?', 'I brought the spare antenna']) {
        final bubble = tester.getRect(blockOf(text));
        final inBubble = find.descendant(of: blockOf(text), matching: find.byType(DeliveryMark));
        expect(inBubble, findsOneWidget, reason: 'no bubble is without its mark: $text');
        final mark = tester.getRect(inBubble);
        expect(bubble.contains(mark.topLeft) && bubble.contains(mark.bottomRight), isTrue, reason: text);
        expect(mark.right, bubble.right - Space.m, reason: text);
      }
      for (final text in ['Yes, around ten', 'Leaving now', 'At the gate', 'Is the gate open?']) {
        expect(markUnder(tester, text).color, StafettColors.light.onBubbleOwn, reason: text);
      }
      expect(markUnder(tester, 'I brought the spare antenna').color, StafettColors.light.problemOnBubbleOwn, reason: 'the red disc');
      for (final (text, words) in [('Is the gate open?', 'May not have arrived'), ('I brought the spare antenna', 'Not sent')]) {
        final line = find.descendant(of: find.ancestor(of: find.text(text), matching: find.byType(Column)).first, matching: find.text(words));
        expect(tester.getRect(line).top, greaterThanOrEqualTo(tester.getRect(blockOf(text)).bottom), reason: text);
      }
    });

    testWidgets('under a failed bubble: one line with the words and "Send again", at one size, and no paragraph', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      final words = find.widgetWithText(TextButton, 'Not sent');
      final again = find.descendant(
        of: find.ancestor(of: find.text('I brought the spare antenna'), matching: find.byType(Column)).first,
        matching: find.widgetWithText(TextButton, 'Send again'),
      );
      expect(tester.getCenter(words).dy, tester.getCenter(again).dy, reason: 'one line');
      expect(tester.getTopLeft(again).dx, greaterThanOrEqualTo(tester.getTopRight(words).dx));
      TextStyle styleOf(Finder button) => tester.widget<RichText>(find.descendant(of: button, matching: find.byType(RichText))).text.style!;
      expect(styleOf(words).fontSize, StafettType.meta.fontSize);
      expect(styleOf(again).fontSize, StafettType.meta.fontSize, reason: 'not bigger than the words it belongs to');
      expect(styleOf(words).color, StafettColors.light.warning);
      expect(styleOf(words).fontWeight, StafettType.bold);
      expect(styleOf(again).decoration, TextDecoration.underline);
      expect(tester.getSize(words).height, greaterThanOrEqualTo(Shape.touch));
      expect(find.byKey(const Key('problem-words')), findsNothing, reason: 'the reason is not shown until it is asked for');
    });

    testWidgets('a tap on the words shows what may be the reason, a second tap takes it away; a tap on the mark in the bubble does the same', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      final why = find.byKey(const Key('problem-words'));
      await tester.tap(find.text('Not sent'));
      await tester.pump();
      expect(tester.widget<Text>(why).data, 'Your radio did not send the message. Check that it is connected.');
      expect(tester.widget<Text>(why).style!.color, StafettColors.light.warning, reason: 'in the tone of "Not sent", so that it is not taken for a message');
      expect(tester.getTopLeft(why).dy, greaterThanOrEqualTo(tester.getBottomLeft(find.text('Not sent')).dy));
      await tester.tap(find.text('Not sent'));
      await tester.pump();
      expect(why, findsNothing);
      final mark = find.descendant(of: blockOf('I brought the spare antenna'), matching: find.byType(DeliveryMark));
      await tester.tap(mark);
      await tester.pump();
      expect(why, findsOneWidget);
      await tester.tap(mark);
      await tester.pump();
      expect(why, findsNothing);
    });

    testWidgets('each failed message has its own reason, opened by its own words', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      await tester.tap(find.text('May not have arrived'));
      await tester.pump();
      final why = tester.widget<Text>(find.byKey(const Key('problem-words')));
      expect(why.data, 'No answer came back to the message. The other radio may be off or out of reach.');
      expect(why.style!.color, StafettColors.light.inkMuted);
      await tester.tap(find.text('Not sent'));
      await tester.pump();
      expect(find.byKey(const Key('problem-words')), findsNWidgets(2));
    });

    testWidgets('a screen reader is read the reason with the words, whether it is open or not', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      const notSent = 'Not sent. Your radio did not send the message. Check that it is connected.';
      const maybe = 'May not have arrived. No answer came back to the message. The other radio may be off or out of reach.';
      String read(String words) => tester.getSemantics(find.widgetWithText(TextButton, words)).label;
      expect(read('Not sent'), notSent);
      expect(read('May not have arrived'), maybe);
      expect(tester.getSemantics(find.widgetWithText(TextButton, 'Not sent')).getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      await tester.tap(find.text('Not sent'));
      await tester.pump();
      expect(read('Not sent'), notSent);
      expect(find.bySemanticsLabel('Your radio did not send the message. Check that it is connected.'), findsNothing, reason: 'read once, not twice');
      handle.dispose();
    });

    testWidgets('the mark follows the message: sending, sent, delivered', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      await write(tester, 'On my way');
      await pressSend(tester);
      expect(markUnder(tester, 'On my way').state, DeliveryState.sent);
      await really(tester, () => scene.bench.hear(confirmedFrame(7)));
      await tester.pump();
      expect(markUnder(tester, 'On my way').state, DeliveryState.delivered);
    });

    testWidgets('in a group: a clock from the moment of sending until another radio is heard passing the message on, then one tick, and never two', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(trailId, '#vandring', 'Heard further on', DeliveryState.repeated, outboxId: 1);
      await scene.wrote(trailId, '#vandring', 'Out, and nothing heard', DeliveryState.sent, outboxId: 2);
      await scene.wrote(trailId, '#vandring', 'Not out', DeliveryState.sending, outboxId: 3);
      await openChat(tester, scene, '#vandring');
      Tick tickOf(String text) {
        final mark = markUnder(tester, text);
        expect(mark.group, isTrue, reason: text);
        return tickFor(mark.state, group: mark.group);
      }

      expect(tickOf('Heard further on'), Tick.one);
      expect(tickOf('Out, and nothing heard'), Tick.clock);
      expect(tickOf('Not out'), Tick.clock);
      expect(find.bySemanticsLabel(RegExp(r'Heard further on[\s\S]*\bPassed on\b')), findsWidgets);
      expect(find.bySemanticsLabel(RegExp(r'Out, and nothing heard[\s\S]*\bSending\b')), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('Delivered')), findsNothing);
      handle.dispose();
    });

    testWidgets('with one person the marks are a person\'s: one tick when the radio has sent it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      for (final mark in tester.widgetList<DeliveryMark>(find.byType(DeliveryMark))) {
        expect(mark.group, isFalse);
      }
      expect(tickFor(markUnder(tester, 'Leaving now').state, group: false), Tick.one);
      expect(tickFor(markUnder(tester, 'Yes, around ten').state, group: false), Tick.two);
    });

    testWidgets('in your bubble: the time, then the ticks, at the lower right', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2026, 12, 3, 11, 47);
      await scene.wrote(lakeId, lake, 'On my way up', DeliveryState.delivered, outboxId: 1);
      await openChat(tester, scene, lake);
      final time = tester.getRect(find.text('11:47'));
      final mark = tester.getRect(find.byType(DeliveryMark));
      final bubble = tester.getRect(blockOf('On my way up'));
      expect(time.left, greaterThan(tester.getRect(find.text('On my way up')).right));
      expect(mark.left, greaterThan(time.right));
      expect(mark.right, bubble.right - Space.m);
      expect(tester.widget<Text>(find.text('11:47')).style!.color, StafettColors.light.onBubbleOwn);
    });

    testWidgets('with the phone\'s text set large, "Send again" goes under the words instead of off the screen', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(hillId, hill, 'Is the gate open?', DeliveryState.notConfirmed, outboxId: 1);
      await openChat(tester, scene, hill, textScale: 2);
      expect(tester.takeException(), isNull);
      final again = tester.getRect(find.widgetWithText(TextButton, 'Send again'));
      expect(again.top, greaterThanOrEqualTo(tester.getRect(find.widgetWithText(TextButton, 'May not have arrived')).bottom));
      expect(again.right, lessThanOrEqualTo(390));
    });

    testWidgets('"May not have arrived" is quiet, not red: the words and the reason are in the muted ink, the mark in the bubble\'s own, and "Send again" stays', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(hillId, hill, 'Is the gate open?', DeliveryState.notConfirmed, outboxId: 1);
      await openChat(tester, scene, hill);
      final words = find.widgetWithText(TextButton, 'May not have arrived');
      final style = tester.widget<RichText>(find.descendant(of: words, matching: find.byType(RichText))).text.style!;
      expect(style.color, StafettColors.light.inkMuted);
      expect(style.fontWeight, StafettType.regular);
      await tester.tap(words);
      await tester.pump();
      final why = tester.widget<Text>(find.byKey(const Key('problem-words')));
      expect(why.data, 'No answer came back to the message. The other radio may be off or out of reach.');
      expect(why.style!.color, StafettColors.light.inkMuted);
      expect(find.widgetWithText(TextButton, 'Send again'), findsOneWidget);
      expect(markUnder(tester, 'Is the gate open?').color, StafettColors.light.onBubbleOwn);
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        expect(text.style?.color, isNot(StafettColors.light.warning), reason: '${text.data}: red is for "Not sent" only');
      }
    });

    testWidgets('not confirmed says how often the message went out: a direct one, and one on a channel', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.addOutgoing(
        hillId,
        const OutgoingMessage(id: 1, channelIndex: null, text: 'Twice', senderTime: 1, state: DeliveryState.notConfirmed, attempts: 2),
        title: hill,
      );
      await scene.wrote(trailId, '#vandring', 'Once', DeliveryState.notConfirmed, outboxId: 2);
      await openChat(tester, scene, hill);
      await tester.tap(find.text('May not have arrived'));
      await tester.pump();
      expect(find.text('The message went out twice and no answer came back. The other radio may be off or out of reach.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await showGroups(tester);
      await tester.tap(find.text('#vandring'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('May not have arrived'));
      await tester.pump();
      expect(find.text('No relay was heard passing the message on. Radios close by may still have it.'), findsOneWidget);
    });
  });

  group('sent from another radio than the first', () {
    Future<Scene> mixed(WidgetTester tester) async {
      final scene = await really(tester, () => Scene.open());
      var id = 0;
      for (final (text, from, state) in [
        ('From the first', null, DeliveryState.delivered),
        ('One', 'Spare', DeliveryState.delivered),
        ('Two', 'Spare', DeliveryState.notConfirmed),
        ('Three', 'Hut', DeliveryState.delivered),
        ('First again', null, DeliveryState.delivered),
      ]) {
        id++;
        await scene.store.addOutgoing(
          hillId,
          OutgoingMessage(id: id, channelIndex: null, text: text, senderTime: id, state: state, attempts: 1),
          title: hill,
          sentFrom: from,
        );
      }
      return scene;
    }

    testWidgets('is said under the last of those sent from it in a row, and nowhere else', (tester) async {
      await openChat(tester, await mixed(tester), hill);
      expect([for (final text in tester.widgetList<Text>(find.textContaining('Sent from'))) text.data], unorderedEquals(['Sent from Spare', 'Sent from Hut']));
      final spare = tester.getRect(find.text('Sent from Spare'));
      expect(spare.top, greaterThanOrEqualTo(tester.getRect(blockOf('Two')).bottom));
      expect(spare.bottom, lessThanOrEqualTo(tester.getRect(find.widgetWithText(TextButton, 'Send again')).top));
      expect(tester.getRect(find.text('Sent from Hut')).bottom, lessThanOrEqualTo(tester.getRect(blockOf('First again')).top));
    });

    testWidgets('is said again after a pause, where a new run of bubbles begins', (tester) async {
      final scene = await really(tester, () => Scene.open());
      for (final (id, text) in [(1, 'Before'), (2, 'After')]) {
        await scene.store.addOutgoing(
          hillId,
          OutgoingMessage(id: id, channelIndex: null, text: text, senderTime: id, state: DeliveryState.delivered, attempts: 1),
          title: hill,
          sentFrom: 'Spare',
        );
        scene.time = noon.add(ChatScreen.together * 2);
      }
      await openChat(tester, scene, hill);
      expect(find.text('Sent from Spare'), findsNWidgets(2));
    });

    testWidgets('is not said under one that was not sent, and is then said under the last that was', (tester) async {
      final scene = await really(tester, () => Scene.open());
      for (final (id, text, state) in [
        (1, 'Out', DeliveryState.delivered),
        (2, 'Out too', DeliveryState.delivered),
        (3, 'Stopped', DeliveryState.failed),
      ]) {
        await scene.store.addOutgoing(
          hillId,
          OutgoingMessage(id: id, channelIndex: null, text: text, senderTime: id, state: state, attempts: 1),
          title: hill,
          sentFrom: 'Spare',
        );
      }
      await openChat(tester, scene, hill);
      final said = tester.getRect(find.text('Sent from Spare'));
      expect(said.top, greaterThanOrEqualTo(tester.getRect(blockOf('Out too')).bottom));
      expect(said.bottom, lessThanOrEqualTo(tester.getRect(blockOf('Stopped')).top));
    });

    testWidgets('is not said when every message went through the first', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      expect(find.textContaining('Sent from'), findsNothing);
    });

    for (final (name, mode, scale) in [('light', ThemeMode.light, 1.0), ('dark', ThemeMode.dark, 1.0), ('large', ThemeMode.light, 2.0)]) {
      testWidgets('how it looks, $name', (tester) async {
        await openChat(tester, await mixed(tester), hill, mode: mode, textScale: scale);
        expect(tester.takeException(), isNull);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_sent_from_$name.png'));
      });
    }
  });

  group('replies that wait for a radio that is away', () {
    final spareKey = ConversationId.contactKey(Uint8List.fromList([...selfInfoFrame()]..[4] = 0xB0).sublist(4, 36)).value.substring(2);
    const words = 'Replies may wait until Spare is back.';
    final line = find.byKey(const Key('replies-wait'));

    Future<(Scene, ScriptedLink)> withSpare(WidgetTester tester, {ConversationId? id, DeliveryState state = DeliveryState.delivered}) async {
      final scene = await really(tester, () => Scene.open());
      final (link, _) = await really(tester, () => app_test.second(scene.bench, name: 'Spare'));
      await scene.store.addOutgoing(
        id ?? hillId,
        OutgoingMessage(id: 1, channelIndex: id == null ? null : 2, text: 'Are you home?', senderTime: 1, state: state, attempts: 1),
        title: id == null ? hill : '#vandring',
        outbox: 'spare',
        radio: spareKey,
      );
      return (scene, link);
    }

    testWidgets('are told of in one line while it is away, and not while it is there', (tester) async {
      final (scene, link) = await withSpare(tester);
      await openChat(tester, scene, hill);
      expect(line, findsNothing);
      link.drop();
      await radioAnswers(tester);
      expect(tester.widget<Text>(line).data, words);
      expect(tester.getRect(line).bottom, lessThanOrEqualTo(tester.getRect(find.byType(TextField)).top));
      await really(tester, link.open);
      await radioAnswers(tester);
      expect(line, findsNothing);
    });

    testWidgets('are not told of when the last message went through a radio that is there', (tester) async {
      final (scene, link) = await withSpare(tester);
      link.drop();
      await openChat(tester, scene, hill);
      expect(line, findsOneWidget);
      await write(tester, 'I am back');
      await pressSend(tester);
      await radioAnswers(tester);
      expect(line, findsNothing);
    });

    testWidgets('go by the last message that was sent, not by one that failed', (tester) async {
      final (scene, link) = await withSpare(tester);
      await scene.store.addOutgoing(
        hillId,
        const OutgoingMessage(id: 2, channelIndex: null, text: 'No', senderTime: 2, state: DeliveryState.failed, attempts: 1),
        title: hill,
      );
      link.drop();
      await openChat(tester, scene, hill);
      expect(line, findsOneWidget);
    });

    testWidgets('are not told of in a group', (tester) async {
      final (scene, link) = await withSpare(tester, id: ConversationId.channel(trailSlot));
      link.drop();
      await openChat(tester, scene, '#vandring');
      expect(line, findsNothing);
    });

    for (final (name, mode, scale) in [('light', ThemeMode.light, 1.0), ('dark', ThemeMode.dark, 1.0), ('large', ThemeMode.light, 2.0)]) {
      testWidgets('how it looks, $name', (tester) async {
        final (scene, link) = await withSpare(tester);
        link.drop();
        await openChat(tester, scene, hill, mode: mode, textScale: scale);
        expect(tester.takeException(), isNull);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_replies_wait_$name.png'));
      });
    }
  });

  group('send again', () {
    testWidgets('is offered by every message that was not sent or not confirmed, and by no other', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      expect(find.widgetWithText(TextButton, 'Send again'), findsNWidgets(2));
      for (final text in ['Is the gate open?', 'I brought the spare antenna']) {
        expect(
          find.descendant(of: find.ancestor(of: find.text(text), matching: find.byType(Column)).first, matching: find.text('Send again')),
          findsOneWidget,
        );
      }
      expect(tester.getSize(find.widgetWithText(TextButton, 'Send again').first).height, greaterThanOrEqualTo(Shape.touch));
    });

    testWidgets('sends a new message with the same text, and leaves the old one as it is', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(hillId, hill, 'Is the gate open?', DeliveryState.notConfirmed, outboxId: 802);
      await openChat(tester, scene, hill);
      final sent = scene.bench.count(cmdSendDirect);
      await tester.tap(find.text('Send again'));
      await radioAnswers(tester);
      expect(scene.bench.count(cmdSendDirect), sent + 1);
      final kept = await scene.store.messages(hillId);
      expect([for (final m in kept) m.text], ['Is the gate open?', 'Is the gate open?']);
      expect(kept.first.state, DeliveryState.notConfirmed);
      expect(kept.last.state, DeliveryState.sent);
      expect(find.text('Is the gate open?'), findsNWidgets(2));
      expect(find.text('Send again'), findsOneWidget, reason: 'the old one still offers it');
    });

    testWidgets('nothing is sent again by itself', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      await really(tester, () => scene.bench.pass(const Duration(hours: 1)));
      await radioAnswers(tester);
      expect(scene.bench.count(cmdSendDirect), 0);
      expect(await scene.store.messages(hillId), hasLength(6));
    });

    testWidgets('with no radio connected it says so, and adds no message', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      await really(tester, () async {
        scene.bench.link.drop();
        await scene.bench.settle();
      });
      await tester.tap(find.text('Send again').last);
      await radioAnswers(tester);
      expect(find.byKey(const Key('send-refusal')), findsOneWidget);
      expect(await scene.store.messages(hillId), hasLength(6));
    });
  });

  group('the field to write in', () {
    testWidgets('one field and one button; the button sends, and the field is empty after', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(trailId, title: '#vandring');
      await openChat(tester, scene, '#vandring');
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.bySemanticsLabel('Send'), findsOneWidget);
      await write(tester, 'Trail is clear');
      await pressSend(tester);
      expect(scene.bench.count(cmdSendChannel), 1);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
      expect(blockOf('Trail is clear'), findsOneWidget);
      expect((await scene.store.messages(trailId)).single.text, 'Trail is clear');
    });

    testWidgets('right after a change of radio it asks to wait for the groups, and stops asking when they are read', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(trailId, title: '#vandring');
      await openChat(tester, scene, '#vandring');
      final self = selfInfoFrame()..[4] = 0xB0;
      await really(tester, () async {
        scene.bench.link.drop();
        await scene.bench.settle();
        scene.bench.radio.before = (f) => switch (f[0]) {
          cmdAppStart => [self],
          cmdGetChannel => [[1, 4]],
          _ => null,
        };
        await scene.bench.app.connect();
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
      await write(tester, 'Trail is clear');
      await pressSend(tester);
      final said = find.textContaining('still asking the radio which groups it has');
      expect(said, findsOneWidget);
      expect(find.textContaining('Join it again'), findsNothing);
      expect(scene.bench.count(cmdSendChannel), 0);
      await really(tester, () async {
        scene.bench.radio.before = (f) => f[0] == cmdAppStart ? [self] : null;
        await scene.bench.pass(ChannelList.readAgainAfter);
      });
      await tester.pumpAndSettle();
      expect(said, findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Trail is clear');
      await pressSend(tester);
      expect(scene.bench.count(cmdSendChannel), 1);
    });

    testWidgets('with nothing written, or only spaces, the button does nothing', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      expect(sendButton(tester).onPressed, isNull);
      await write(tester, '   ');
      expect(sendButton(tester).onPressed, isNull);
      await write(tester, 'a');
      expect(sendButton(tester).onPressed, isNotNull);
    });

    testWidgets('what is left shows only near the limit, and counts bytes, not letters', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      final limit = Outbox.mostDirectBytes;
      await write(tester, 'a' * (limit - 21));
      expect(find.byKey(const Key('room-left')), findsNothing);
      await write(tester, 'a' * (limit - 20));
      expect(find.text('Room for about 20 more letters.'), findsOneWidget, reason: '"more" of what is said');
      await write(tester, '${'a' * (limit - 20)}åä');
      expect(find.text('Room for about 16 more letters.'), findsOneWidget, reason: 'å and ä are two bytes each, hence "about"');
      await write(tester, 'a' * limit);
      expect(find.text('No room for more.'), findsOneWidget);
      expect(sendButton(tester).onPressed, isNotNull, reason: 'exactly full may be sent');
    });

    testWidgets('past the limit: it says by how much, in bold, and the button does nothing', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      await write(tester, '${'a' * (Outbox.mostDirectBytes - 1)}ö');
      final words = tester.widget<Text>(find.byKey(const Key('room-left')));
      expect(words.data, 'Too long by 1 letter.');
      expect(words.style!.fontWeight, StafettType.bold);
      expect(words.style!.color, StafettColors.light.warning);
      expect(sendButton(tester).onPressed, isNull);
      await tester.tap(find.byType(FilledButton));
      await radioAnswers(tester);
      expect(scene.bench.count(cmdSendDirect), 0);
    });

    testWidgets('a channel has less room than a direct chat: the radio\'s name goes out with the text', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(trailId, title: '#vandring');
      await openChat(tester, scene, '#vandring');
      final limit = scene.bench.app.outbox.mostChannelBytes;
      expect(limit, lessThan(Outbox.mostDirectBytes));
      await write(tester, 'a' * (limit + 2));
      expect(find.text('Too long by 2 letters.'), findsOneWidget);
    });

    testWidgets('the button is as high as the field and at least a thumb wide', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      final button = tester.getRect(find.byType(FilledButton));
      final field = tester.getRect(find.byType(TextField));
      expect(button.height, field.height);
      expect(button.width, greaterThanOrEqualTo(Shape.touch));
      expect(button.bottom, field.bottom);
    });

    testWidgets('the button is round, and the field is round like a bubble', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      final button = tester.getSize(find.byType(FilledButton));
      expect(button.width, button.height);
      Material material() => tester.widget<Material>(find.descendant(of: find.byType(FilledButton), matching: find.byType(Material)));
      expect(material().shape, isA<CircleBorder>());
      expect(material().color, StafettColors.light.surface, reason: 'nothing to send: not the accent');
      await write(tester, 'a');
      expect(material().color, StafettColors.light.accent);
      final border = tester.widget<TextField>(find.byType(TextField)).decoration!.enabledBorder! as OutlineInputBorder;
      expect(border.borderRadius, BorderRadius.circular(24));
    });

    testWidgets('the field grows with what is written, to six lines and no further', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      final one = tester.getSize(find.byType(TextField)).height;
      await write(tester, 'a\nb\nc');
      expect(tester.getSize(find.byType(TextField)).height, one + 2 * 26);
      await write(tester, 'a\nb\nc\nd\ne\nf\ng\nh');
      expect(tester.getSize(find.byType(TextField)).height, one + 5 * 26);
    });
  });

  group('with no radio connected', () {
    TextField field(WidgetTester tester) => tester.widget<TextField>(find.byKey(const Key('message')));

    testWidgets('the field is switched off and says why, the send button is off, and nothing is stored or sent', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      expect(field(tester).enabled, isFalse);
      expect(field(tester).decoration!.hintText, 'Your radio is not connected');
      expect(sendButton(tester).onPressed, isNull);
      await pressSend(tester);
      expect(find.byKey(const Key('send-refusal')), findsNothing, reason: 'nothing was tried, so nothing failed');
      expect(await scene.store.messages(hillId), hasLength(1));
      expect(scene.bench.count(cmdSendDirect), 0);
    });

    testWidgets('when the radio connects the field is on again, with its usual hint', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      expect(field(tester).enabled, isFalse);
      await really(tester, () async {
        await scene.bench.app.connect();
        await scene.bench.settle();
      });
      await radioAnswers(tester);
      expect(field(tester).enabled, isTrue);
      expect(field(tester).decoration!.hintText, 'Message');
      expect(scene.bench.count(cmdSendDirect), 0);
      await write(tester, 'Yes, at the cabin');
      await pressSend(tester);
      expect(scene.bench.count(cmdSendDirect), 1);
    });

    testWidgets('a radio that goes out of reach while the chat is open: what was typed stays, and cannot be sent', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(trailId, title: '#vandring');
      await openChat(tester, scene, '#vandring');
      await write(tester, 'Anyone there?');
      expect(sendButton(tester).onPressed, isNotNull);
      await really(tester, () async {
        scene.bench.link.drop(LinkFault.outOfRange);
        await scene.bench.settle();
      });
      await tester.pump();
      expect(field(tester).enabled, isFalse);
      expect(field(tester).controller!.text, 'Anyone there?');
      expect(sendButton(tester).onPressed, isNull);
      await pressSend(tester);
      expect(await scene.store.messages(trailId), isEmpty);
    });

    testWidgets('a person the radio has dropped: the sentence says that, and not that the radio is away', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts.removeWhere((c) => c[1] == 1)));
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      await write(tester, 'Yes');
      await pressSend(tester);
      expect(
        find.text('The radio no longer has this person in its list, so the message was not sent. They are back when the radio hears theirs again.'),
        findsOneWidget,
      );
    });
  });

  group('message this person', () {
    testWidgets('a long press on somebody\'s message in a channel offers a chat with its sender, and opens it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text('Thanks. Taking the south side then'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('sheet-name'))).data, tall, reason: 'the sheet says who it is about');
      await tester.tap(find.widgetWithText(FilledButton, 'Message $tall'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AppBar), matching: find.text(tall)), findsOneWidget);
      expect((await scene.store.conversation(ConversationId.contact(tallContact)))!.title, tall);
      await write(tester, 'Which way did you take?');
      await pressSend(tester);
      expect((await scene.store.messages(ConversationId.contact(tallContact))).single.text, 'Which way did you take?');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('#vandring')), findsOneWidget, reason: 'back is the channel');
    });

    testWidgets('a tap on the sender\'s picture offers the same', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      final pictures = tester.widgetList<SenderPicture>(picturesInList).toList();
      expect(pictures, hasLength(4), reason: 'one for each run of somebody else');
      await tester.tap(picturesInList.at(pictures.indexWhere((p) => p.name == tall)));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('sheet-name'))).data, tall);
      expect(find.widgetWithText(FilledButton, 'Message $tall'), findsOneWidget);
    });

    testWidgets('the sheet is a panel: a round top, the chat dimmed behind it, and "Cancel" closes it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text('Thanks. Taking the south side then'));
      await tester.pumpAndSettle();
      final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
      expect(
        sheet.shape,
        const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Shape.bubble))),
      );
      final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
      expect(barrier.color, StafettColors.light.scrim);
      expect(barrier.color!.a, inExclusiveRange(0.2, 0.6), reason: 'the chat is dimmed, not hidden');
      final picture = find.descendant(of: find.byType(BottomSheet), matching: find.byType(SenderPicture));
      expect(tester.widget<SenderPicture>(picture).name, tall);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(await scene.store.conversation(ConversationId.contact(tallContact)), isNull, reason: 'nothing was opened');
    });

    testWidgets('the place to tap around the picture is 48 by 48', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, '$tall: Thanks');
      await openChat(tester, scene, '#vandring');
      final place = find.ancestor(of: picturesInList, matching: find.byType(InkWell));
      expect(tester.getSize(place), const Size(48, 48));
    });

    testWidgets('the press may be on the text or the time', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text('Anyone at the shelter today?'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('sheet-name'))).data, lake);
      await tester.tapAt(const Offset(195, 100));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing, reason: 'a tap outside closes it');
      await tester.longPress(find.text('10:26'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('sheet-name'))).data, lake);
    });

    testWidgets('a sender the radio does not know: it says so and offers nothing', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, '$bog: Hello from the bog');
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text(bog));
      await tester.pumpAndSettle();
      expect(
        find.text('Nobody named $bog is in the radio\'s list of people. A direct chat can start when the radio has heard theirs.'),
        findsOneWidget,
      );
      expect(find.textContaining('Message '), findsNothing);
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget, reason: 'a way out is shown');
    });

    testWidgets('a name from before a rename: "Did you mean" the one person, and its button opens that chat', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts.add(contactFrame(seed: 200, name: ridgeNew))));
      await scene.heardOnChannel(trailSlot, '$ridgeOld: Snow on the ridge');
      await openChat(tester, scene, '#vandring');
      await tester.tap(picturesInList.first);
      await tester.pumpAndSettle();
      expect(find.text('Nobody in the radio\'s list of people has exactly this name. Did you mean $ridgeNew?'), findsOneWidget);
      expect(find.textContaining('Nobody named'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Message $ridgeNew'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AppBar), matching: find.text(ridgeNew)), findsOneWidget);
      final key = contactFrame(seed: 200).sublist(1, 33);
      expect((await scene.store.conversation(ConversationId.contactKey(key)))!.title, ridgeNew);
    });

    testWidgets('two people with a close name: no suggestion, "Nobody named" as before', (tester) async {
      final scene = await really(
        tester,
        () => Scene.open(
          radio: meshRadio()
            ..contacts.add(contactFrame(seed: 200, name: ridgeNew))
            ..contacts.add(contactFrame(seed: 210, name: 'SE-SKA-Ridge-1A2B')),
        ),
      );
      await scene.heardOnChannel(trailSlot, '$ridgeOld: Snow on the ridge');
      await openChat(tester, scene, '#vandring');
      await tester.tap(picturesInList.first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Nobody named $ridgeOld'), findsOneWidget);
      expect(find.byKey(const Key('did-you-mean')), findsNothing);
      expect(find.textContaining('Message '), findsNothing);
    });

    testWidgets('a repeater by that name is not a person to write to', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, '$mast: Hello');
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text(mast));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nobody named $mast'), findsOneWidget);
    });

    testWidgets('two people with the sender\'s name: it says so and does not pick one', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts.add(contactFrame(seed: 200, name: hill))));
      await scene.heardOnChannel(trailSlot, '$hill: Which of us am I?');
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text(hill));
      await tester.pumpAndSettle();
      expect(find.text('The radio has heard 2 people named $hill. Stafett cannot tell which of them wrote this.'), findsOneWidget);
      expect(find.textContaining('Message '), findsNothing);
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget, reason: 'a way out is shown');
      expect([for (final c in await scene.store.conversations()) if (!c.id.isChannel) c], isEmpty, reason: 'no chat with either');
    });

    testWidgets('a screen reader gets it as a named action on the message', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, '$tall: Thanks');
      await openChat(tester, scene, '#vandring');
      final message = find.ancestor(of: find.text(tall), matching: find.byType(InkWell));
      expect(
        tester.getSemantics(message),
        isSemantics(
          hasLongPressAction: true,
          customActions: [const CustomSemanticsAction(label: 'Message $tall'), const CustomSemanticsAction(label: 'About $tall')],
        ),
      );
      final id = tester.getSemantics(message).id;
      tester.semantics.customAction(
        find.semantics.byPredicate((node) => node.id == id),
        const CustomSemanticsAction(label: 'Message $tall'),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('sheet-name'))).data, tall);
      handle.dispose();
    });

    testWidgets('your own messages and a direct chat\'s offer no other person', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      await tester.longPress(find.text('Are you coming up to the mast tomorrow?'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Message '), findsNothing);
      expect(find.byKey(const Key('sheet-name')), findsNothing, reason: 'the sheet offers the text only');
    });
  });

  group('copy a message', () {
    /// What the app put on the phone's clipboard, in the order it did.
    List<String> clipboard(WidgetTester tester) {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      return copied;
    }

    /// The phone's Android version, for this test only.
    void onAndroid(int? version) {
      androidVersion = () async => version;
      addTearDown(() => androidVersion = askPhone);
    }

    /// A long press on [text], then "Copy the text", and time for a note to come up.
    Future<void> copy(WidgetTester tester, String text) async {
      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('copy-text')));
      await tester.pumpAndSettle();
    }

    test('Stafett says "Copied." itself only on Android older than 13, which shows nothing of its own', () {
      expect(appSaysCopied(32), isTrue, reason: 'Android 12L');
      expect(appSaysCopied(26), isTrue);
      expect(appSaysCopied(33), isFalse, reason: 'Android 13 shows its own');
      expect(appSaysCopied(35), isFalse);
      expect(appSaysCopied(null), isFalse, reason: 'a phone that does not say is taken for a new one');
    });

    testWidgets('on Android 12 a copy is followed by Stafett\'s own short "Copied."', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      final copied = clipboard(tester);
      onAndroid(32);
      await copy(tester, 'Are you coming up to the mast tomorrow?');
      expect(copied, ['Are you coming up to the mast tomorrow?']);
      expect(tester.widget<Text>(find.byKey(const Key('copied'))).data, 'Copied.');
    });

    testWidgets('on Android 13 and newer Stafett says nothing after a copy: the phone shows its own', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      final copied = clipboard(tester);
      onAndroid(33);
      await copy(tester, 'Are you coming up to the mast tomorrow?');
      expect(copied, ['Are you coming up to the mast tomorrow?']);
      expect(find.byKey(const Key('copied')), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how "Copied." looks on Android 12, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await everyState(scene);
        await openChat(tester, scene, hill, mode: mode);
        clipboard(tester);
        onAndroid(32);
        await copy(tester, 'Are you coming up to the mast tomorrow?');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_copied_${mode.name}.png'));
      });
    }

    testWidgets('a long press on somebody\'s message in a direct chat copies its text', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      final copied = clipboard(tester);
      await tester.longPress(find.text('Are you coming up to the mast tomorrow?'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget, reason: 'a way out is shown');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Copy the text'));
      await tester.pumpAndSettle();
      expect(copied, ['Are you coming up to the mast tomorrow?']);
      expect(find.byType(BottomSheet), findsNothing, reason: 'the sheet closes');
    });

    testWidgets('your own message, also one that was not sent, can be copied', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      final copied = clipboard(tester);
      await tester.longPress(find.text('I brought the spare antenna'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('copy-text')));
      await tester.pumpAndSettle();
      expect(copied, ['I brought the spare antenna']);
    });

    testWidgets('in a group the sheet about the writer offers the text too, and the picture does not', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      final copied = clipboard(tester);
      await tester.longPress(find.text('Anyone at the shelter today?'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('sheet-name'))).data, lake);
      await tester.tap(find.byKey(const Key('copy-text')));
      await tester.pumpAndSettle();
      expect(copied, ['Anyone at the shelter today?'], reason: 'the text alone, without the writer\'s name');
      await tester.tap(picturesInList.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sheet-name')), findsOneWidget);
      expect(find.byKey(const Key('copy-text')), findsNothing, reason: 'a picture is a person, not a message');
    });
  });

  group('unread', () {
    testWidgets('opening the conversation clears its count', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      expect(find.bySemanticsLabel(RegExp('2 unread messages')), findsOneWidget);
      await tester.tap(find.text(tall));
      await tester.pumpAndSettle();
      expect((await scene.store.conversation(ConversationId.contact(tallContact)))!.unread, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('2 unread messages')), findsNothing);
    });

    testWidgets('what comes in while it is open is not unread; what comes after it was left is', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(tallContact, 'One', time: 1);
      await openChat(tester, scene, tall);
      await scene.heardFrom(tallContact, 'Two', time: 2);
      await tester.pump();
      await tester.pump();
      expect((await scene.store.conversation(ConversationId.contact(tallContact)))!.unread, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('unread')), findsNothing);
      await scene.heardFrom(tallContact, 'Three', time: 3);
      await tester.pump();
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('1 unread message')), findsOneWidget);
    });
  });

  group('the top bar', () {
    testWidgets('a channel: a back arrow, the picture of a group, the name, and "Group" under it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('#vandring')), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('Group')), findsOneWidget);
      final picture = find.descendant(of: find.byType(AppBar), matching: find.byType(SenderPicture));
      expect(tester.widget<SenderPicture>(picture).channel, isTrue);
      expect(find.descendant(of: picture, matching: find.byKey(const Key('group-mark'))), findsOneWidget);
      expect(find.descendant(of: picture, matching: find.byType(Text)), findsNothing, reason: 'the "#" is in the name only');
      expect(tester.getSize(picture), const Size(40, 40));
      expect(tester.getRect(picture).right, lessThan(tester.getRect(find.text('#vandring')).left));
      expect(tester.getRect(find.text('Group')).top, greaterThanOrEqualTo(tester.getRect(find.text('#vandring')).bottom));
      expect(find.descendant(of: find.byType(AppBar), matching: find.byType(BackButton)), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.byType(IconButton)), findsNWidgets(2), reason: 'the way back, and the three dots');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.byType(ChatScreen), findsNothing);
    });

    testWidgets('a person: the picture with their initial, the name, and when Stafett last heard from them', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = noon.subtract(const Duration(minutes: 5));
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      final picture = find.descendant(of: find.byType(AppBar), matching: find.byType(SenderPicture));
      expect(tester.widget<SenderPicture>(picture).channel, isFalse);
      expect(find.descendant(of: picture, matching: find.text('K')), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.byType(Text)), findsNWidgets(3), reason: 'the initial, the name and the line under it');
      final under = find.descendant(of: find.byType(AppBar), matching: find.byKey(const Key('bar-second')));
      expect(tester.widget<Text>(under).data, 'Last heard 5 min ago', reason: 'their message, newer than the advert the radio holds');
      expect(tester.getRect(under).top, greaterThanOrEqualTo(tester.getRect(find.descendant(of: find.byType(AppBar), matching: find.text(hill))).bottom));
      expect(find.text('Group'), findsNothing);
    });

    /// A radio whose list holds [hill] with an advert of [advert], seconds since the epoch.
    advertAt(int advert) => meshRadio()
      ..contacts.removeWhere((c) => c[1] == 1)
      ..contacts.add(contactFrame(seed: 1, name: hill, lastAdvert: advert));
    int seconds(DateTime at) => at.millisecondsSinceEpoch ~/ 1000;
    String? under(WidgetTester tester) {
      final line = find.descendant(of: find.byType(AppBar), matching: find.byKey(const Key('bar-second')));
      return line.evaluate().isEmpty ? null : tester.widget<Text>(line).data;
    }

    testWidgets('an advert newer than their last message is when they were last heard', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: advertAt(seconds(noon.subtract(const Duration(minutes: 2))))));
      scene.time = DateTime(2026, 12, 2, 17, 31);
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      expect(under(tester), 'Last heard 2 min ago');
    });

    testWidgets('an advert dated after now is the sender\'s wrong clock, and is left out', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: advertAt(seconds(noon.add(const Duration(days: 2))))));
      scene.time = DateTime(2026, 12, 2, 17, 31);
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      expect(under(tester), 'Last heard yesterday');
    });

    testWidgets('a person never heard has no line under the name', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: advertAt(0)));
      await scene.store.keepConversation(hillId, title: hill);
      await openChat(tester, scene, hill);
      expect(find.text(hill), findsWidgets);
      expect(under(tester), isNull);
      expect(find.descendant(of: find.byType(AppBar), matching: find.byType(Text)), findsNWidgets(2), reason: 'the initial and the name');
    });

    test('"Last heard" in the words of the app\'s other times', () {
      String said(DateTime at) => strings.lastHeard(at, noon, use24Hour: true);
      expect(said(noon.subtract(const Duration(seconds: 30))), 'Last heard just now');
      expect(said(noon.add(const Duration(seconds: 30))), 'Last heard just now', reason: 'a clock a little ahead');
      expect(said(noon.subtract(const Duration(minutes: 1))), 'Last heard 1 min ago');
      expect(said(noon.subtract(const Duration(minutes: 59))), 'Last heard 59 min ago');
      expect(said(DateTime(2026, 12, 3, 9, 5)), 'Last heard today at 09:05');
      expect(said(DateTime(2026, 12, 2, 23, 50)), 'Last heard yesterday');
      expect(said(DateTime(2026, 12, 1, 8)), 'Last heard Tuesday');
      expect(said(DateTime(2023, 11, 14)), 'Last heard ${strings.listTime(DateTime(2023, 11, 14), noon, use24Hour: true)}');
      expect(said(DateTime(2023, 11, 14)), contains('2023'));
    });

    testWidgets('with the phone\'s text set large, the bar grows to hold both lines', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      phone(tester);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), alwaysUse24HourFormat: true, textScaler: TextScaler.linear(2)),
          child: StafettApp(app: scene.bench.app, hasRadio: true, now: () => noon, useInheritedMediaQuery: true),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('#vandring'));
      await tester.pumpAndSettle();
      final bar = tester.getRect(find.byType(AppBar));
      final name = tester.getRect(find.descendant(of: find.byType(AppBar), matching: find.text('#vandring')));
      final under = tester.getRect(find.text('Group'));
      expect(name.height, closeTo(1.3 * 26, 0.5), reason: 'the bar\'s text grows to 1.3 times and no further');
      expect(under.height, closeTo(1.3 * 20, 0.5));
      expect(bar.height, greaterThan(56));
      expect(name.top, greaterThanOrEqualTo(bar.top));
      expect(under.bottom, lessThanOrEqualTo(bar.bottom));
      expect(tester.takeException(), isNull);
    });

    for (final textScale in [1.0, 2.0]) {
      testWidgets('the longest name a radio keeps, above a group message, text $textScale', (tester) async {
        const longest = 'SE-JKG-Almserum-MobilRp-Norra-7'; // 31 characters
        final scene = await really(tester, () => Scene.open());
        await really(tester, () => scene.heardOnChannel(trailSlot, '$longest: Hello', time: 1));
        phone(tester);
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: const Size(390, 844), alwaysUse24HourFormat: true, textScaler: TextScaler.linear(textScale)),
            child: StafettApp(app: scene.bench.app, hasRadio: true, now: () => noon, useInheritedMediaQuery: true),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.tap(find.text('#vandring'));
        await tester.pumpAndSettle();
        final name = tester.renderObject<RenderParagraph>(find.text(longest));
        expect(name.didExceedMaxLines, isFalse);
        expect(name.size.height, textScale == 1 ? lessThan(25) : greaterThan(50), reason: 'one line, or a second at the largest text');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a title too long for the bar is cut, in one line', (tester) async {
      final scene = await really(tester, () => Scene.open());
      const long = 'SE-XXX-A-very-long-name-on-a-hill-1A2B';
      await scene.store.keepConversation(hillId, title: long);
      await openChat(tester, scene, long);
      final title = tester.getRect(find.descendant(of: find.byType(AppBar), matching: find.text(long)));
      expect(title.height, 26);
      expect(title.right, lessThanOrEqualTo(tester.getRect(find.byKey(const Key('chat-menu'))).left), reason: 'the name stops before the three dots');
    });
  });

  group('blocking, on a radio that can', () {
    /// A lou radio with a console that keeps its list of blocked senders.
    // No type is written for the pair: Flutter has a widget called Radio too.
    louRadio({List<String> blocked = const []}) {
      final console = Console()..blocked = [...blocked];
      final radio = meshRadio()
        ..version = 'v1.19.0-lou-22'
        ..consoleAnswer = console.answerLine;
      return (radio, console);
    }

    Future<void> act(WidgetTester tester) async {
      await tester.pumpAndSettle();
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
    }

    testWidgets('a stock radio offers no blocking, in the sheet or behind the three dots', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text('Thanks. Taking the south side then'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('block-name')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('block-person')), findsNothing);
    });

    testWidgets('a name in a group is blocked from its sheet, with what that does and does not do, and unblocked from the same place', (tester) async {
      final (radio, console) = louRadio();
      final scene = await really(tester, () => Scene.open(radio: radio));
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text('Thanks. Taking the south side then'));
      await tester.pumpAndSettle();
      expect(find.text('Block $tall in groups'), findsOneWidget);
      expect(find.textContaining('A name can be changed'), findsOneWidget);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_block_name_light.png'));
      await tester.tap(find.byKey(const Key('block-name')));
      await act(tester);
      expect(console.blocked, ['name $tall']);
      expect(find.byKey(const Key('sheet-name')), findsNothing, reason: 'the sheet closed');
      await tester.longPress(find.text('Thanks. Taking the south side then'));
      await tester.pumpAndSettle();
      expect(find.text('Unblock $tall'), findsOneWidget);
      expect(find.textContaining('A name can be changed'), findsNothing);
      await tester.tap(find.byKey(const Key('block-name')));
      await act(tester);
      expect(console.blocked, isEmpty);
    });

    testWidgets('a group has no "block" behind its three dots: a group is not a sender', (tester) async {
      final (radio, _) = louRadio();
      final scene = await really(tester, () => Scene.open(radio: radio));
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('block-person')), findsNothing);
    });

    testWidgets('a person is blocked by their whole key from the three dots of their chat, and unblocked there', (tester) async {
      final (radio, console) = louRadio();
      final scene = await really(tester, () => Scene.open(radio: radio));
      await scene.heardFrom(tallContact, 'hello');
      await openChat(tester, scene, tall);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block $tall'));
      await act(tester);
      expect(console.blocked, ['key ${key(80).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}']);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Block $tall'), findsNothing);
      await tester.tap(find.text('Unblock $tall'));
      await act(tester);
      expect(console.blocked, isEmpty);
    });

    testWidgets('a full list is said, with where to make room, and the radio is not asked', (tester) async {
      final (radio, console) = louRadio(blocked: [for (var i = 0; i < 8; i++) 'name n$i']);
      final scene = await really(tester, () => Scene.open(radio: radio));
      await scene.heardFrom(tallContact, 'hello');
      await openChat(tester, scene, tall);
      console.lines.clear();
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block $tall'));
      await act(tester);
      expect(find.text('Your radio\'s list of blocked people is full. Unblock one in Settings first.'), findsOneWidget);
      expect(console.lines, isEmpty);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('said')), findsNothing);
    });

    testWidgets('with a full list somebody on it can still be unblocked from their chat', (tester) async {
      final tallKey = key(80).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final (radio, console) = louRadio(blocked: ['key $tallKey', for (var i = 1; i < 8; i++) 'name n$i']);
      final scene = await really(tester, () => Scene.open(radio: radio));
      await scene.heardFrom(tallContact, 'hello');
      await openChat(tester, scene, tall);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unblock $tall'));
      await act(tester);
      expect(find.byKey(const Key('said')), findsNothing);
      expect(console.blocked.length, 7);
      expect(console.blocked, isNot(contains('key $tallKey')));
    });

    testWidgets('a block the radio refuses is said, and nothing is blocked', (tester) async {
      final (radio, console) = louRadio();
      radio.console = {'block name $tall': 'Error, a key is 12 to 64 hex digits, a name 1 to 32 bytes'};
      final scene = await really(tester, () => Scene.open(radio: radio));
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text('Thanks. Taking the south side then'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('block-name')));
      await act(tester);
      expect(find.text('The radio did not change that. Try again.'), findsOneWidget);
      expect(console.blocked, isEmpty);
    });
  });

  group('the three dots in a chat', () {
    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
    }

    Future<void> pick(WidgetTester tester, String words) async {
      await openMenu(tester);
      await tester.tap(find.text(words));
      await tester.pumpAndSettle();
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
    }

    /// The group's page from the top bar, and its region's row.
    Future<void> openRegion(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('bar-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('group-page-region')));
      await tester.pumpAndSettle();
    }

    testWidgets('at the right of the top bar, a thumb wide, with "Mute" and "Delete chat" and nothing else', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      final dots = find.byKey(const Key('chat-menu'));
      expect(find.descendant(of: find.byType(AppBar), matching: dots), findsOneWidget);
      expect(tester.getSize(dots).shortestSide, greaterThanOrEqualTo(Shape.touch));
      expect(tester.getRect(dots).right, 390 - Space.xs);
      expect(find.byTooltip('More'), findsOneWidget);
      expect(find.text('Mute'), findsNothing);
      await openMenu(tester);
      expect(find.byType(PopupMenuItem<VoidCallback>), findsNWidgets(2));
      expect(tester.getTopLeft(find.text('Mute')).dy, lessThan(tester.getTopLeft(find.text('Delete chat')).dy));
      for (final words in ['Mute', 'Delete chat']) {
        expect(tester.getSize(find.widgetWithText(PopupMenuItem<VoidCallback>, words)).height, greaterThanOrEqualTo(Shape.touch));
      }
    });

    testWidgets('in a group, "Region for this group" is not behind the three dots: it is on the group\'s page', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await openMenu(tester);
      expect(find.byType(PopupMenuItem<VoidCallback>), findsNWidgets(2));
      expect(find.text('Region for this group'), findsNothing);
      expect(find.text('Mute'), findsOneWidget);
      expect(find.text('Delete chat'), findsOneWidget);
    });

    testWidgets('a group with no region in its name: the same as the app, then no region, then one typed, kept for this group only and nothing sent', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      final sent = scene.bench.link.sent.length;
      final app = scene.bench.app;
      final inUse = find.byKey(const Key('group-region-in-use'));
      await openRegion(tester);
      expect(app.status.scope.scope, isNull, reason: 'the bench knows no country');
      expect(tester.widget<Text>(inUse).data, 'In use now: none, the same as the app.');
      expect(find.byKey(const Key('group-region-name')), findsNothing, reason: 'the name gives none');
      expect(find.descendant(of: find.byKey(const Key('group-region-app')), matching: find.byKey(const Key('group-region-dot'))), findsOneWidget);

      await tester.tap(find.byKey(const Key('group-region-none')));
      await tester.pump();
      expect(app.groupRegions.of(trailId), const GroupRegion.none());
      expect(tester.widget<Text>(inUse).data, 'In use now: none, chosen by you.');

      await tester.enterText(find.byKey(const Key('group-region-field')), 'Bad Name');
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('group-region-form'))).data, startsWith('That is not a region name.'));
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('group-region-use'))).onPressed, isNull);
      await tester.enterText(find.byKey(const Key('group-region-field')), '#SE-JKP');
      await tester.pump();
      await tester.tap(find.byKey(const Key('group-region-use')));
      await tester.pump();
      expect(app.groupRegions.of(trailId), GroupRegion.named('se-jkp'));
      expect(app.groupRegions.of(ConversationId.channel(publicSlot)), const GroupRegion.automatic());
      expect(tester.widget<Text>(inUse).data, 'In use now: se-jkp, chosen by you.');

      await tester.ensureVisible(find.byKey(const Key('group-region-app')));
      await tester.tap(find.byKey(const Key('group-region-app')));
      await tester.pump();
      expect(app.groupRegions.of(trailId), const GroupRegion.automatic());
      await really(tester, () => app.groupRegions.saved);
      expect(scene.bench.link.sent, hasLength(sent), reason: 'the radio is told nothing until a message is sent');
    });

    testWidgets('a group whose name ends with a region: from the name, and "Same as the app" holds over it', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: regionRadio()));
      await scene.heardOnChannel(regionSlot, '$hill: Test');
      await openChat(tester, scene, '#test-se-jkp');
      await openRegion(tester);
      final inUse = find.byKey(const Key('group-region-in-use'));
      expect(tester.widget<Text>(inUse).data, 'In use now: se\u2011jkp, from the group\'s name.');
      expect(find.descendant(of: find.byKey(const Key('group-region-name')), matching: find.byKey(const Key('group-region-dot'))), findsOneWidget);
      await tester.tap(find.byKey(const Key('group-region-app')));
      await tester.pump();
      expect(scene.bench.app.groupRegions.of(ConversationId.channel(regionSlot)), const GroupRegion.app());
      expect(tester.widget<Text>(inUse).data, startsWith('In use now: '));
      expect(tester.widget<Text>(inUse).data, endsWith(', the same as the app.'));
      await tester.tap(find.byKey(const Key('group-region-name')));
      await tester.pump();
      expect(scene.bench.app.groupRegions.of(ConversationId.channel(regionSlot)), const GroupRegion.automatic());
    });

    testWidgets('"Mute" is kept for this chat: the bar and the chat\'s row in the list show a small mark, and the menu then says "Unmute"', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await scene.heardFrom(lakeContact, 'Back at the cabin now');
      await openChat(tester, scene, hill);
      expect(find.byType(MutedMark), findsNothing);
      final sent = scene.bench.link.sent.length;
      await pick(tester, 'Mute');
      expect((await scene.store.conversation(hillId))!.muted, isFalse, reason: 'it asks for how long first');
      await tester.tap(find.byKey(const Key('mute-forever')));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect((await scene.store.conversation(hillId))!.muted, isTrue);
      expect((await scene.store.conversation(lakeId))!.muted, isFalse);
      expect(find.descendant(of: find.byType(AppBar), matching: find.byType(MutedMark)), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Muted')), findsOneWidget);
      expect(scene.bench.link.sent, hasLength(sent), reason: 'the radio is told nothing');
      await openMenu(tester);
      expect(find.text('Unmute'), findsOneWidget);
      expect(find.text('Mute'), findsNothing);
      await tester.tapAt(const Offset(20, 600));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.descendant(of: rowOf(hill), matching: find.byType(MutedMark)), findsOneWidget);
      expect(find.descendant(of: rowOf(lake), matching: find.byType(MutedMark)), findsNothing);
      final mark = tester.getRect(find.byType(MutedMark));
      expect(mark.height, 16, reason: 'small');
      expect(mark.right, lessThanOrEqualTo(390 - Space.m));
      expect(mark.top, greaterThan(tester.getRect(find.text(hill)).bottom - 1), reason: 'on the line of the latest message');
      await tester.tap(find.text(hill));
      await tester.pumpAndSettle();
      await pick(tester, 'Unmute');
      expect((await scene.store.conversation(hillId))!.muted, isFalse);
      expect(find.byType(MutedMark), findsNothing);
      handle.dispose();
    });

    testWidgets('a muted row keeps its unread count: the mark stands before the badge', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await scene.store.setMuted(hillId, muted: true);
      await show(tester, scene.bench.app);
      final mark = tester.getRect(find.byType(MutedMark));
      final badge = tester.getRect(find.byKey(const Key('unread')));
      expect(mark.right, lessThanOrEqualTo(badge.left - Space.s));
      expect(badge.right, 390 - Space.m);
      expect(tester.getSize(rowOf(hill)).height, Shape.chatRow);
    });

    testWidgets('with the phone\'s text set large, the sheet for "Delete chat" shows both its answers', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill, textScale: 2.4);
      await openMenu(tester);
      await tester.ensureVisible(find.text('Delete chat'));
      await tester.tap(find.text('Delete chat'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Cancel'));
      expect(tester.getRect(find.text('Cancel')).bottom, lessThanOrEqualTo(844));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this chat?'), findsNothing);
    });

    testWidgets('"Delete chat" asks first, in a sentence that says "from this phone only"; "Cancel" changes nothing', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      await pick(tester, 'Delete chat');
      expect(find.text('Delete this chat?'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('delete-what'))).data, 'The chat and its messages are removed from this phone only.');
      expect(find.widgetWithText(OutlinedButton, 'Delete chat'), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget, reason: 'only the send button is filled: deleting is not the thing to do next');
      expect(await scene.store.conversation(hillId), isNotNull, reason: 'nothing is deleted by opening the question');
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this chat?'), findsNothing);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect((await scene.store.messages(hillId)).single.text, 'Are you there?');
    });

    testWidgets('a tap outside the question closes it and deletes nothing', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      await pick(tester, 'Delete chat');
      await tester.tapAt(const Offset(195, 200));
      await tester.pumpAndSettle();
      expect(find.text('Delete this chat?'), findsNothing);
      expect(await scene.store.conversation(hillId), isNotNull);
    });

    testWidgets('deleting a chat with one person: it and its messages are gone from the phone, the list is shown, and nothing is sent', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await scene.heardFrom(lakeContact, 'Back at the cabin now');
      await openChat(tester, scene, hill);
      final sent = scene.bench.link.sent.length;
      await pick(tester, 'Delete chat');
      await tester.tap(find.byKey(const Key('delete-yes')));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.text('Are you there?'), findsNothing);
      expect(rowOf(hill), findsOneWidget, reason: 'the radio knows her still: All lists her, with no chat (NEWCOMER-APP-49)');
      expect(find.text(lake), findsOneWidget, reason: 'the other chat is as it was');
      expect(await scene.store.conversation(hillId), isNull);
      expect(await scene.store.messages(hillId), isEmpty);
      expect(scene.bench.link.sent, hasLength(sent), reason: 'nothing is said to the radio');
      expect(scene.bench.app.contacts.people.map((p) => p.name), contains(hill), reason: 'the person is still in the radio\'s list');
    });

    testWidgets('deleting a group says that it leaves this phone and the radios, and asks for it (NEWCOMER-APP-55)', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await pick(tester, 'Delete chat');
      expect(
        tester.widget<Text>(find.byKey(const Key('delete-what'))).data,
        'The chat and its messages are removed from this phone and from your radio. Your other radios lose the group the next time they connect. You can add it again under Add a group.',
      );
      await tester.tap(find.byKey(const Key('delete-yes')));
      for (var i = 0; i < 2; i++) {
        await really(tester, pumpEventQueue);
        await tester.pumpAndSettle();
      }
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.text('#vandring'), findsNothing);
      // The radio's part is AppState's (app_state_test): here, that it was asked for.
      expect(await really(tester, () => scene.store.setting(AppState.deletedGroupsKey)), trailId.value);
    });

    testWidgets('a long press on a row in the list offers the same: "Mute" for a time chosen, then "Unmute", for that chat only, and nothing is sent', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await scene.heardFrom(lakeContact, 'Back at the cabin now');
      await show(tester, scene.bench.app);
      final sent = scene.bench.link.sent.length;
      await tester.longPress(rowOf(hill));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('row-sheet-name'))).data, hill, reason: 'the sheet says which chat');
      expect(find.widgetWithText(OutlinedButton, 'Delete chat'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Mute'));
      await tester.pumpAndSettle();
      expect((await scene.store.conversation(hillId))!.muted, isFalse, reason: 'it asks for how long first, as the three dots do');
      expect(find.text('Mute for how long?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('mute-8')));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect((await scene.store.conversation(hillId))!.muted, isTrue);
      expect((await scene.store.conversation(hillId))!.mutedUntil, noon.add(const Duration(hours: 8)));
      expect((await scene.store.conversation(lakeId))!.muted, isFalse);
      expect(find.descendant(of: rowOf(hill), matching: find.byType(MutedMark)), findsOneWidget);
      await tester.longPress(rowOf(hill));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Unmute'));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect((await scene.store.conversation(hillId))!.muted, isFalse);
      expect(scene.bench.link.sent, hasLength(sent), reason: 'the radio is told nothing');
      expect(find.byType(ChatScreen), findsNothing, reason: 'the chat was not opened');
    });

    testWidgets('"Delete chat" from a row asks the same question first, and "Cancel" there keeps the chat', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await scene.heardFrom(lakeContact, 'Back at the cabin now');
      await show(tester, scene.bench.app);
      final sent = scene.bench.link.sent.length;
      await tester.longPress(rowOf(hill));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-delete')));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('delete-what'))).data, 'The chat and its messages are removed from this phone only.');
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(await scene.store.conversation(hillId), isNotNull, reason: 'Cancel deletes nothing');
      await tester.longPress(rowOf(hill));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete-yes')));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(await scene.store.conversation(hillId), isNull);
      expect(find.text('Are you there?'), findsNothing);
      expect(rowOf(hill), findsOneWidget, reason: 'the radio knows her still: All lists her, with no chat (NEWCOMER-APP-49)');
      expect(find.text(lake), findsOneWidget, reason: 'the other chat is as it was');
      expect(scene.bench.link.sent, hasLength(sent), reason: 'nothing is said to the radio');
    });

    testWidgets('"Delete chat" on a group\'s row has it leave the radios too (NEWCOMER-APP-55)', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, '$hill: Trail is clear');
      await show(tester, scene.bench.app, people: false);
      await tester.longPress(rowOf('#vandring'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete-yes')));
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(await scene.store.conversation(trailId), isNull);
      expect(await really(tester, () => scene.store.setting(AppState.deletedGroupsKey)), trailId.value);
    });
  });

  group('a private group\'s QR code', () {
    // An invented key: no real group's.
    final keyBytes = List<int>.generate(16, (i) => i);

    Future<Scene> familyChat(WidgetTester tester, {ThemeMode mode = ThemeMode.light}) async {
      final radio = meshRadio()..slots[1] = channelFrame(1, 'Family', secret: keyBytes);
      final scene = await really(tester, () => Scene.open(radio: radio));
      final family = scene.bench.app.channels.inUse.firstWhere((s) => s.name == 'Family');
      await scene.heardOnChannel(family, '$lake: Dinner at six');
      await openChat(tester, scene, 'Family', mode: mode);
      return scene;
    }

    testWidgets('a private group\'s menu shows its code: the group\'s link, black on white, with what it lets in', (tester) async {
      await familyChat(tester);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show the group\'s QR code'));
      await tester.pumpAndSettle();
      expect(find.byType(GroupCodeScreen), findsOneWidget);
      expect(tester.widget<GroupCodeScreen>(find.byType(GroupCodeScreen)).group.link, 'meshcore://channel/add?name=Family&secret=000102030405060708090a0b0c0d0e0f');
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('Family')), findsOneWidget);
      final code = tester.getSize(find.byKey(const Key('group-code')));
      expect(code.width, code.height);
      expect(code.width, greaterThanOrEqualTo(240), reason: 'large enough for a camera at arm\'s length');
      expect(tester.widget<Text>(find.byKey(const Key('group-code-what'))).data, contains('Everyone who has the code can read and write in it.'));
      expect(find.textContaining('0001020304'), findsNothing, reason: 'the key is in the code, not in letters on the screen');
    });

    testWidgets('a group anyone can enter by its name, and a chat with a person, have no code to show', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await scene.heardFrom(lakeContact, 'Hello');
      for (final title in ['#vandring', lake]) {
        await openChat(tester, scene, title);
        await tester.tap(find.byKey(const Key('chat-menu')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('show-group-code')), findsNothing, reason: title);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a QR reader reads the drawn code back as the group\'s link', (tester) async {
      final group = GroupLink.fromParts('Sjöstugan nord', '000102030405060708090a0b0c0d0e0f')!;
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(theme: StafettTheme.light, home: GroupCodeScreen(group: group)),
        ),
      );
      final read = await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final pixels = Int32List(image.width * image.height);
        for (var i = 0; i < pixels.length; i++) {
          pixels[i] = (0xFF << 24) | (bytes.getUint8(i * 4) << 16) | (bytes.getUint8(i * 4 + 1) << 8) | bytes.getUint8(i * 4 + 2);
        }
        final bitmap = BinaryBitmap(GlobalHistogramBinarizer(RGBLuminanceSource(image.width, image.height, pixels)));
        return QRCodeReader().decode(bitmap).text;
      });
      expect(read, group.link);
      expect(GroupLink.tryParse(read!)!.name, 'Sjöstugan nord');
    });

    testWidgets('the longest name the radio keeps still fits in a code', (tester) async {
      final group = GroupLink.fromParts('å' * 15, '000102030405060708090a0b0c0d0e0f')!;
      await tester.pumpWidget(MaterialApp(theme: StafettTheme.light, home: GroupCodeScreen(group: group)));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('group-code')), findsOneWidget);
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how the code\'s screen looks, ${mode.name}', (tester) async {
        await familyChat(tester, mode: mode);
        await tester.tap(find.byKey(const Key('chat-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Show the group\'s QR code'));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/group_code_${mode.name}.png'));
      });
    }
  });

  group('how a message travelled', () {
    /// A group message that passed three radios: one the radio knows, one whose byte fits two it
    /// knows, and one it has never heard of.
    /// [spreadingFactor]: the radio's own.
    Future<Scene> passedThree(WidgetTester tester, {ThemeMode mode = ThemeMode.light, double snr = 6.25, int spreadingFactor = 8}) async {
      // Invented places: the mast at 57.0 N 14.0 E, the ridge half a degree east, the harbour far south.
      final first = contactFrame(seed: 120, name: mast, type: 2, lat: 57000000, lon: 14000000);
      final second = contactFrame(seed: 0x5A, name: 'SE-XXX-Ridge-5A01', type: 2, lat: 57000000, lon: 14500000);
      final third = contactFrame(seed: 0x5A, name: 'SE-XXX-Harbour-5A77', type: 2, lat: 55000000, lon: 14000000)..[9] = 0xEE;
      final radio = meshRadio()
        ..contacts.removeWhere((c) => c[1] == 120)
        ..contacts.addAll([first, second, third])
        ..before = (f) => f[0] == cmdAppStart ? [selfInfoFrame(spreadingFactor: spreadingFactor)] : null;
      final scene = await really(tester, () => Scene.open(radio: radio));
      await really(
        tester,
        () => scene.store.addIncoming(
          trailId,
          // Sent by the sender's clock a minute and a half before it came.
          IncomingMessage.parse(Uint8List.fromList(channelMessageFrame(channel: trailSlot.index, text: '$lake: Over three radios', time: noon.millisecondsSinceEpoch ~/ 1000 - 90, pathLength: 3))),
          title: '#vandring',
          hops: Uint8List.fromList([120, 0x5A, 0x0E]),
          snr: snr,
          rssi: -90,
        ),
      );
      await openChat(tester, scene, '#vandring', mode: mode);
      await openWay(tester, 'Over three radios');
      await tester.pumpAndSettle();
      return scene;
    }

    testWidgets('the sheet lists the radios the message passed by name, in order, between its sender and this radio', (tester) async {
      await passedThree(tester);
      expect(find.byKey(const Key('way-steps')), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'The relays it passed, in order'), findsOneWidget);
      final order = [
        'From $lake',
        mast,
        'One of these',
        'SE-XXX-Harbour-5A77',
        'SE-XXX-Ridge-5A01',
        'A relay your radio has not heard of',
        'To your radio',
      ];
      final tops = [for (final words in order) tester.getTopLeft(find.text(words)).dy];
      expect(tops, [...tops]..sort(), reason: 'top to bottom is the way it went');
      expect(find.text(tall), findsNothing, reason: 'a person\'s radio passes nothing on');
      // Names only: the codes, the positions and the distances are under "Advanced", closed.
      expect(find.byKey(const Key('way-codes')), findsNothing);
      for (final code in ['Relay 1', '78', '0E', '57.0000', 'km']) {
        expect(find.textContaining(code, findRichText: true), findsNothing, reason: code);
      }
      expect(find.text('Advanced'), findsOneWidget);
    });

    testWidgets('"Advanced" under the radios holds each one\'s code, position and distance, and closes again', (tester) async {
      await passedThree(tester);
      await tester.tap(find.byKey(const Key('way-advanced')));
      await tester.pumpAndSettle();
      final codes = find.byKey(const Key('way-codes'));
      expect(codes, findsOneWidget);
      String all() => tester.widgetList<RichText>(find.descendant(of: codes, matching: find.byType(RichText))).map((t) => t.text.toPlainText()).join('\n');
      expect(all(), contains('Relay 1  78'));
      expect(all(), contains('Relay 2: One of these  5A'), reason: 'the byte fits two radios, and both are named');
      expect(all(), contains('Relay 3  0E'), reason: 'the bytes are all that is certain of a radio with no name');
      expect(all(), contains('57.0000, 14.0000'), reason: 'where the first radio says it is');
      expect(all(), contains('57.0000, 14.5000 · 30.3 km from the one before'));
      expect(all(), contains('55.0000, 14.0000 · 222.4 km from the one before'), reason: 'the distance tells the two apart');
      expect(tester.getTopLeft(codes).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('way-advanced'))).dy), reason: 'under the fold');
      await tester.tap(find.byKey(const Key('way-advanced')));
      await tester.pumpAndSettle();
      expect(codes, findsNothing);
    });

    testWidgets('a radio with a default name is shown by that name as it is', (tester) async {
      final relay = contactFrame(seed: 0x1A, name: 'MeshCore-1A2B', type: 2);
      final radio = meshRadio()..contacts.add(relay);
      final scene = await really(tester, () => Scene.open(radio: radio));
      await really(
        tester,
        () => scene.store.addIncoming(
          trailId,
          IncomingMessage.parse(Uint8List.fromList(channelMessageFrame(channel: trailSlot.index, text: '$lake: Over one radio', time: 9, pathLength: 1))),
          title: '#vandring',
          hops: Uint8List.fromList([0x1A]),
        ),
      );
      await openChat(tester, scene, '#vandring');
      await openWay(tester, 'Over one radio');
      expect(find.text('MeshCore-1A2B'), findsOneWidget);
      expect(find.textContaining('Relay 1A2B'), findsNothing);
    });

    testWidgets('a message whose path the radio did not report has no list, only the sentence', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await openWay(tester, 'Anyone at the shelter today?');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('way-0')), findsOneWidget);
      expect(find.byKey(const Key('way-steps')), findsNothing);
    });

    testWidgets('one that came in says how strongly your radio heard it, and the numbers are under "Advanced"', (tester) async {
      await passedThree(tester);
      expect(tester.widget<Text>(find.byKey(const Key('way-signal'))).data, 'Your radio heard it clearly.');
      expect(find.textContaining('dB'), findsNothing, reason: 'no unit outside "Advanced"');
      expect(find.byKey(const Key('way-signal-raw')), findsNothing, reason: 'the numbers are under the fold');
      expect(find.textContaining('SNR'), findsNothing);
      await tester.tap(find.byKey(const Key('way-advanced')));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('way-signal-raw'))).data, 'SNR 6.25 dB · RSSI −90 dBm');
    });

    testWidgets('one whose packet the radio did not report says the signal is unknown, never 0, and "Advanced" says so too', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await openWay(tester, 'Anyone at the shelter today?');
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('way-signal'))).data, 'Your radio did not say how well it heard it.');
      await tester.tap(find.byKey(const Key('way-advanced')));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('way-signal-raw'))).data, 'SNR unknown · RSSI unknown');
      expect(find.byKey(const Key('way-codes')), findsNothing, reason: 'no path: no codes');
    });

    testWidgets('one that came in says when the sender\'s clock says it was sent, beside when it arrived', (tester) async {
      await passedThree(tester);
      expect(tester.widget<Text>(find.byKey(const Key('way-sent'))).data, "Sent: 11:58, by the sender's clock");
      expect(tester.widget<Text>(find.byKey(const Key('way-arrived'))).data, 'Arrived: 12:00');
      expect(tester.getTopLeft(find.byKey(const Key('way-arrived'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('way-sent'))).dy));
    });

    testWidgets('a sender\'s radio that gave no time is said to be unknown, not 1970', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2026, 12, 3, 11, 40);
      await scene.heardOnChannel(trailSlot, '$hill: No clock here', time: 0);
      await openChat(tester, scene, '#vandring');
      await openWay(tester, 'No clock here');
      expect(tester.widget<Text>(find.byKey(const Key('way-sent'))).data, "Sent: unknown. The sender's radio gave no time.");
      expect(tester.widget<Text>(find.byKey(const Key('way-arrived'))).data, 'Arrived: 11:40', reason: 'when it came, not now');
    });

    testWidgets('a sender\'s clock that was never set, a few seconds after 1970, is unknown too; from 2000 on it is shown', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2026, 12, 3, 11, 40);
      await scene.heardOnChannel(trailSlot, '$hill: Clock never set', time: 3);
      await scene.heardOnChannel(trailSlot, '$hill: Clock at 2000', time: clockSetSince);
      await openChat(tester, scene, '#vandring');
      await openWay(tester, 'Clock never set');
      expect(tester.widget<Text>(find.byKey(const Key('way-sent'))).data, "Sent: unknown. The sender's radio gave no time.");
      Navigator.of(tester.element(find.byKey(const Key('way-sent')))).pop();
      await tester.pumpAndSettle();
      await openWay(tester, 'Clock at 2000');
      expect(tester.widget<Text>(find.byKey(const Key('way-sent'))).data, startsWith('Sent: Saturday 1 January 2000'));
    });

    testWidgets('one of your own has no signal and no sent and arrived times', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(hillId, hill, 'Yes', DeliveryState.delivered, outboxId: 1);
      await openChat(tester, scene, hill);
      await openWay(tester, 'Yes');
      for (final key in ['way-signal', 'way-sent', 'way-arrived', 'way-advanced']) {
        expect(find.byKey(Key(key)), findsNothing, reason: key);
      }
    });

    testWidgets('the words follow the radio\'s spreading factor: −6 dB is faint at SF8 and heard well at SF12', (tester) async {
      await passedThree(tester, snr: -6, spreadingFactor: 12);
      expect(tester.widget<Text>(find.byKey(const Key('way-signal'))).data, 'Your radio heard it well.');
    });

    test('the signal in words: the margin over the spreading factor\'s floor, at every band edge, SF8 when the radio does not say', () {
      expect(demodulationFloor(8), -10);
      expect(demodulationFloor(12), -20);
      expect(demodulationFloor(7), -7.5);
      // SF8, and SF8 when not known: +5, −2 and −7 dB are the edges.
      for (final sf in [8, null]) {
        expect(signalWords(5, spreadingFactor: sf), 'Your radio heard it clearly.');
        expect(signalWords(4.75, spreadingFactor: sf), 'Your radio heard it well.');
        expect(signalWords(-2, spreadingFactor: sf), 'Your radio heard it well.');
        expect(signalWords(-2.25, spreadingFactor: sf), 'Your radio heard it faintly.');
        expect(signalWords(-7, spreadingFactor: sf), 'Your radio heard it faintly.');
        expect(signalWords(-7.25, spreadingFactor: sf), 'Your radio heard it, but only just.');
        expect(signalWords(-15, spreadingFactor: sf), 'Your radio heard it, but only just.');
      }
      // SF12: the floor is 10 dB lower, and so is every edge.
      expect(signalWords(-5, spreadingFactor: 12), 'Your radio heard it clearly.');
      expect(signalWords(-5.25, spreadingFactor: 12), 'Your radio heard it well.');
      expect(signalWords(-12, spreadingFactor: 12), 'Your radio heard it well.');
      expect(signalWords(-12.25, spreadingFactor: 12), 'Your radio heard it faintly.');
      expect(signalWords(-17, spreadingFactor: 12), 'Your radio heard it faintly.');
      expect(signalWords(-17.25, spreadingFactor: 12), 'Your radio heard it, but only just.');
      expect(signalWords(null), 'Your radio did not say how well it heard it.');
      expect(signalWords(null, spreadingFactor: 12), 'Your radio did not say how well it heard it.');
    });

    test('a time in the sheet is the time of day, with the day before it when it is not today', () {
      expect(wayTime(DateTime(2026, 12, 3, 9, 5), noon, use24Hour: true), '09:05');
      expect(wayTime(DateTime(2026, 12, 2, 23, 59), noon, use24Hour: true), 'Yesterday, 23:59');
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how the list of radios looks, and "Advanced" under it open, ${mode.name}', (tester) async {
        await passedThree(tester, mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_way_steps_${mode.name}.png'));
        await tester.tap(find.byKey(const Key('way-advanced')));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_way_codes_${mode.name}.png'));
      });
    }

    StoredMessage message({bool outgoing = false, int? path, DeliveryState? state, int attempts = 1}) => StoredMessage(
      id: 1,
      conversation: hillId,
      outgoing: outgoing,
      text: 'x',
      senderName: null,
      senderTime: 1,
      localTime: noon,
      state: state,
      attempts: outgoing ? attempts : 0,
      pathLength: path,
    );
    Contact hillVia(int pathLength) =>
        Contact.parse(Uint8List.fromList(contactFrame(seed: 1, name: hill, pathLength: pathLength, path: List.filled(pathLength == 0xFF ? 0 : pathLength, 7))));

    test('one that came in: the radios that passed it on, a learned way, or not kept', () {
      expect(wayWords(message(path: 0), channel: true), ["It came straight from the sender's radio to yours. No relay passed it on."]);
      expect(wayWords(message(path: 1), channel: true), ['1 relay passed it on before it reached yours.']);
      expect(wayWords(message(path: 3), channel: true), ['3 relays passed it on before it reached yours.']);
      expect(wayWords(message(path: 0x42), channel: true), ['2 relays passed it on before it reached yours.'], reason: 'two bytes for each radio: still two radios');
      expect(wayWords(message(path: 0xFF), channel: false), ['It came from relay to relay along a way they had learned.']);
      expect(wayWords(message(), channel: false), ['Stafett did not keep how this message came.']);
      expect(wayWords(message(path: 3), channel: false, contact: hillVia(2)), hasLength(1), reason: 'the way out is said under your own messages only');
    });

    test('one of yours in a group: how far it got', () {
      List<String> said(DeliveryState state, {int attempts = 1}) => wayWords(message(outgoing: true, state: state, attempts: attempts), channel: true);
      expect(said(DeliveryState.sending), ['Your radio is sending it.']);
      expect(said(DeliveryState.sent), ['Your radio has sent it. So far no relay was heard passing it on.']);
      expect(said(DeliveryState.repeated), ['A relay nearby was heard passing it on. That does not say who has got it.']);
      // No relay was heard here, so the words must not claim one. With a second send, both sentences stand.
      const nearby = 'No relay was heard passing it on, but somebody close by wrote right after it. Radios close by hear yours.';
      expect(said(DeliveryState.heardNearby), [nearby]);
      expect(said(DeliveryState.heardNearby, attempts: 2), [nearby, 'Your radio sent it twice.']);
      expect(said(DeliveryState.repeated, attempts: 2), hasLength(2));
      expect(said(DeliveryState.repeated, attempts: 2).last, 'Your radio sent it twice.');
      expect(said(DeliveryState.notConfirmed, attempts: 2), ['The message went out twice and no relay was heard passing it on. Radios close by may still have it.']);
      expect(said(DeliveryState.failed), ['Your radio did not send the message. Check that it is connected.']);
    });

    test('one of yours to a person: how far it got, and the way the radio knows there', () {
      List<String> said(DeliveryState state, Contact? contact) => wayWords(message(outgoing: true, state: state), channel: false, contact: contact);
      expect(said(DeliveryState.sent, hillVia(0xFF)), [
        'Your radio has sent it. The other radio has not answered so far.',
        'Your radio knows no set way there, so it asks every relay nearby to pass the message on.',
      ]);
      expect(said(DeliveryState.delivered, hillVia(0)), [
        "The other person's radio answered: it has the message.",
        'Your radio reaches the other radio straight, with no relay between them.',
      ]);
      expect(said(DeliveryState.delivered, hillVia(1)).last, 'The way there goes through 1 relay.');
      expect(said(DeliveryState.delivered, hillVia(3)).last, 'The way there goes through 3 relays.');
      expect(said(DeliveryState.delivered, null), hasLength(1), reason: 'a person the radio no longer holds: no way is known or said');
      expect(said(DeliveryState.failed, hillVia(3)), hasLength(1), reason: 'it never left: no way to speak of');
    });

    testWidgets('a tap on a message opens nothing, as in chat apps: no sheet, in a group or a direct chat, theirs or your own', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, '$hill: Snow on the north trail', hops: 3);
      await scene.heardFrom(hillContact, 'Are you there?');
      await scene.wrote(hillId, hill, 'Yes', DeliveryState.delivered, outboxId: 1);
      await openChat(tester, scene, '#vandring');
      await tester.tap(find.text('Snow on the north trail'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openChat(tester, scene, hill);
      for (final text in ['Yes', 'Are you there?']) {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing, reason: text);
      }
    });

    testWidgets('a long press on a message in a group offers it beside "Copy the text", and "Close" closes it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, '$hill: Snow on the north trail', hops: 3);
      await openChat(tester, scene, '#vandring');
      expect(find.byKey(const Key('way-title')), findsNothing);
      await tester.longPress(find.text('Snow on the north trail'));
      await tester.pumpAndSettle();
      // Both outlined, one under the other, in the sheet about the writer.
      final copy = find.widgetWithText(OutlinedButton, 'Copy the text');
      final way = find.widgetWithText(OutlinedButton, 'How this message travelled');
      expect(copy, findsOneWidget);
      expect(way, findsOneWidget);
      expect(tester.getTopLeft(way).dy, greaterThan(tester.getTopLeft(copy).dy));
      await tester.tap(way);
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('way-title'))).data, 'How this message travelled');
      expect(tester.widget<Text>(find.byKey(const Key('way-0'))).data, '3 relays passed it on before it reached yours.');
      expect(find.byKey(const Key('copy-text')), findsNothing, reason: 'the long-press sheet has closed');
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('way-title')), findsNothing);
    });

    testWidgets('a long press on one of your own, and on a message in a chat with one person, offers it too', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await scene.wrote(hillId, hill, 'Yes', DeliveryState.delivered, outboxId: 1);
      await openChat(tester, scene, hill);
      await openWay(tester, 'Yes');
      expect(tester.widget<Text>(find.byKey(const Key('way-0'))).data, "The other person's radio answered: it has the message.");
      expect(find.byKey(const Key('way-1')), findsOneWidget, reason: 'the way to this person');
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await openWay(tester, 'Are you there?');
      expect(tester.widget<Text>(find.byKey(const Key('way-0'))).data, 'It came from relay to relay along a way they had learned.');
    });

    testWidgets('a tap on a sender\'s picture offers the person, not the message: no way, no copy', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.tap(picturesInList.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sheet-name')), findsOneWidget);
      expect(find.byKey(const Key('way-open')), findsNothing);
    });

    testWidgets('a tap on the mark of a message that did not get through still opens its reason, not the sheet', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(hillId, hill, 'Hello?', DeliveryState.notConfirmed, outboxId: 1);
      await openChat(tester, scene, hill);
      await tester.tap(find.byKey(const Key('problem-mark-1')));
      await tester.pump();
      expect(find.byKey(const Key('problem-words')), findsOneWidget);
      expect(find.byKey(const Key('way-title')), findsNothing);
    });
  });

  group('how the chat looks', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('a direct chat with every state a direct message has, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await everyState(scene);
        await openChat(tester, scene, hill, mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_direct_states_${mode.name}.png'));
      });

      testWidgets('a channel with three senders and two days, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await threeSenders(scene);
        await openChat(tester, scene, '#vandring', mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_channel_${mode.name}.png'));
      });

      testWidgets('a chat with no message yet, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.store.keepConversation(hillId, title: hill);
        await openChat(tester, scene, hill, mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_empty_${mode.name}.png'));
      });

      testWidgets('the field near the limit, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await threeSenders(scene);
        await openChat(tester, scene, '#vandring', mode: mode);
        const text =
            'The shelter has dry wood and the stove works. I leave the key under the flat stone by the door, and the water is from the stream below.';
        expect(scene.bench.app.outbox.mostChannelBytes - text.length, 17);
        await write(tester, text);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_near_limit_${mode.name}.png'));
      });

      testWidgets('"Did you mean" for a name from before a rename, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts.add(contactFrame(seed: 200, name: ridgeNew))));
        await scene.heardOnChannel(trailSlot, '$ridgeOld: Snow on the ridge');
        await openChat(tester, scene, '#vandring', mode: mode);
        await tester.tap(picturesInList.first);
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_did_you_mean_${mode.name}.png'));
      });

      testWidgets('what a long press on a sender offers, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await threeSenders(scene);
        await openChat(tester, scene, '#vandring', mode: mode);
        await tester.longPress(find.text('Anyone at the shelter today?'));
        await tester.pump();
        expect(find.text('Message $lake'), findsOneWidget, reason: 'it is there at once, with no slide');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_message_person_${mode.name}.png'));
      });

      testWidgets('the three dots in a chat, and the question before a group is deleted, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await threeSenders(scene);
        await scene.store.setMuted(trailId, muted: true);
        await openChat(tester, scene, '#vandring', mode: mode);
        await tester.tap(find.byKey(const Key('chat-menu')));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_menu_${mode.name}.png'));
        await tester.tap(find.text('Delete chat'));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_delete_${mode.name}.png'));
      });

      testWidgets('"Region for this group" in a group whose name ends with a region, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open(radio: regionRadio()));
        await scene.heardOnChannel(regionSlot, '$hill: Test');
        await openChat(tester, scene, '#test-se-jkp', mode: mode);
        await tester.tap(find.byKey(const Key('bar-group')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('group-page-region')));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_group_region_${mode.name}.png'));
      });

      testWidgets('sending with no radio connected, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await everyState(scene);
        await scene.store.updateOutgoing(
          const OutgoingMessage(id: 805, channelIndex: null, text: '', senderTime: 1, state: DeliveryState.delivered, attempts: 1),
        );
        await openChat(tester, scene, hill, mode: mode);
        await really(tester, () async {
          scene.bench.link.drop(LinkFault.outOfRange);
          await scene.bench.settle();
        });
        await tester.pump();
        expect(tester.widget<TextField>(find.byKey(const Key('message'))).enabled, isFalse);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_no_radio_${mode.name}.png'));
      });

      testWidgets('how a message travelled: one in a group, and one of your own to a person, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await threeSenders(scene);
        await openChat(tester, scene, '#vandring', mode: mode);
        await openWay(tester, 'Anyone at the shelter today?');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_way_group_${mode.name}.png'));
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        await everyState(scene);
        await showPeople(tester);
        await tester.tap(find.text(hill));
        await tester.pumpAndSettle();
        await openWay(tester, 'Yes, around ten');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_way_own_${mode.name}.png'));
      });
    }
  });

  group('swiping right goes back to the list', () {
    testWidgets('a swipe right on a message, in the middle of the screen, closes a direct chat', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      await tester.fling(find.text('Are you there?'), const Offset(200, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.byType(ConversationsScreen), findsOneWidget);
    });

    testWidgets('a short slow drag leaves the chat open, and a long press still opens the message\'s sheet', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      await tester.timedDrag(find.text('Are you there?'), const Offset(60, 0), const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      await tester.longPress(find.text('Are you there?'));
      await tester.pumpAndSettle();
      expect(find.text('Copy the text'), findsOneWidget);
    });
  });
}
