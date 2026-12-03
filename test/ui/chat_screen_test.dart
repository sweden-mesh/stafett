import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/ui/screens/chat_screen.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/delivery_mark.dart';

import '../radio/support.dart';
import 'screens_test.dart' show really, show;
import 'support.dart';

final hillId = ConversationId.contact(hillContact);
final lakeId = ConversationId.contact(lakeContact);
final trailId = ConversationId.channel(trailSlot);
const bog = 'SE-XXX-Bog-A0A1';

/// Shows the list and opens the conversation called [title].
Future<void> openChat(WidgetTester tester, Scene scene, String title, {ThemeMode mode = ThemeMode.light}) async {
  await show(tester, scene.bench.app, mode: mode);
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
  expect(find.byType(ChatScreen), findsOneWidget);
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

/// The yellow block around one of your own messages.
Finder blockOf(String text) => find.ancestor(of: find.text(text), matching: find.byType(Container)).first;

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

    testWidgets('yours is a yellow block at the right, at most four fifths of the width', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(lakeId, lake, 'Short', DeliveryState.sent, outboxId: 1);
      await scene.wrote(lakeId, lake, 'A long one that has to be broken over more than one line to fit in its block', DeliveryState.sent, outboxId: 2);
      await openChat(tester, scene, lake);
      for (final text in ['Short', 'A long one that has to be broken over more than one line to fit in its block']) {
        final block = tester.widget<Container>(blockOf(text));
        final decoration = block.decoration! as BoxDecoration;
        expect(decoration.color, StafettColors.light.accent);
        expect(decoration.border, Border.all(color: StafettColors.light.ink, width: Shape.line), reason: 'the ink edge on white paper');
        expect(decoration.borderRadius, BorderRadius.circular(Shape.corner));
        expect(tester.widget<Text>(find.text(text)).style!.color, StafettColors.light.onAccent);
        final box = tester.getRect(blockOf(text));
        expect(box.right, 390 - Space.m);
        expect(box.width, lessThanOrEqualTo(390 * 0.8));
      }
      expect(tester.getRect(blockOf('A long one that has to be broken over more than one line to fit in its block')).width, 390 * 0.8);
    });

    testWidgets('theirs is plain text from the left margin to 48 short of the right edge, in no box', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(lakeContact, 'What somebody else wrote is what you read, so it gets the whole line and no frame around it');
      await openChat(tester, scene, lake);
      final words = find.textContaining('What somebody else wrote');
      final box = tester.getRect(words);
      expect(box.left, Space.m);
      expect(box.right, lessThanOrEqualTo(390 - Space.xxl));
      expect(box.width, greaterThan(390 * 0.8));
      expect(find.ancestor(of: words, matching: find.byType(Container)), findsNothing);
      expect(find.ancestor(of: words, matching: find.byType(Card)), findsNothing);
      expect(tester.widget<Text>(words).style!.fontSize, 18);
    });

    testWidgets('in a channel every message of somebody else has its sender\'s name over it, in bold', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      expect(find.text(hill), findsNWidgets(2), reason: 'both of its messages');
      expect(find.text(tall), findsOneWidget);
      expect(find.text(lake), findsOneWidget);
      expect(tester.widget<Text>(find.text(tall)).style!.fontWeight, StafettType.bold);
      expect(tester.getTopLeft(find.text(tall)).dy, lessThan(tester.getTopLeft(find.text('Thanks. Taking the south side then')).dy));
      expect(tester.getTopLeft(find.text(tall)).dx, Space.m);
    });

    testWidgets('a channel message that carried no name shows without one', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, 'no name on this one');
      await openChat(tester, scene, '#vandring');
      expect(find.text('no name on this one'), findsOneWidget);
      expect(
        find.descendant(of: find.descendant(of: find.byType(ChatScreen), matching: find.byType(ListView)), matching: find.byType(InkWell)),
        findsNothing,
        reason: 'nobody to offer a chat with',
      );
    });

    testWidgets('in a direct chat no name stands over a message: the title says who', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.heardFrom(lakeContact, 'Back at the cabin now');
      await openChat(tester, scene, lake);
      expect(find.text(lake), findsOneWidget, reason: 'the title only');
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

    testWidgets('the words stand beside the newest of yours and beside every problem, and nowhere else', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await scene.wrote(hillId, hill, 'Newest', DeliveryState.sent, outboxId: 806);
      await openChat(tester, scene, hill);
      expect(markUnder(tester, 'Newest').showWords, isTrue);
      expect(markUnder(tester, 'I brought the spare antenna').showWords, isTrue, reason: 'not sent');
      expect(markUnder(tester, 'Is the gate open?').showWords, isTrue, reason: 'not confirmed');
      expect(markUnder(tester, 'Yes, around ten').showWords, isFalse);
      expect(markUnder(tester, 'Leaving now').showWords, isFalse);
      expect(markUnder(tester, 'At the gate').showWords, isFalse);
      expect(find.text('Sent'), findsOneWidget);
      expect(find.text('Not sent'), findsOneWidget);
      expect(find.text('Not confirmed'), findsOneWidget);
    });

    testWidgets('a message of somebody else after yours does not take the words from your newest', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(lakeId, lake, 'Older', DeliveryState.delivered, outboxId: 1);
      await scene.wrote(lakeId, lake, 'Newer', DeliveryState.delivered, outboxId: 2);
      await scene.heardFrom(lakeContact, 'Got it');
      await openChat(tester, scene, lake);
      expect(markUnder(tester, 'Newer').showWords, isTrue);
      expect(markUnder(tester, 'Older').showWords, isFalse);
      expect(find.text('Delivered'), findsOneWidget);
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
      expect(find.text('Delivered'), findsOneWidget);
    });

    testWidgets('under your message: the time, then the mark, at the right', (tester) async {
      final scene = await really(tester, () => Scene.open());
      scene.time = DateTime(2026, 12, 3, 11, 47);
      await scene.wrote(lakeId, lake, 'On my way up', DeliveryState.delivered, outboxId: 1);
      await openChat(tester, scene, lake);
      final time = tester.getRect(find.text('11:47'));
      final mark = tester.getRect(find.byType(DeliveryMark));
      expect(time.top, greaterThan(tester.getRect(blockOf('On my way up')).bottom));
      expect(mark.left, greaterThan(time.right));
      expect(mark.right, 390 - Space.m);
    });

    testWidgets('the newest of yours, when it did not get through, says what happened and what may be why', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      expect(find.text('The radio did not take the message. Check that it is connected.'), findsOneWidget);
      expect(find.textContaining('no answer came back'), findsNothing, reason: 'the older one has the words and the action only');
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
      expect(find.text('The message went out twice and no answer came back. The other radio may be off or out of reach.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('#vandring'));
      await tester.pumpAndSettle();
      expect(find.text('No repeater was heard passing the message on. There may be no repeater in reach.'), findsOneWidget);
    });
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
      expect(find.text('Room for 20 more.'), findsOneWidget);
      await write(tester, '${'a' * (limit - 20)}åä');
      expect(find.text('Room for 16 more.'), findsOneWidget, reason: 'å and ä are two bytes each');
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
      expect(words.data, 'Too long by 1.');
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
      expect(find.text('Too long by 2.'), findsOneWidget);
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
  });

  group('with no radio connected', () {
    const words =
        'The radio is not connected, so the message was not sent. Switch the radio on and hold it close to the phone, then send again.';

    testWidgets('sending says what is wrong, keeps the text in the field, and stores nothing', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      await write(tester, 'Yes, at the cabin');
      await pressSend(tester);
      final said = tester.widget<Text>(find.byKey(const Key('send-refusal')));
      expect(said.data, words);
      expect(said.style!.fontWeight, StafettType.bold);
      expect(said.style!.color, StafettColors.light.warning);
      expect(tester.widget<DeliveryMark>(find.byType(DeliveryMark)).state, DeliveryState.failed, reason: 'a shape with the colour');
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Yes, at the cabin');
      expect(await scene.store.messages(hillId), hasLength(1));
      expect(scene.bench.count(cmdSendDirect), 0);
    });

    testWidgets('nothing goes out when the radio connects later, and the sentence goes away', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      await write(tester, 'Yes, at the cabin');
      await pressSend(tester);
      expect(find.byKey(const Key('send-refusal')), findsOneWidget);
      await really(tester, () async {
        await scene.bench.app.connect();
        await scene.bench.settle();
      });
      await radioAnswers(tester);
      expect(find.byKey(const Key('send-refusal')), findsNothing);
      expect(scene.bench.count(cmdSendDirect), 0);
      await pressSend(tester);
      expect(scene.bench.count(cmdSendDirect), 1);
      expect(find.byKey(const Key('send-refusal')), findsNothing);
    });

    testWidgets('a radio that went out of reach while the chat was open refuses the same way', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.store.keepConversation(trailId, title: '#vandring');
      await openChat(tester, scene, '#vandring');
      await really(tester, () async {
        scene.bench.link.drop(LinkFault.outOfRange);
        await scene.bench.settle();
      });
      await write(tester, 'Anyone there?');
      await pressSend(tester);
      expect(find.text(words), findsOneWidget);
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
      await tester.longPress(find.text(tall));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Message $tall'));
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

    testWidgets('the press may be on the name, the text or the time', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      await tester.longPress(find.text('Anyone at the shelter today?'));
      await tester.pumpAndSettle();
      expect(find.text('Message $lake'), findsOneWidget);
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
      expect(find.byType(OutlinedButton), findsNothing);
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
      expect(find.byType(OutlinedButton), findsNothing);
      expect(await scene.store.conversations(), hasLength(1));
    });

    testWidgets('a screen reader gets it as a named action on the message', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await scene.heardOnChannel(trailSlot, '$tall: Thanks');
      await openChat(tester, scene, '#vandring');
      final message = find.ancestor(of: find.text(tall), matching: find.byType(InkWell));
      expect(
        tester.getSemantics(message),
        isSemantics(hasLongPressAction: true, customActions: [const CustomSemanticsAction(label: 'Message this person')]),
      );
      final id = tester.getSemantics(message).id;
      tester.semantics.customAction(
        find.semantics.byPredicate((node) => node.id == id),
        const CustomSemanticsAction(label: 'Message this person'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Message $tall'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('your own messages and a direct chat\'s offer nothing', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await everyState(scene);
      await openChat(tester, scene, hill);
      await tester.longPress(find.text('Are you coming up to the mast tomorrow?'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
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

  group('the title bar', () {
    testWidgets('has the conversation\'s title and a back arrow, and nothing else', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await threeSenders(scene);
      await openChat(tester, scene, '#vandring');
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(bar.actions, isNull);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('#vandring')), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.byType(BackButton)), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.byType(IconButton)), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.byType(ChatScreen), findsNothing);
    });

    testWidgets('a title too long for the bar is cut, in one line', (tester) async {
      final scene = await really(tester, () => Scene.open());
      const long = 'SE-XXX-A-very-long-name-on-a-hill-1A2B';
      await scene.store.keepConversation(hillId, title: long);
      await openChat(tester, scene, long);
      expect(tester.getSize(find.descendant(of: find.byType(AppBar), matching: find.text(long))).height, 30);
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

      testWidgets('what a long press on a sender offers, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await threeSenders(scene);
        await openChat(tester, scene, '#vandring', mode: mode);
        await tester.longPress(find.text(lake));
        await tester.pump();
        expect(find.text('Message $lake'), findsOneWidget, reason: 'it is there at once, with no slide');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_message_person_${mode.name}.png'));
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
        await write(tester, 'Are you at the top yet?');
        await pressSend(tester);
        expect(find.byKey(const Key('send-refusal')), findsOneWidget);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/chat_no_radio_${mode.name}.png'));
      });
    }
  });
}
