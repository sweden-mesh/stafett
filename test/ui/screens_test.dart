import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/secrets.dart';
import 'package:stafett/src/firstrun/nearby_hello.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/no_link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/radio/group_link.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/screens/chat_screen.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/screens/new_chat_screen.dart';
import 'package:stafett/src/ui/screens/person_screen.dart';
import 'package:stafett/src/ui/screens/ticks_screen.dart';
import 'package:stafett/src/ui/screens/join_group_dialog.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/status_line.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';
import 'package:stafett/src/ui/widgets/delivery_mark.dart';
import 'package:stafett/src/ui/widgets/sender_picture.dart';

import '../radio/support.dart';
import 'my_radio_test.dart' show tapWithErrors;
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
  NearbyHello? hello,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  bool people = true,
}) async {
  phone(tester);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        alwaysUse24HourFormat: true,
        textScaler: TextScaler.linear(textScale),
        platformBrightness: mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
      ),
      child: StafettApp(
        app: app,
        hasRadio: hasRadio,
        onPairRadio: onPairRadio,
        onOpenRadio: onOpenRadio,
        hello: hello,
        now: () => noon,
        useInheritedMediaQuery: true,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  if (people) await showPeople(tester);
}

/// The list opens on "Groups". Most of what is tested here is in the chats with people: this goes
/// to that tab, where the list has its tabs.
Future<void> showPeople(WidgetTester tester) async {
  final tab = find.byKey(const Key('tab-1'));
  if (tab.evaluate().isEmpty) return;
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

Future<void> showGroups(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('tab-0')));
  await tester.pumpAndSettle();
}

final newChatButton = find.byKey(const Key('new-chat'));

/// "New chat" with people only, as People's plus opened it before People had no plus
/// (NEWCOMER-APP-49).
Future<void> openPeoplePicker(WidgetTester tester, AppState app, NearbyHello? hello) async {
  Navigator.of(tester.element(find.byType(ConversationsScreen))).push(
    MaterialPageRoute<void>(builder: (_) => NewChatScreen(app: app, hello: hello, groups: false)),
  );
  await tester.pumpAndSettle();
}

/// The row of the conversation named [title]: the whole of what a tap on it hits.
Finder rowOf(String title) => find.ancestor(of: find.text(title), matching: find.byType(InkWell));

/// The words of the header's one line.
String statusLine(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('status-line'))).data!;

Future<AppState> noRadioApp(WidgetTester tester) =>
    really(tester, () => AppState.open(NoLink(), MemoryChatStore(now: () => noon)));

/// Gives [told] at every tap; null for an error nobody foresaw.
class _ToldHello extends NearbyHello {
  _ToldHello(this.told) : super(enabled: true);

  HelloOutcome? told;

  @override
  Future<HelloOutcome> send(AppState app) async => told ?? (throw StateError('not foreseen'));
}

/// Has the app hold another radio too, connected, called [name], that answers with [answer].
Future<void> holdAnother(Scene scene, Iterable<List<int>> Function(Uint8List) answer, {String name = 'Spare'}) async {
  final link = ScriptedLink();
  final self = selfInfoFrame(name: name);
  self[4] = 0xB0;
  link.onSend = (f) => f[0] == cmdAppStart ? [self] : answer(f);
  await scene.bench.app.addRadio(link);
  await link.open();
  await scene.bench.settle();
}

void main() {
  setUpAll(loadFonts);

  group('with no radio', () {
    testWidgets('and no chat: the welcome, with the one button at the foot of the screen', (tester) async {
      var pairings = 0;
      await show(tester, await noRadioApp(tester), hasRadio: false, onPairRadio: () => pairings++);
      expect(find.byKey(const Key('status-line')), findsNothing);
      expect(find.text('Stafett'), findsOneWidget);
      expect(find.text('Chat with people nearby through small radios, with no mobile coverage and no internet.'), findsOneWidget);
      expect(find.text('Have your radio switched on and next to the phone.'), findsOneWidget);
      expect(newChatButton, findsNothing, reason: 'with no radio there is nobody to write to');
      final button = find.widgetWithText(FilledButton, 'Connect your radio');
      expect(find.byType(FilledButton), findsOneWidget);
      expect(tester.getCenter(button).dx, 195);
      expect(tester.getSize(button).width, 390 - 2 * Space.m, reason: 'as wide as the buttons of the screens that follow');
      expect(tester.getBottomLeft(button).dy, 844 - Space.m);
      expect(tester.getSize(button).height, greaterThanOrEqualTo(Shape.touch));
      await tester.tap(button);
      expect(pairings, 1);
    });

    testWidgets('the welcome has the three dots too: "Licences" is reachable before a radio is chosen, "Settings" is not there', (tester) async {
      await show(tester, await noRadioApp(tester), hasRadio: false, onPairRadio: () {}, onOpenRadio: () {});
      expect(tester.getTopRight(find.byKey(const Key('menu'))), const Offset(390 - Space.xs, Space.xs));
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsNothing, reason: 'there is no radio to show');
      expect(find.text('What the ticks mean'), findsOneWidget);
      await tester.tap(find.text('Licences'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(LicensePage), findsOneWidget);
      expect(find.descendant(of: find.byType(LicensePage), matching: find.text('Stafett')), findsWidgets);
    });

    testWidgets('the app\'s mark on the welcome is a tile by day and by night: where the paper is as dark as the tile, a thin edge is drawn', (tester) async {
      for (final (mode, edge) in [(ThemeMode.light, null), (ThemeMode.dark, StafettColors.dark.rule)]) {
        await show(tester, await noRadioApp(tester), hasRadio: false, onPairRadio: () {}, mode: mode);
        final mark = tester.widget<CustomPaint>(find.byKey(const Key('welcome-mark')));
        // ignore: avoid_dynamic_calls
        expect((mark.painter! as dynamic).edge, edge, reason: mode.name);
        expect(tester.getSize(find.byKey(const Key('welcome-mark'))), const Size(88, 88), reason: 'as large with the line as without');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('while there is no pairing to open, nothing offers it', (tester) async {
      await show(tester, await noRadioApp(tester), hasRadio: false);
      expect(find.byKey(const Key('welcome')), findsOneWidget);
      expect(find.text('Have your radio switched on and next to the phone.'), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('conversations the store holds are still listed', (tester) async {
      final app = await noRadioApp(tester);
      await app.store.keepConversation(ConversationId.channel(publicSlot), title: 'Public');
      var pairings = 0;
      await show(tester, app, hasRadio: false, onPairRadio: () => pairings++, people: false);
      expect(find.byKey(const Key('welcome')), findsNothing, reason: 'the welcome is for an app with nothing in it');
      expect(find.text('Public'), findsOneWidget);
      expect(find.text('No messages yet'), findsOneWidget);
      expect(newChatButton, findsNothing);
      expect(statusLine(tester), 'No radio connected');
      await tester.tap(find.byKey(const Key('status-line')));
      expect(pairings, 1, reason: 'the header opens the pairing');
    });

    testWidgets('chats and no radio chosen: the chats, the short line, and one quiet band with the way to connect a radio', (tester) async {
      final app = await noRadioApp(tester);
      await app.store.keepConversation(ConversationId.channel(publicSlot), title: 'Public');
      var pairings = 0;
      await show(tester, app, hasRadio: false, onPairRadio: () => pairings++, people: false);
      final band = find.byKey(const Key('band'));
      expect(band, findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('band-connect'))).data, 'Messages are sent and received through your radio.');
      final action = find.byKey(const Key('fix-connect'));
      expect(find.widgetWithText(OutlinedButton, 'Connect your radio'), findsOneWidget, reason: 'a pill, not words in a line');
      expect(find.byType(FilledButton), findsNothing, reason: 'no yellow bar over the chats');
      expect(tester.getTopLeft(band).dy, greaterThanOrEqualTo(tester.getBottomLeft(find.byKey(const Key('status-line'))).dy));
      expect(tester.getBottomLeft(band).dy, lessThanOrEqualTo(tester.getTopLeft(find.text('Public')).dy), reason: 'over the chats, which are still there');
      expect(tester.getSize(band).width, 390);
      expect(tester.widget<ColoredBox>(band).color, StafettColors.light.surface, reason: 'the tone of a field, not a colour');
      expect(tester.getSize(action).height, greaterThanOrEqualTo(kMinInteractiveDimension), reason: 'a pill: lower than a main button, still a full touch target');
      expect(find.byKey(const Key('band-hide')), findsNothing, reason: 'nothing else on the list leads to a radio');
      await tester.tap(action);
      expect(pairings, 1);
      expect(find.byKey(const Key('fix-search')), findsNothing);
    });

    testWidgets('with nothing that opens the pairing there is no band for it', (tester) async {
      final app = await noRadioApp(tester);
      await app.store.keepConversation(ConversationId.channel(publicSlot), title: 'Public');
      await show(tester, app, hasRadio: false);
      expect(statusLine(tester), 'No radio connected');
      expect(find.byKey(const Key('band')), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    });
  });

  group('the status line on the screen', () {
    testWidgets('follows the radio: connecting, connected, radios heard passing on, out of reach', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await show(tester, scene.bench.app);
      expect(statusLine(tester), 'Not connected');

      await really(tester, () async {
        await scene.bench.app.connect();
        await scene.bench.settle();
      });
      expect(statusLine(tester), 'Connected');

      await really(tester, () => scene.bench.hear(heardFrame(path: [0x4c], payload: [1, 2])));
      expect(statusLine(tester), 'Connected · 1 relay nearby');
      await really(tester, () => scene.bench.hear(heardFrame(path: [0x5a], payload: [1, 2])));
      expect(statusLine(tester), 'Connected · 2 relays nearby');

      await really(tester, () => scene.bench.pass(const Duration(minutes: 30)));
      expect(statusLine(tester), 'Connected');

      await really(tester, () async {
        scene.bench.link.drop(LinkFault.outOfRange);
        await scene.bench.settle();
      });
      expect(statusLine(tester), 'Radio out of reach');
    });

    testWidgets('all is well: a plain line at the size and in the ink of a message. A fault: bold, in the warning colour, with the "not sent" disc', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app, onPairRadio: () {});
      var line = tester.widget<Text>(find.byKey(const Key('status-line')));
      expect(line.style!.color, StafettColors.light.ink, reason: 'not the muted ink: it is the one thing that says whether a message can travel');
      expect(line.style!.fontSize, StafettType.body.fontSize);
      expect(line.style!.fontWeight, StafettType.regular);
      expect(find.byType(DeliveryMark), findsNothing);
      expect(find.byKey(const Key('band')), findsNothing, reason: 'nothing to mend');

      await really(tester, () async {
        scene.bench.link.drop(LinkFault.bluetoothOff);
        await scene.bench.settle();
      });
      line = tester.widget<Text>(find.byKey(const Key('status-line')));
      expect(statusLine(tester), 'Bluetooth is off', reason: 'nothing opens "Settings" here, so no "Tap to fix"');
      expect(line.style!.color, StafettColors.light.warning);
      expect(line.style!.fontWeight, StafettType.bold);
      expect(line.style!.fontSize, StafettType.body.fontSize);
      final disc = find.descendant(of: find.byKey(const Key('header')), matching: find.byType(DeliveryMark));
      expect(tester.widget<DeliveryMark>(disc).state, DeliveryState.failed);
      expect(tester.getCenter(disc).dy, moreOrLessEquals(tester.getCenter(find.byKey(const Key('status-line'))).dy, epsilon: 1), reason: 'the disc and the words share a middle');
    });

    testWidgets('a fault the person mends says "Tap to fix" after its words while both fit on the one line, and the tap opens "Settings"', (tester) async {
      final scene = await really(tester, () => Scene.open());
      var opened = 0;
      await show(tester, scene.bench.app, onPairRadio: () {}, onOpenRadio: () => opened++);
      for (final (fault, said) in [
        (LinkFault.bluetoothOff, 'Bluetooth is off · Tap to fix'),
        (LinkFault.staleBond, 'Connect the radio again · Tap to fix'),
        (LinkFault.permissionMissing, 'Bluetooth is not allowed · Tap to fix'),
        (LinkFault.outOfRange, 'Radio out of reach'),
      ]) {
        await really(tester, () async {
          await scene.bench.app.connect();
          await scene.bench.settle();
          scene.bench.link.drop(fault);
          await scene.bench.settle();
        });
        expect(statusLine(tester), said);
        expect(tester.getSize(find.byKey(const Key('status-line'))).height, 26, reason: 'one line: $said');
        final painted = tester.renderObject<RenderParagraph>(find.byKey(const Key('status-line')));
        expect(painted.didExceedMaxLines, isFalse, reason: 'all of it is read: $said');
      }
      await tester.tap(find.byKey(const Key('status-line')));
      expect(opened, 1);
    });

    testWidgets('a radio that is away, with chats: the chats stay, the line says so, and no band comes under it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, onPairRadio: () {}, onOpenRadio: () {});
      await really(tester, () async {
        scene.bench.link.drop(LinkFault.outOfRange);
        await scene.bench.settle();
      });
      expect(statusLine(tester), 'Radio out of reach');
      expect(find.text(tall), findsOneWidget, reason: 'the chats are still there');
      expect(find.byKey(const Key('band')), findsNothing, reason: 'the header says it (NEWCOMER-APP-38)');
    });

    testWidgets('tries to reconnect do not move the chats: nothing above them changes height (NEWCOMER-APP-38)', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, onPairRadio: () {}, onOpenRadio: () {});
      final top = tester.getTopLeft(find.text(tall)).dy;
      for (final fault in [LinkFault.outOfRange, LinkFault.radioGone, LinkFault.bluetoothOff]) {
        await really(tester, () async {
          scene.bench.link.drop(fault);
          await scene.bench.settle();
        });
        expect(find.byKey(const Key('band')), findsNothing, reason: '$fault');
        expect(tester.getTopLeft(find.text(tall)).dy, top, reason: 'off by $fault');
        await really(tester, () async {
          await scene.bench.app.connect();
          await scene.bench.settle();
        });
        expect(statusLine(tester), startsWith('Connected'));
        expect(tester.getTopLeft(find.text(tall)).dy, top, reason: 'back after $fault');
      }
    });

    testWidgets('a link closed on purpose is no fault: no band', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await show(tester, scene.bench.app, onPairRadio: () {}, onOpenRadio: () {});
      expect(statusLine(tester), 'Not connected');
      expect(find.byKey(const Key('band')), findsNothing, reason: 'the app is in this state for a moment at every start');
    });

    testWidgets('a tap opens "Settings" when there is one to open', (tester) async {
      final scene = await really(tester, () => Scene.open());
      var opened = 0;
      await show(tester, scene.bench.app, onOpenRadio: () => opened++);
      await tester.tap(find.byKey(const Key('status-line')));
      expect(opened, 1);
    });

    testWidgets('the three dots open a menu with "Settings", which opens it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      var opened = 0;
      await show(tester, scene.bench.app, onOpenRadio: () => opened++);
      expect(find.text('Settings'), findsNothing);
      expect(tester.getSize(find.byKey(const Key('menu'))).shortestSide, greaterThanOrEqualTo(Shape.touch));
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      expect(opened, 0);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(find.text('Settings'), findsNothing, reason: 'the menu closed');
    });

    testWidgets('the menu also has "What the ticks mean": every mark of the chat, with its words and a sentence', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app, onOpenRadio: () {});
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('What the ticks mean'));
      await tester.pumpAndSettle();
      expect(find.byType(TicksScreen), findsOneWidget);
      // Seven rows, one for each thing a mark can say. One tick has three rows: what it says with one
      // person, and the two things it says in a group.
      expect(TicksScreen.marks.map((mark) => (mark.$1, mark.$2)).toList(), [
        (DeliveryState.sending, false),
        (DeliveryState.sent, false),
        (DeliveryState.repeated, true),
        (DeliveryState.heardNearby, true),
        (DeliveryState.delivered, false),
        (DeliveryState.notConfirmed, false),
        (DeliveryState.failed, false),
      ]);
      for (final (state, group, _) in TicksScreen.marks) {
        final mark = tester.widget<DeliveryMark>(find.byKey(Key('tick-${state.name}')));
        expect(mark.group, group, reason: state.name);
        expect(find.text(deliveryWords(state, group: group)), findsOneWidget, reason: state.name);
      }
      expect(
        [for (final (state, group, _) in TicksScreen.marks) tickFor(state, group: group)],
        [Tick.clock, Tick.one, Tick.one, Tick.one, Tick.two, Tick.unsure, Tick.failed],
        reason: 'two ticks are drawn once on the page: they mean one thing',
      );
      expect(find.text('Your message is on its way.'), findsOneWidget);
      expect(find.text('To one person: your radio has sent it. Their radio has not answered yet.'), findsOneWidget);
      expect(find.text('In a group: a relay has passed it on. That does not say who has got it.'), findsOneWidget);
      expect(find.text('The other person\'s radio has got it. Two ticks never mean anything else.'), findsOneWidget);
      expect(find.text('Your radio did not send it. Check that it is connected.'), findsOneWidget);
      final notRead = find.byKey(const Key('ticks-not-read'));
      expect(tester.widget<Text>(notRead).data, 'No mark says that somebody has read a message. Stafett cannot know that.');
      expect(tester.widget<Text>(notRead).style!.fontSize, StafettType.body.fontSize, reason: 'not small print');
      expect(tester.getTopLeft(notRead).dy, greaterThan(tester.getBottomLeft(find.byKey(const Key('tick-failed'))).dy));
      expect(find.textContaining('epeater'), findsNothing);
      expect(find.textContaining('did not take'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ConversationsScreen), findsOneWidget);
    });

    testWidgets('with no "Settings" to open, the dots are there without it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app);
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsNothing);
      expect(find.text('What the ticks mean'), findsOneWidget);
      expect(find.text('Licences'), findsOneWidget);
    });

    testWidgets('"Licences" is the menu\'s last entry and opens the licences of the packages', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app, onOpenRadio: () {});
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Licences')).dy, greaterThan(tester.getTopLeft(find.text('What the ticks mean')).dy));
      expect(tester.getTopLeft(find.text('What the ticks mean')).dy, greaterThan(tester.getTopLeft(find.text('Settings')).dy));
      await tester.tap(find.text('Licences'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(LicensePage), findsOneWidget);
    });

    test('the menu has a bubble\'s corner, not a square one', () {
      final shape = StafettTheme.light.popupMenuTheme.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(Shape.bubble));
    });

    testWidgets('the line is one line in every state, also at 1.3 times the text size and with a radio whose name is 31 bytes', (tester) async {
      for (final scale in [1.0, 1.3]) {
        final scene = await really(tester, () => Scene.open(radio: LongNamedRadio()));
        await scene.fiveConversations();
        await show(tester, scene.bench.app, onPairRadio: () {}, onOpenRadio: () {}, textScale: scale);
        expect(scene.bench.app.status.radioName, LongNamedRadio.name);
        final line = find.byKey(const Key('status-line'));
        void isOneLine(String said) {
          expect(statusLine(tester), said);
          expect(tester.getSize(line).height, moreOrLessEquals(26 * scale, epsilon: 1), reason: '$said at $scale');
          expect(tester.renderObject<RenderParagraph>(line).didExceedMaxLines, isFalse, reason: '$said at $scale is read whole');
          expect(tester.takeException(), isNull);
        }

        isOneLine('Connected');
        await really(tester, () async {
          for (var repeater = 0x10; repeater < 0x10 + 12; repeater++) {
            await scene.bench.hear(heardFrame(path: [repeater], payload: [1, 2]));
          }
        });
        isOneLine('Connected · 12 relays nearby');
        final header = find.ancestor(of: line, matching: find.byType(InkWell));
        expect(tester.getSize(header).height, greaterThanOrEqualTo(Shape.touch));
        expect(tester.getSize(header).width, 390);
        for (final (fault, said, more) in [
          (LinkFault.outOfRange, 'Radio out of reach', ''),
          (LinkFault.bluetoothOff, 'Bluetooth is off', ' · Tap to fix'),
          (LinkFault.staleBond, 'Connect the radio again', ' · Tap to fix'),
          (LinkFault.permissionMissing, 'Bluetooth is not allowed', ' · Tap to fix'),
        ]) {
          await really(tester, () async {
            await scene.bench.app.connect();
            await scene.bench.settle();
            scene.bench.link.drop(fault);
            await scene.bench.settle();
          });
          expect(statusLine(tester), anyOf(said, '$said$more'), reason: '"Tap to fix" only where it fits');
          isOneLine(statusLine(tester));
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('"Tap to fix" is left out where the line has no room for it, and a line that is still too long ends in three dots', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app, onPairRadio: () {}, onOpenRadio: () {}, textScale: 1.3);
      await really(tester, () async {
        scene.bench.link.drop(LinkFault.staleBond);
        await scene.bench.settle();
      });
      expect(statusLine(tester), 'Connect the radio again', reason: 'with "Tap to fix" it would not fit at this size');
      await tester.pumpWidget(const SizedBox());
      await show(tester, scene.bench.app, onPairRadio: () {}, onOpenRadio: () {}, textScale: 2.4);
      final line = find.byKey(const Key('status-line'));
      expect(tester.widget<Text>(line).overflow, TextOverflow.ellipsis);
      expect(tester.widget<Text>(line).maxLines, 1);
      expect(tester.renderObject<RenderParagraph>(line).didExceedMaxLines, isTrue, reason: 'the last resort');
      expect(tester.getSize(line).height, moreOrLessEquals(26 * 2.4, epsilon: 1));
      expect(tester.takeException(), isNull);
    });

    test('what the line says in a given width: the words with "Tap to fix" where both fit, else the words', () {
      const words = HeaderWords('Bluetooth is off', more: 'Tap to fix', isFault: true);
      const plain = HeaderWords('Connected');
      const none = TextScaler.noScaling;
      expect(headerLine(words, StafettType.bodyBold, none, 2000), 'Bluetooth is off · Tap to fix');
      expect(headerLine(words, StafettType.bodyBold, none, 40), 'Bluetooth is off');
      expect(headerLine(words, StafettType.bodyBold, const TextScaler.linear(100), 2000), 'Bluetooth is off');
      expect(headerLine(plain, StafettType.body, none, 1), 'Connected');
    });

    testWidgets('the header is as high in every state: the chats do not jump when the radio comes and goes', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await scene.fiveConversations();
      await show(tester, scene.bench.app, onOpenRadio: () {});
      final header = find.byKey(const Key('header'));
      final high = tester.getSize(header).height;
      await really(tester, () async {
        await scene.bench.app.connect();
        await scene.bench.settle();
        for (var repeater = 0x10; repeater < 0x10 + 12; repeater++) {
          await scene.bench.hear(heardFrame(path: [repeater], payload: [1, 2]));
        }
      });
      expect(statusLine(tester), 'Connected · 12 relays nearby');
      expect(tester.getSize(header).height, high);
      await really(tester, () async {
        scene.bench.link.drop(LinkFault.bluetoothOff);
        await scene.bench.settle();
      });
      expect(tester.getSize(header).height, high, reason: 'no button was offered to open the search, so no band');
    });

    testWidgets('the header stands on red while not connected, green once connected, red again when the radio goes', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await scene.fiveConversations();
      await show(tester, scene.bench.app, onOpenRadio: () {});
      Color? tint() => ((tester.widget<DecoratedBox>(find.byKey(const Key('header'))).decoration) as BoxDecoration).color;
      expect(tint(), StafettColors.light.headerOff);
      await really(tester, () async {
        await scene.bench.app.connect();
        await scene.bench.settle();
      });
      await tester.pump();
      expect(tint(), StafettColors.light.headerConnected);
      await really(tester, () async {
        scene.bench.link.drop(LinkFault.bluetoothOff);
        await scene.bench.settle();
      });
      await tester.pump();
      expect(tint(), StafettColors.light.headerOff);
      expect({StafettColors.light.headerOff, StafettColors.light.headerConnecting, StafettColors.light.headerConnected}.length, 3);
      expect({StafettColors.dark.headerOff, StafettColors.dark.headerConnecting, StafettColors.dark.headerConnected}.length, 3);
    });
  });

  group('the conversations list', () {
    testWidgets('with a radio that knows nobody and no conversations: one sentence in the middle, and the round button on Groups only', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..slots = {}..contacts = []));
      await show(tester, scene.bench.app);
      final words = find.text('No people yet.');
      expect(tester.getCenter(words).dx, 195);
      expect(tester.getCenter(words).dy, inInclusiveRange(280, 480));
      expect(newChatButton, findsNothing, reason: 'People has no plus (NEWCOMER-APP-49)');
      await showGroups(tester);
      expect(newChatButton, findsOneWidget);
      expect(find.text('No group chats yet.\nTap the plus to join a group.'), findsOneWidget);
      expect(find.byKey(const Key('open-group')), findsNothing);
      expect(find.text('Connect your radio'), findsNothing);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('with a radio that has groups, no conversations and "Auto-add groups" off: the first group is offered, in an outline', (tester) async {
      final scene = await really(tester, () => Scene.open(autoGroups: false));
      await show(tester, scene.bench.app, people: false);
      final words = find.text('No group chats yet.\nSay hello in the group Public.');
      expect(tester.getCenter(words).dx, 195);
      expect(tester.getCenter(words).dy, inInclusiveRange(280, 480));
      final open = find.widgetWithText(OutlinedButton, 'Open Public');
      expect(tester.getSize(open).height, greaterThanOrEqualTo(Shape.touch));
      expect(find.text('Open #vandring'), findsNothing, reason: 'one thing to do');
      expect(find.byType(FilledButton), findsOneWidget, reason: 'the plus is the one yellow button');
      await tester.tap(open);
      await really(tester, pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect((await really(tester, () => scene.store.conversations())).single.title, 'Public');
      // Its key is not the one everybody has here, so it counts as a private group.
      expect((scene.bench.app.secrets as MemorySecrets).kept, hasLength(1));
    });

    testWidgets('the rows are in the order of the latest message, newest first', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      for (final titles in [[tall, hill, lake], ['#vandring', 'Public']]) {
        final tops = [for (final title in titles) tester.getTopLeft(find.text(title)).dy];
        expect(tops, [...tops]..sort());
        expect(tops.first, lessThan(200), reason: 'each list starts under the header');
        await showGroups(tester);
      }
      expect(find.textContaining('No chats yet'), findsNothing);
    });

    testWidgets('a row has the title, the latest message in one line, and when it came', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      expect(find.text('Kettle is on if you pass by'), findsOneWidget);
      expect(find.text('On the ridge, wind from the west'), findsNothing);
      expect(find.text('Back at the cabin now'), findsOneWidget);
      expect(find.text('11:42'), findsOneWidget);
      expect(find.text('08:15'), findsOneWidget);
      expect(find.text('Tuesday'), findsOneWidget);
      for (final title in [tall, hill, lake]) {
        expect(tester.getSize(rowOf(title)), const Size(390, Shape.chatRow), reason: title);
      }
      expect(Shape.chatRow, greaterThanOrEqualTo(Shape.touch + Space.m), reason: 'a row is a comfortable target outdoors');
      expect(find.byType(Divider), findsNothing, reason: 'the pictures part the rows');
      expect(
        tester.getTopLeft(find.text('08:15')).dy - tester.getTopLeft(find.text(hill)).dy,
        tester.getTopLeft(find.text('11:42')).dy - tester.getTopLeft(find.text(tall)).dy,
        reason: 'the time stands on the name\'s line, with an unread count under it or not',
      );
      await showGroups(tester);
      expect(find.text('$mast: Anyone on from the north side?'), findsOneWidget, reason: 'a channel message says who wrote it');
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Saturday'), findsOneWidget);
      for (final title in ['#vandring', 'Public']) {
        expect(tester.getSize(rowOf(title)), const Size(390, Shape.chatRow), reason: title);
      }
    });

    testWidgets('a row starts with a round picture: a person\'s initials on their colour, "#" for a group', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      SenderPicture pictureOf(String title) =>
          tester.widget<SenderPicture>(find.descendant(of: rowOf(title), matching: find.byType(SenderPicture)));
      for (final title in [tall, hill, lake]) {
        expect(pictureOf(title).channel, isFalse, reason: title);
        expect(pictureOf(title).name, title);
        expect(pictureOf(title).size, Shape.pictureList);
      }
      expect(find.descendant(of: rowOf(tall), matching: find.text('TM')), findsOneWidget);
      final picture = find.descendant(of: rowOf(tall), matching: find.byType(SenderPicture));
      expect(tester.getTopLeft(picture).dx, Space.m);
      expect(tester.getTopLeft(find.text(tall)).dx, Space.m + Shape.pictureList + Space.m, reason: 'the name starts after the picture');
      expect(tester.getCenter(picture).dy, tester.getCenter(rowOf(tall)).dy, reason: 'the picture stands in the middle of the row');
      await showGroups(tester);
      for (final title in ['#vandring', 'Public']) {
        expect(pictureOf(title).channel, isTrue, reason: title);
      }
      // A group's picture is two people drawn, with no "#": the name has it when it is a hashtag group.
      for (final title in ['#vandring', 'Public']) {
        expect(find.descendant(of: rowOf(title), matching: find.byKey(const Key('group-mark'))), findsOneWidget, reason: title);
        expect(find.descendant(of: rowOf(title), matching: find.text('#')), findsNothing, reason: title);
      }
      expect(find.text('#vandring'), findsOneWidget, reason: 'the name is shown as the radio has it');
    });

    testWidgets('a picture follows a rename, as the title does', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      await scene.store.keepConversation(ConversationId.contact(tallContact), title: 'Signe');
      await tester.pumpAndSettle();
      expect(find.descendant(of: rowOf('Signe'), matching: find.text('S')), findsOneWidget);
      expect(find.text('TM'), findsNothing);
    });

    testWidgets('the unread count stands on a round yellow badge under the time, only on the row that has unread messages', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      expect(find.text('2'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('2 unread messages')), findsOneWidget);
      final badge = find.byKey(const Key('unread'));
      expect(badge, findsOneWidget);
      final decoration = tester.widget<Container>(badge).decoration! as ShapeDecoration;
      expect(decoration.color, StafettColors.light.accent);
      expect(decoration.shape, isA<StadiumBorder>());
      expect(tester.getSize(badge), const Size(Shape.badge, Shape.badge), reason: 'one digit: a disc');
      expect(tester.widget<Text>(find.text('2')).style!.color, StafettColors.light.onAccent);
      expect(tester.getTopLeft(badge).dy, greaterThan(tester.getBottomLeft(find.text('11:42')).dy), reason: 'under the time');
      expect(tester.getTopRight(badge).dx, 390 - Space.m, reason: 'the badge ends at the margin');
      expect(tester.getTopRight(find.text('11:42')).dx, 390 - Space.m, reason: 'the time ends at the margin');
      handle.dispose();
    });

    testWidgets('a count of two or three digits widens the badge, and above 99 it says "99+"', (tester) async {
      final scene = await really(tester, () => Scene.open());
      for (var i = 0; i < 12; i++) {
        await scene.heardFrom(tallContact, 'Message $i', time: 1700000500 + i);
      }
      await show(tester, scene.bench.app);
      final badge = find.byKey(const Key('unread'));
      expect(find.descendant(of: badge, matching: find.text('12')), findsOneWidget);
      expect(tester.getSize(badge).height, Shape.badge);
      expect(tester.getSize(badge).width, greaterThan(Shape.badge));
      for (var i = 12; i < 100; i++) {
        await scene.heardFrom(tallContact, 'Message $i', time: 1700000500 + i);
      }
      await tester.pumpAndSettle();
      expect(find.descendant(of: badge, matching: find.text('99+')), findsOneWidget);
      expect(tester.getTopRight(badge).dx, 390 - Space.m);
    });

    testWidgets('a row with unread messages has its name, message and time in bold; a read row has none of them bold', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      TextStyle styleOf(String words) => tester.widget<Text>(find.text(words)).style!;
      expect(styleOf(tall).fontWeight, StafettType.bold);
      expect(styleOf('Kettle is on if you pass by').fontWeight, StafettType.bold);
      expect(styleOf('Kettle is on if you pass by').color, StafettColors.light.ink);
      expect(styleOf('11:42').fontWeight, StafettType.bold);
      expect(styleOf('11:42').color, StafettColors.light.ink);
      expect(styleOf(lake).fontWeight, StafettType.medium, reason: 'a read name is medium: it stands out from its message without the weight of an unread one');
      expect(styleOf(lake).color, StafettColors.light.ink);
      expect(styleOf('Back at the cabin now').fontWeight, StafettType.regular);
      expect(styleOf('Back at the cabin now').color, StafettColors.light.inkMuted);
      expect(styleOf('Tuesday').fontWeight, StafettType.regular);
      expect(styleOf('Tuesday').color, StafettColors.light.inkMuted);
    });

    testWidgets('a message of yours starts with its mark; one that was not sent says so in words', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app);
      var marks = tester.widgetList<DeliveryMark>(find.byType(DeliveryMark)).toList();
      expect(marks.map((m) => (m.state, m.group)), [(DeliveryState.failed, false)]);
      expect(marks.every((m) => !m.showWords), isTrue);
      expect(find.textContaining('Not sent. Are you coming up today?', findRichText: true), findsOneWidget);
      await showGroups(tester);
      marks = tester.widgetList<DeliveryMark>(find.byType(DeliveryMark)).toList();
      expect(marks.map((m) => (m.state, m.group)), [(DeliveryState.repeated, true)], reason: 'a group\'s row draws a group\'s mark');
      expect(marks.every((m) => !m.showWords), isTrue);
      expect(find.textContaining('Trail is clear up to the ridge', findRichText: true), findsOneWidget);
      expect(find.textContaining('Not sent. Trail', findRichText: true), findsNothing);
    });

    testWidgets('the tick before a message of yours: one in a group that passed it on, two only for one person whose radio has it', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(ConversationId.channel(trailSlot), '#vandring', 'Trail is clear', DeliveryState.repeated, outboxId: 1);
      await scene.wrote(ConversationId.channel(publicSlot), 'Public', 'Anyone there', DeliveryState.sent, outboxId: 2);
      await scene.wrote(ConversationId.contact(lakeContact), lake, 'On my way', DeliveryState.delivered, outboxId: 3);
      await scene.wrote(ConversationId.contact(hillContact), hill, 'Hello', DeliveryState.sent, outboxId: 4);
      await show(tester, scene.bench.app);
      Tick tickOf(String title) {
        final mark = tester.widget<DeliveryMark>(find.descendant(of: rowOf(title), matching: find.byType(DeliveryMark)));
        return tickFor(mark.state, group: mark.group);
      }

      expect(tickOf(lake), Tick.two);
      expect(tickOf(hill), Tick.one);
      // A row is read as one thing: the name, the mark's words, the message.
      expect(find.bySemanticsLabel(RegExp('$lake[\\s\\S]*Delivered[\\s\\S]*On my way')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('$hill[\\s\\S]*Sent[\\s\\S]*Hello')), findsOneWidget);
      await showGroups(tester);
      expect(tickOf('#vandring'), Tick.one);
      expect(tickOf('Public'), Tick.clock, reason: 'sent, and no radio heard passing it on yet');
      expect(find.bySemanticsLabel(RegExp(r'#vandring[\s\S]*Passed on[\s\S]*Trail is clear')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'Public[\s\S]*Sending[\s\S]*Anyone there')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a message with no answer says so in the chat\'s own words', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.wrote(ConversationId.contact(lakeContact), lake, 'Hello?', DeliveryState.notConfirmed, outboxId: 1);
      await show(tester, scene.bench.app);
      expect(find.textContaining('May not have arrived. Hello?', findRichText: true), findsOneWidget);
      expect(find.textContaining('Not confirmed', findRichText: true), findsNothing);
    });

    testWidgets('the words of a failure in the list are the delivery mark\'s words', (tester) async {
      for (final state in [DeliveryState.failed, DeliveryState.notConfirmed]) {
        final scene = await really(tester, () => Scene.open());
        await scene.wrote(ConversationId.contact(lakeContact), lake, 'Hello?', state, outboxId: 1);
        await show(tester, scene.bench.app);
        expect(find.textContaining('${deliveryWords(state, group: false)}. Hello?', findRichText: true), findsOneWidget, reason: state.name);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a long name and a long message end in three dots, and the time and the badge keep their place', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.twelveConversations();
      await show(tester, scene.bench.app);
      expect(tester.takeException(), isNull);
      final name = find.text(longName);
      expect(tester.getSize(name).height, 26, reason: 'one line');
      expect(tester.getTopRight(name).dx, lessThanOrEqualTo(tester.getTopLeft(find.text('11:55')).dx - Space.s));
      expect(tester.getTopRight(find.text('11:55')).dx, 390 - Space.m);
      expect(tester.getSize(rowOf(longName)).height, Shape.chatRow);
      final badge = find.descendant(of: rowOf(longName), matching: find.byKey(const Key('unread')));
      expect(tester.getTopRight(badge).dx, 390 - Space.m);
      final preview = find.textContaining('The long way round');
      expect(tester.getSize(preview).height, 20, reason: 'one line');
      expect(tester.getTopRight(preview).dx, lessThanOrEqualTo(tester.getTopLeft(badge).dx - Space.s));
    });

    testWidgets('the last row can be scrolled clear of the round button', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.twelveConversations();
      await show(tester, scene.bench.app, people: false);
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      final last = rowOf('Public');
      expect(tester.getBottomLeft(last).dy, lessThanOrEqualTo(tester.getTopLeft(newChatButton).dy));
    });

    testWidgets('a message that comes in shows at once, and its conversation moves to the top', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, people: false);
      expect(tester.getTopLeft(find.text('#vandring')).dy, lessThan(tester.getTopLeft(find.text('Public')).dy), reason: 'the older one is below, before');
      scene.time = noon.add(const Duration(minutes: 1));
      await really(tester, () => scene.bench.receive(channelMessageFrame(channel: 0, text: '$tall: Radio check', time: 1700000700)));
      expect(find.text('$tall: Radio check'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Public')).dy, lessThan(tester.getTopLeft(find.text('#vandring')).dy));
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

    testWidgets('the round button opens the picking screen', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app, people: false);
      await tester.tap(newChatButton);
      await tester.pumpAndSettle();
      expect(find.byType(NewChatScreen), findsOneWidget);
    });

    testWidgets('the round button: a disc in the accent at the lower right, larger than a thumb, named for a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, people: false);
      expect(tester.getSize(newChatButton), const Size(Shape.floating, Shape.floating));
      expect(Shape.floating, greaterThanOrEqualTo(Shape.touch));
      expect(tester.getBottomRight(newChatButton), Offset(390 - Space.m, tester.getTopLeft(find.byKey(const Key('tabs'))).dy - Space.m), reason: 'clear of the tabs');
      final button = tester.widget<FilledButton>(newChatButton);
      expect(button.style!.shape!.resolve({}), isA<CircleBorder>());
      expect(Theme.of(tester.element(newChatButton)).filledButtonTheme.style!.backgroundColor!.resolve({}), StafettColors.light.accent);
      expect(find.bySemanticsLabel('Add a group'), findsOneWidget, reason: 'on Groups it only adds groups (NEWCOMER-APP-47)');
      expect(find.text('Add a group'), findsNothing, reason: 'the button has a drawing, not words');
      await showPeople(tester);
      expect(newChatButton, findsNothing, reason: 'People has no plus (NEWCOMER-APP-49)');
      handle.dispose();
    });

    testWidgets('the dark theme is used when the phone is set to dark', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await show(tester, scene.bench.app, mode: ThemeMode.dark);
      expect(Theme.of(tester.element(find.byType(ConversationsScreen))).brightness, Brightness.dark);
    });
  });

  group('search in the list', () {
    ConversationRow row(String title, {String? said}) => ConversationRow(
      Conversation(id: ConversationId.contact(person(title.hashCode % 200 + 1, title)), title: title, lastMessageAt: null, unread: 0),
      said == null
          ? null
          : StoredMessage(
              id: 1,
              conversation: ConversationId.contact(person(title.hashCode % 200 + 1, title)),
              outgoing: false,
              text: said,
              senderName: null,
              senderTime: 1,
              localTime: noon,
              state: null,
              attempts: 0,
            ),
    );
    List<String> named(List<ConversationRow> rows, String typed) => [for (final found in rowsNamed(rows, typed)) found.conversation.title];

    test('the rows with what was typed anywhere in their name, in the order they came', () {
      final rows = [row('Karin'), row('#vandring'), row('Nils'), row('Ann-Charlotte Bergman Sundqvist'), row('Public')];
      expect(named(rows, 'an'), ['#vandring', 'Ann-Charlotte Bergman Sundqvist']);
      expect(named(rows, 'n'), ['Karin', '#vandring', 'Nils', 'Ann-Charlotte Bergman Sundqvist']);
      expect(named(rows, 'Public'), ['Public']);
      expect(named(rows, '#'), ['#vandring']);
      expect(named(rows, 'zzz'), isEmpty);
    });

    test('capital letters and spaces around what was typed make no difference; nothing typed gives every row', () {
      final rows = [row('Karin'), row('Olle Berg')];
      expect(named(rows, 'KAR'), ['Karin']);
      expect(named(rows, '  olle b '), ['Olle Berg']);
      expect(named(rows, ''), ['Karin', 'Olle Berg']);
      expect(named(rows, '   '), ['Karin', 'Olle Berg']);
      expect(rowsNamed(const [], 'a'), isEmpty);
    });

    test('only the name is looked at, not what was written in the chat', () {
      final rows = [row('Karin', said: 'See you at the shelter'), row('Shelter crew', said: 'Hello')];
      expect(named(rows, 'shelter'), ['Shelter crew']);
    });

    testWidgets('a magnifying glass beside the three dots, once there is a chat to find', (tester) async {
      final scene = await really(tester, () => Scene.open(autoGroups: false));
      await show(tester, scene.bench.app, onOpenRadio: () {}, people: false);
      expect(find.byKey(const Key('search')), findsNothing, reason: 'no chat yet: nothing to find');
      await scene.fiveConversations();
      await tester.pumpAndSettle();
      final glass = find.byKey(const Key('search'));
      expect(tester.getSize(glass).shortestSide, greaterThanOrEqualTo(Shape.touch));
      expect(tester.getRect(glass).right, tester.getRect(find.byKey(const Key('menu'))).left, reason: 'right beside the dots');
      expect(tester.getRect(glass).top, tester.getRect(find.byKey(const Key('menu'))).top);
      expect(find.byTooltip('Search chats'), findsOneWidget);
      expect(find.byKey(const Key('chat-search')), findsNothing);
    });

    testWidgets('a tap turns the header into a field, as high as before, and what is typed narrows the chats by name', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.twelveConversations();
      await show(tester, scene.bench.app, onOpenRadio: () {});
      final header = find.byKey(const Key('header'));
      final high = tester.getSize(header).height;
      final firstRow = tester.getTopLeft(find.text(longName)).dy;
      await tester.tap(find.byKey(const Key('search')));
      await tester.pump();
      final field = find.byKey(const Key('chat-search'));
      expect(tester.widget<TextField>(field).autofocus, isTrue);
      expect(tester.widget<TextField>(field).decoration!.hintText, 'Search chats');
      expect(find.text('Stafett'), findsNothing, reason: 'the field took the title\'s place');
      expect(find.byKey(const Key('status-line')), findsNothing);
      expect(find.byKey(const Key('menu')), findsNothing);
      expect(find.byKey(const Key('search')), findsNothing);
      expect(tester.getSize(header).height, high, reason: 'the chats do not move when the search opens');
      expect(tester.getTopLeft(find.text(longName)).dy, firstRow);
      expect(tester.getRect(field).right, 390 - Space.m);
      await tester.enterText(field, 'ber');
      await tester.pump();
      expect(find.text(longName), findsOneWidget);
      expect(find.text('Olle Berg'), findsOneWidget);
      expect(find.text('Elsa'), findsNothing);
      expect(find.text('#vandring'), findsNothing);
      await tester.enterText(field, 'VAND');
      await tester.pump();
      expect(find.text('Olle Berg'), findsNothing);
      expect(find.text('#vandring'), findsNothing, reason: 'a group is found under its own tab');
      await showGroups(tester);
      expect(find.text('#vandring'), findsOneWidget);
      await showPeople(tester);
      await tester.enterText(field, 'car park');
      await tester.pump();
      expect(find.text('Elsa'), findsNothing, reason: 'what was written in a chat is not searched');
      final none = tester.widget<Text>(find.byKey(const Key('no-chat-named')));
      expect(none.data, 'No chat by that name.');
    });

    testWidgets('the arrow beside the field ends the search: the header and every chat are back', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, onOpenRadio: () {});
      await tester.tap(find.byKey(const Key('search')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('chat-search')), 'nils');
      await tester.pump();
      expect(find.text(hill), findsNothing);
      final arrow = find.byKey(const Key('search-close'));
      expect(tester.getSize(arrow).shortestSide, greaterThanOrEqualTo(Shape.touch));
      expect(find.byTooltip('Close the search'), findsOneWidget);
      await tester.tap(arrow);
      await tester.pump();
      expect(find.byKey(const Key('chat-search')), findsNothing);
      expect(find.text('Stafett'), findsOneWidget);
      expect(statusLine(tester), 'Connected');
      for (final title in [tall, hill, lake]) {
        expect(find.text(title), findsOneWidget, reason: title);
      }
      await showGroups(tester);
      for (final title in ['#vandring', 'Public']) {
        expect(find.text(title), findsOneWidget, reason: title);
      }
      await showPeople(tester);
      await tester.tap(find.byKey(const Key('search')));
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const Key('chat-search'))).controller!.text, isEmpty, reason: 'a new search starts empty');
    });

    testWidgets('the phone\'s own way back ends the search and does not leave the app', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, onOpenRadio: () {});
      await tester.tap(find.byKey(const Key('search')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('chat-search')), 'nils');
      await tester.pump();
      expect(await tester.binding.handlePopRoute(), isTrue, reason: 'the app took the way back itself');
      await tester.pump();
      expect(find.byKey(const Key('chat-search')), findsNothing);
      expect(find.byType(ConversationsScreen), findsOneWidget);
      expect(find.text(hill), findsOneWidget);
    });

    testWidgets('a chat that was found opens at a tap, and the search is as it was on the way back', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, onOpenRadio: () {});
      await tester.tap(find.byKey(const Key('search')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('chat-search')), 'nils');
      await tester.pump();
      await tester.tap(find.text(lake));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('chat-search'))).controller!.text, 'nils');
      expect(find.text(hill), findsNothing);
    });

    testWidgets('while a chat is looked for, no band stands under the field', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await scene.fiveConversations();
      await show(tester, scene.bench.app, hasRadio: false, onPairRadio: () {}, onOpenRadio: () {});
      expect(find.byKey(const Key('band')), findsOneWidget);
      await tester.tap(find.byKey(const Key('search')));
      await tester.pump();
      expect(find.byKey(const Key('band')), findsNothing);
      await tester.tap(find.byKey(const Key('search-close')));
      await tester.pump();
      expect(find.byKey(const Key('band')), findsOneWidget);
    });
  });

  group('new chat', () {
    Future<Scene> opened(WidgetTester tester, {Scene? scene, NearbyHello? hello, bool people = true}) async {
      final Scene shown = scene ?? await really<Scene>(tester, () => Scene.open());
      await show(tester, shown.bench.app, hello: hello, people: people);
      if (people) {
        await openPeoplePicker(tester, shown.bench.app, hello);
      } else {
        await tester.tap(newChatButton);
        await tester.pumpAndSettle();
      }
      return shown;
    }

    testWidgets('from the people tab it lists the people by name and no group; a repeater is no one to write to', (tester) async {
      await opened(tester);
      const how = 'People show up here once your radio has heard theirs. That can take a while.';
      final order = ['People', hill, lake, tall, how];
      final tops = [for (final words in order) tester.getTopLeft(find.text(words)).dy];
      expect(tops, [...tops]..sort());
      for (final group in ['Groups', 'Public', '#vandring', 'Join a group by name']) {
        expect(find.text(group), findsNothing, reason: group);
      }
      expect(find.text(mast), findsNothing, reason: 'a fixed radio on a mast is nobody to write to');
      expect(find.byKey(const Key('search')), findsNothing, reason: 'three people and two groups fit on one screen');
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('from the groups tab it offers only new groups, by name or private: no group the radio has, and no person (NEWCOMER-APP-47)', (tester) async {
      await opened(tester, people: false);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('Add a group')), findsOneWidget);
      final order = ['Join a group by name', 'Join', 'Join a private group'];
      final tops = [for (final words in order) tester.getTopLeft(find.text(words)).dy];
      expect(tops, [...tops]..sort());
      for (final other in ['Groups', 'Public', '#vandring', 'People', hill, lake, tall]) {
        expect(find.descendant(of: find.byType(NewChatScreen), matching: find.text(other)), findsNothing, reason: other);
      }
    });

    testWidgets('only people are listed: not a radio that passes messages on, a room or a sensor', (tester) async {
      final radio = meshRadio()
        ..contacts = [
          contactFrame(seed: 1, name: hill),
          contactFrame(seed: 120, name: mast, type: 2),
          contactFrame(seed: 140, name: 'Notice board', type: 3),
          contactFrame(seed: 160, name: 'Weather-4', type: 4),
        ];
      final scene = await really(tester, () => Scene.open(radio: radio));
      await opened(tester, scene: scene);
      expect(find.text(hill), findsOneWidget);
      for (final other in [mast, 'Notice board', 'Weather-4']) {
        expect(find.text(other), findsNothing, reason: other);
      }
    });

    testWidgets('a person only another of the owner\'s radios knows is listed too', (tester) async {
      final scene = await really(tester, () async {
        final scene = await Scene.open();
        final link = ScriptedLink(), other = meshRadio()..contacts = [contactFrame(seed: 33, name: 'Known elsewhere')];
        final self = selfInfoFrame();
        self[4] = 0xB0;
        link.onSend = (f) => f[0] == cmdAppStart ? [self] : other.answer(f);
        await scene.bench.app.addRadio(link);
        await link.open();
        await scene.bench.settle();
        return scene;
      });
      await opened(tester, scene: scene);
      expect(find.text('Known elsewhere'), findsOneWidget);
      expect(find.text(hill), findsOneWidget);
    });

    testWidgets('how people get into the list is said under them, quietly, and promises no time', (tester) async {
      await opened(tester);
      final how = tester.widget<Text>(find.byKey(const Key('people-how')));
      expect(how.data, 'People show up here once your radio has heard theirs. That can take a while.');
      expect(how.style!.color, StafettColors.light.inkMuted);
      expect(how.data, isNot(matches(RegExp(r'\d|minute|second|hour'))));
      expect(find.byKey(const Key('tell-nearby')), findsNothing, reason: 'nothing transmits unless the build switches it on');
    });

    group('"Tell people nearby I am here"', () {
      Future<Scene> withHello(WidgetTester tester, NearbyHello hello, {HelloRadio? radio}) async {
        final scene = await really(tester, () => Scene.open(radio: radio ?? HelloRadio()));
        return opened(tester, scene: scene, hello: hello);
      }

      Future<void> tapTell(WidgetTester tester) async {
        await tester.tap(find.byKey(const Key('tell-nearby')));
        for (var i = 0; i < 3; i++) {
          await really(tester, pumpEventQueue);
        }
        await tester.pump();
      }

      String told(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('told'))).data!;

      testWidgets('is not on the screen while the switch is off, and nothing is sent', (tester) async {
        final scene = await withHello(tester, NearbyHello(enabled: false));
        expect(find.byKey(const Key('tell-nearby')), findsNothing);
        expect(find.text('Tell people nearby I am here'), findsNothing);
        expect(scene.bench.count(HelloRadio.sayName), 0);
      });

      testWidgets('switched on: an outlined button under the sentence, as wide as the screen\'s margins allow, and nothing is sent before a tap', (tester) async {
        final scene = await withHello(tester, NearbyHello(enabled: true));
        final words = find.widgetWithText(OutlinedButton, 'Tell people nearby I am here');
        expect(words, findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Tell people nearby I am here'), findsNothing, reason: 'not words in a sentence any more');
        expect(tester.getSize(words).width, 390 - 2 * Space.m);
        expect(tester.getSize(words).height, greaterThanOrEqualTo(Shape.touch));
        expect(find.byType(FilledButton), findsNothing, reason: 'an outline: nothing on this screen is the one main thing');
        expect(tester.getTopLeft(words).dy, greaterThanOrEqualTo(tester.getBottomLeft(find.byKey(const Key('people-how'))).dy));
        expect(find.byKey(const Key('told')), findsNothing);
        expect(scene.bench.count(HelloRadio.sayName), 0, reason: 'opening the screen transmits nothing');
      });

      testWidgets('a tap sends one, to direct neighbours only, and says what was done and what the friend can do', (tester) async {
        final scene = await withHello(tester, NearbyHello(enabled: true));
        await tapTell(tester);
        expect(scene.bench.link.sent.where((f) => f[0] == HelloRadio.sayName), [
          [HelloRadio.sayName, 0],
        ]);
        expect(
          told(tester),
          'Done. Your radio has said your name to the radios close by. Ask your friend to do the same, so that your radio hears theirs.',
        );
        expect(tester.widget<Text>(find.byKey(const Key('told'))).style!.color, StafettColors.light.inkMuted);
      });

      testWidgets('a second tap sends one more: there is no waiting time', (tester) async {
        final scene = await withHello(tester, NearbyHello(enabled: true));
        await tapTell(tester);
        await tapTell(tester);
        expect(told(tester), startsWith('Done.'));
        expect(scene.bench.count(HelloRadio.sayName), 2);
      });

      testWidgets('a radio that refuses: the fault in the warning colour, and the next tap may try at once', (tester) async {
        final radio = HelloRadio()..refuseAdvert = true;
        await withHello(tester, NearbyHello(enabled: true), radio: radio);
        await tapTell(tester);
        expect(told(tester), 'The radio said no, so your name did not go out. If it says no every time, its software may need an update.');
        expect(tester.widget<Text>(find.byKey(const Key('told'))).style!.color, StafettColors.light.warning);
        radio.refuseAdvert = false;
        await tapTell(tester);
        expect(told(tester), startsWith('Done.'));
      });

      testWidgets('a radio that may have sent it: says so, in the warning colour', (tester) async {
        await withHello(tester, _ToldHello(HelloOutcome.unsure));
        await tapTell(tester);
        expect(told(tester), 'The radio did not answer. Your name may or may not have gone out. Check that the radio is connected.');
        expect(tester.widget<Text>(find.byKey(const Key('told'))).style!.color, StafettColors.light.warning);
      });

      testWidgets('an unforeseen error: the button works again and it does not say "Done"', (tester) async {
        await withHello(tester, _ToldHello(null));
        final button = find.byKey(const Key('tell-nearby'));
        expect(await tapWithErrors(tester, button), [isStateError]);
        expect(tester.widget<OutlinedButton>(button).enabled, isTrue);
        expect(told(tester), startsWith('The radio did not answer.'));
      });

      testWidgets('with nobody heard it stands under "People" all the same, above the groups', (tester) async {
        final radio = HelloRadio()..contacts = [];
        await withHello(tester, NearbyHello(enabled: true), radio: radio);
        final order = ['People', 'People show up here once your radio has heard theirs. That can take a while.', 'Tell people nearby I am here'];
        final tops = [for (final words in order) tester.getTopLeft(find.text(words)).dy];
        expect(tops, [...tops]..sort());
      });

      testWidgets('while the radio is not connected there is nothing to tap', (tester) async {
        final scene = await really(tester, () => Scene.open(radio: HelloRadio()));
        await really(tester, () async {
          scene.bench.link.drop(LinkFault.outOfRange);
          await scene.bench.settle();
        });
        await opened(tester, scene: scene, hello: NearbyHello(enabled: true));
        expect(find.byKey(const Key('people-how')), findsOneWidget);
        expect(find.byKey(const Key('tell-nearby')), findsNothing);
      });
    });

    testWidgets('no word on the screen says "channel"', (tester) async {
      await opened(tester, people: false);
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        expect((text.data ?? '').toLowerCase().contains('channel'), isFalse, reason: text.data);
      }
      expect(find.text('Group name'), findsOneWidget, reason: 'the field\'s hint');
    });

    testWidgets('joining by name says who lands in the group and who can read it', (tester) async {
      await opened(tester, people: false);
      final words = find.text(
        'Everyone who types the same name lands in the same group. Anyone who knows the name can read what is written there.',
      );
      expect(words, findsOneWidget);
      expect(tester.getTopLeft(words).dy, greaterThan(tester.getTopLeft(find.text('Join a group by name')).dy));
      expect(tester.getBottomLeft(words).dy, lessThan(tester.getTopLeft(find.byKey(const Key('channel-name'))).dy));
    });

    testWidgets('a person has their initials on their colour', (tester) async {
      await opened(tester);
      final picture = tester.widget<SenderPicture>(find.descendant(of: rowOf(tall), matching: find.byType(SenderPicture)));
      expect(picture.channel, isFalse);
      expect(picture.name, tall);
      expect(find.descendant(of: rowOf(tall), matching: find.text('TM')), findsOneWidget);
    });

    testWidgets('a name to pick is at least a thumb high', (tester) async {
      await opened(tester);
      expect(tester.getSize(rowOf(hill)).height, greaterThanOrEqualTo(Shape.touch));
      expect(tester.getSize(rowOf(hill)).width, 390);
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

    testWidgets('joining a group by name sets the hashtag channel on the radio and opens it', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final sets = <List<int>>[];
      final answer = scene.bench.link.onSend!;
      scene.bench.link.onSend = (f) {
        if (f[0] != cmdSetChannel) return answer(f);
        sets.add(f);
        scene.bench.radio.slots[f[1]] = channelFrame(f[1], utf8.decode(f.sublist(2, f.indexOf(0, 2))), secret: f.sublist(34, 50));
        return [ok];
      };
      await opened(tester, scene: scene, people: false);
      await tester.enterText(find.byKey(const Key('channel-name')), 'Fiske');
      await pressJoin(tester);
      expect(sets, hasLength(1));
      expect(sets.single.sublist(34), sha256.convert(utf8.encode('#fiske')).bytes.sublist(0, 16));
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('#fiske')), findsOneWidget);
      expect([for (final c in await scene.store.conversations()) c.title], contains('#fiske'));
    });

    testWidgets('a group joined by name goes to the other radio too, also when groups are not added by themselves', (tester) async {
      late Map<int, List<int>> slots;
      final store = _GatedStore();
      final scene = await really(tester, () async {
        final scene = await Scene.open(own: store);
        await scene.bench.app.setAutoAddChannels(false);
        slots = {0: channelFrame(0, 'Public', secret: publicSecret)};
        await holdAnother(scene, (meshRadio()..slots = slots).answer);
        return scene;
      });
      await opened(tester, scene: scene, people: false);
      await tester.enterText(find.byKey(const Key('channel-name')), 'Fiske');
      // Not the bench's settle: what the button started runs on the test's clock, and only moves with it.
      Future<void> turns() async {
        for (var i = 0; i < 6; i++) {
          await really(tester, pumpEventQueue);
          await tester.pump();
        }
      }

      store.gate = Completer<void>();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Join'));
      await turns();
      expect(slots, hasLength(1), reason: 'the phone does not keep it yet');
      store.gate!.complete();
      await turns();
      expect([for (final slot in slots.values) utf8.decode(slot, allowMalformed: true)], contains(contains('#fiske')));
    });

    testWidgets('a private group joined from a link has its key kept, once the phone keeps the group', (tester) async {
      final store = _GatedStore();
      final scene = await really(tester, () => Scene.open(own: store, autoGroups: false));
      await show(tester, scene.bench.app, people: false);
      final kept = (scene.bench.app.secrets as MemorySecrets).kept;
      final group = GroupLink.fromParts('Club', '000102030405060708090a0b0c0d0e0f')!;
      unawaited(showDialog<ChannelSlot>(
        context: tester.element(find.byType(ConversationsScreen)),
        builder: (_) => JoinGroupDialog(app: scene.bench.app, group: group),
      ));
      await tester.pumpAndSettle();
      Future<void> turns() async {
        for (var i = 0; i < 6; i++) {
          await really(tester, pumpEventQueue);
          await tester.pump();
        }
      }

      store.gate = Completer<void>();
      await tester.tap(find.widgetWithText(FilledButton, 'Join'));
      await turns();
      expect(kept, isEmpty, reason: 'the phone does not keep it yet');
      store.gate!.complete();
      await turns();
      expect(kept.values.single, group.link);
    });

    group('a private group', () {
      // An invented key: no real group's.
      const hexKey = '000102030405060708090a0b0c0d0e0f';
      final keyBytes = List<int>.generate(16, (i) => i);

      /// A radio that takes a new group, and the frames that set one.
      Future<(Scene, List<List<int>>)> taking(WidgetTester tester) async {
        final scene = await really(tester, () => Scene.open());
        final sets = <List<int>>[];
        final answer = scene.bench.link.onSend!;
        scene.bench.link.onSend = (f) {
          if (f[0] != cmdSetChannel) return answer(f);
          sets.add(f);
          scene.bench.radio.slots[f[1]] = channelFrame(f[1], utf8.decode(f.sublist(2, f.indexOf(0, 2))), secret: f.sublist(34, 50));
          return [ok];
        };
        await opened(tester, scene: scene, people: false);
        await tester.dragUntilVisible(find.byKey(const Key('private-join')), find.byType(ListView), const Offset(0, -200));
        await tester.pumpAndSettle();
        return (scene, sets);
      }

      Future<void> press(WidgetTester tester) async {
        await tester.ensureVisible(find.byKey(const Key('private-join')));
        await tester.tap(find.byKey(const Key('private-join')));
        for (var i = 0; i < 3; i++) {
          await really(tester, pumpEventQueue);
        }
        await tester.pumpAndSettle();
      }

      testWidgets('its name and key typed by hand set it on the radio with that key, and open it', (tester) async {
        final (scene, sets) = await taking(tester);
        await tester.enterText(find.byKey(const Key('private-name')), 'Family');
        await tester.enterText(find.byKey(const Key('private-key')), hexKey);
        await press(tester);
        expect(sets.single.sublist(34), keyBytes, reason: 'the key as typed, not one made from the name');
        expect(utf8.decode(sets.single.sublist(2, 8)), 'Family');
        expect(find.descendant(of: find.byType(AppBar), matching: find.text('Family')), findsOneWidget);
        expect([for (final c in await scene.store.conversations()) c.title], contains('Family'));
      });

      testWidgets('a pasted link is enough: the key field can stay empty', (tester) async {
        final (_, sets) = await taking(tester);
        await tester.enterText(find.byKey(const Key('private-name')), 'meshcore://channel/add?name=Cabin%20crew&secret=$hexKey');
        await press(tester);
        expect(sets.single.sublist(34), keyBytes);
        expect(find.descendant(of: find.byType(AppBar), matching: find.text('Cabin crew')), findsOneWidget);
      });

      testWidgets('what is no name and key is said, and nothing is sent', (tester) async {
        final (scene, sets) = await taking(tester);
        final sent = scene.bench.link.sent.length;
        await tester.enterText(find.byKey(const Key('private-name')), 'Family');
        await tester.enterText(find.byKey(const Key('private-key')), '1234');
        await press(tester);
        expect(find.text('That is not a name and a key. The key is 32 letters and digits (0 to 9 and a to f), and the name is at most 31 letters.'), findsOneWidget);
        expect(sets, isEmpty);
        expect(scene.bench.link.sent, hasLength(sent));
        expect(find.byType(NewChatScreen), findsOneWidget);
      });

      testWidgets('the part says what a private group is and that a scanned code opens here; people get no such part', (tester) async {
        await taking(tester);
        expect(tester.widget<Text>(find.byKey(const Key('private-what'))).data, contains('Only people who have the key can read it.'));
        expect(tester.widget<Text>(find.byKey(const Key('private-what'))).data, contains('phone\'s camera'));
        await tester.pumpWidget(const SizedBox());
        await opened(tester);
        expect(find.byKey(const Key('private-name')), findsNothing);
      });
    });

    testWidgets('a name that is no group name is said, and nothing is sent', (tester) async {
      final scene = await opened(tester, people: false);
      final sent = scene.bench.link.sent.length;
      await tester.enterText(find.byKey(const Key('channel-name')), 'two words');
      await pressJoin(tester);
      expect(find.text('That is not a group name. Use letters a to z, digits and hyphens, at most 30.'), findsOneWidget);
      expect(scene.bench.link.sent, hasLength(sent));
      expect(find.byType(NewChatScreen), findsOneWidget);
    });

    testWidgets('a radio with no empty slot: the fault says what happened and what has to be done', (tester) async {
      final radio = meshRadio();
      for (final i in [1, 3]) {
        radio.slots[i] = channelFrame(i, '#full$i', secret: List.filled(16, i));
      }
      final scene = await really(tester, () => Scene.open(radio: radio));
      await opened(tester, scene: scene, people: false);
      await tester.enterText(find.byKey(const Key('channel-name')), 'fiske');
      await pressJoin(tester);
      expect(find.text('The radio has no room for another group. One has to be removed before a new one fits.'), findsOneWidget);
    });

    testWidgets('a radio that refuses: the fault, and the button can be pressed again', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final answer = scene.bench.link.onSend!;
      scene.bench.link.onSend = (f) => f[0] == cmdSetChannel ? [[1, 4]] : answer(f);
      await opened(tester, scene: scene, people: false);
      await tester.enterText(find.byKey(const Key('channel-name')), 'fiske');
      await pressJoin(tester);
      expect(find.text('The radio did not answer. Check that it is connected, then try again.'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Join')).onPressed, isNotNull);
    });

    testWidgets('the fault of one try is gone at the next', (tester) async {
      final scene = await really(tester, () => Scene.open());
      final answer = scene.bench.link.onSend!;
      scene.bench.link.onSend = (f) => f[0] == cmdSetChannel ? [[1, 4]] : answer(f);
      await opened(tester, scene: scene, people: false);
      await tester.enterText(find.byKey(const Key('channel-name')), '??');
      await pressJoin(tester);
      expect(find.textContaining('That is not a group name'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('channel-name')), 'fiske');
      await pressJoin(tester);
      expect(find.textContaining('That is not a group name'), findsNothing);
      expect(find.textContaining('The radio did not answer'), findsOneWidget);
    });

    testWidgets('with nobody heard, "People" still leads: the sentence on how people appear stands where they will', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts = [contactFrame(seed: 120, name: mast, type: 2)]));
      await opened(tester, scene: scene);
      final order = ['People', 'People show up here once your radio has heard theirs. That can take a while.'];
      final tops = [for (final words in order) tester.getTopLeft(find.text(words)).dy];
      expect(tops, [...tops]..sort());
      expect(find.text('People'), findsOneWidget, reason: 'once, at the top');
    });

    testWidgets('the parts stand in one order whether there are people or not', (tester) async {
      final tops = <bool, List<double>>{};
      for (final withPeople in [true, false]) {
        final scene = await really(tester, () => Scene.open(radio: withPeople ? meshRadio() : (meshRadio()..contacts = [])));
        await opened(tester, scene: scene);
        tops[withPeople] = [for (final words in ['People']) tester.getTopLeft(find.text(words)).dy];
        expect(tops[withPeople], [...tops[withPeople]!]..sort(), reason: 'people: $withPeople');
        await tester.pumpWidget(const SizedBox());
      }
      expect(tops[true]!.first, tops[false]!.first, reason: '"People" does not move');
    });

    testWidgets('with no radio connected and nothing known, one sentence and no field', (tester) async {
      final scene = await really(tester, () => Scene.open(connect: false));
      await opened(tester, scene: scene);
      expect(find.text('The radio is not connected. People and groups show here when it is.'), findsOneWidget);
      expect(find.byKey(const Key('channel-name')), findsNothing);
      expect(find.text('Groups'), findsNothing);
      expect(find.text('Join a group by name'), findsNothing);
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

    testWidgets('more people than one screen holds: a search field at the top, which narrows them by any part of the name', (tester) async {
      final radio = meshRadio()
        ..contacts = [for (var i = 0; i < 11; i++) contactFrame(seed: 10 + 20 * i, name: i == 4 ? 'SE-XXX-Lake-9C0D' : 'SE-XXX-Node-$i')];
      final scene = await really(tester, () => Scene.open(radio: radio));
      await opened(tester, scene: scene);
      expect(find.byKey(const Key('search')), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const Key('search'))).dy, lessThan(tester.getTopLeft(find.text('People')).dy));
      await tester.enterText(find.byKey(const Key('search')), 'lake');
      await tester.pump();
      expect(find.text('SE-XXX-Lake-9C0D'), findsOneWidget);
      expect(find.textContaining('SE-XXX-Node'), findsNothing);
      await tester.enterText(find.byKey(const Key('search')), 'VAND');
      await tester.pump();
      expect(find.text('#vandring'), findsNothing, reason: 'a group is opened from the groups tab');
      expect(find.text('People'), findsNothing, reason: 'a part with no match has no heading');
      expect(find.textContaining('SE-XXX-'), findsNothing);
      await tester.enterText(find.byKey(const Key('search')), 'zzz');
      await tester.pump();
      expect(find.text('No person or group by that name.'), findsOneWidget);
      expect(find.byKey(const Key('people-how')), findsNothing, reason: 'not while a search narrows the list');
      await tester.enterText(find.byKey(const Key('search')), ' ');
      await tester.pump();
      expect(find.text('SE-XXX-Node-0'), findsOneWidget);
    });

    testWidgets('a few people need no search field', (tester) async {
      final radio = meshRadio()..contacts = [for (var i = 0; i < 8; i++) contactFrame(seed: 10 + 20 * i, name: 'SE-XXX-Node-$i')];
      final scene = await really(tester, () => Scene.open(radio: radio));
      await opened(tester, scene: scene);
      expect(find.byKey(const Key('search')), findsNothing);
      expect(find.byKey(const Key('people-how')), findsOneWidget, reason: 'the friend may still be missing');
    });
  });

  group('"Auto-add channels" (NEWCOMER-APP-40, NEWCOMER-APP-47)', () {
    Future<Scene> withPublic(WidgetTester tester, {bool autoGroups = true}) async {
      final scene = await really(tester, () => Scene.open(autoGroups: autoGroups));
      await really(tester, () => scene.heardOnChannel(publicSlot, '$mast: Anyone on?'));
      await show(tester, scene.bench.app, people: false);
      return scene;
    }

    Future<void> switchTo(WidgetTester tester, Scene scene, bool on) async {
      await really(tester, () async {
        await scene.bench.app.setAutoAddChannels(on);
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
    }

    testWidgets('on, as at first: every channel on the radio is listed, a channel added later too', (tester) async {
      final scene = await withPublic(tester);
      expect(scene.bench.app.autoAddChannels, isTrue);
      expect(rowOf('Public'), findsOneWidget);
      expect(rowOf('#vandring'), findsOneWidget);
      await really(tester, () async {
        scene.bench.radio.slots = {...scene.bench.radio.slots, 3: channelFrame(3, '#fiske', secret: List.filled(16, 7))};
        await scene.bench.app.channels.read();
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
      expect(rowOf('#fiske'), findsOneWidget);
    });

    testWidgets('off: only the groups used are listed, and switching it off takes none away', (tester) async {
      final off = await withPublic(tester, autoGroups: false);
      expect(off.bench.app.autoAddChannels, isFalse);
      expect(rowOf('Public'), findsOneWidget);
      expect(find.text('#vandring'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final scene = await withPublic(tester);
      await switchTo(tester, scene, false);
      expect(rowOf('#vandring'), findsOneWidget);
      expect(await really(tester, () => scene.store.setting(AppState.autoChannelsKey)), 'off', reason: 'kept across restarts');
    });
  });

  group("Groups follows the connected radio (NEWCOMER-APP-44)", () {
    /// Another radio on the link: the same one with [slots].
    Future<void> switchTo(WidgetTester tester, Scene scene, Map<int, List<int>> slots) async {
      await really(tester, () async {
        scene.bench.link.drop();
        await scene.bench.settle();
        scene.bench.radio.slots = slots;
        await scene.bench.link.open();
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
    }

    testWidgets("another radio's groups go from the list, and come back with their messages with that radio", (tester) async {
      final scene = await really(tester, () => Scene.open());
      await really(tester, () async {
        await scene.heardOnChannel(publicSlot, '$mast: Anyone on?');
        await scene.heardOnChannel(trailSlot, '$hill: Trail is clear', time: 1700000400);
      });
      await show(tester, scene.bench.app, people: false);
      expect(rowOf('Public'), findsOneWidget);
      expect(rowOf('#vandring'), findsOneWidget);
      final first = scene.bench.radio.slots;
      await switchTo(tester, scene, {0: channelFrame(0, 'Public', secret: publicSecret)});
      expect(rowOf('Public'), findsOneWidget);
      expect(find.text('#vandring'), findsNothing);
      await switchTo(tester, scene, first);
      expect(rowOf('#vandring'), findsOneWidget);
      expect(find.textContaining('Trail is clear', findRichText: true), findsOneWidget);
    });
  });

  group('groups that do not fit on the radio (NEWCOMER-APP-55)', () {
    List<int> hashtag(int index, String name) => channelFrame(index, name, secret: sha256.convert(utf8.encode(name)).bytes.sublist(0, 16));
    ConversationId idOf(String name) => ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(hashtag(1, name))));

    /// A radio whose four places are taken, and a phone that keeps #test and #fika.
    Future<Scene> full(WidgetTester tester) => really(tester, () async {
      final radio = meshRadio()
        ..slots = {
          0: channelFrame(0, 'Public', secret: publicSecret),
          1: hashtag(1, '#a'),
          2: channelFrame(2, '#vandring', secret: trailSecret),
          3: hashtag(3, '#b'),
        };
      final scene = await Scene.open(connect: false, radio: radio);
      await scene.store.keepConversation(idOf('#test'), title: '#test');
      await scene.store.keepConversation(idOf('#fika'), title: '#fika');
      await scene.bench.app.connect();
      await scene.bench.settle();
      return scene;
    });

    testWidgets('the band names them, and "Choose" offers to archive each', (tester) async {
      final scene = await full(tester);
      await show(tester, scene.bench.app, people: false);
      final names = scene.bench.app.groupsWithoutRoom;
      expect(names, unorderedEquals(['#test', '#fika']));
      expect(tester.widget<Text>(find.byKey(const Key('no-room'))).data, 'No room on your radio for ${names.join(', ')}.');
      expect(rowOf('#test'), findsOneWidget, reason: 'the phone still lists it');
      await tester.tap(find.byKey(const Key('no-room-choose')));
      await tester.pumpAndSettle();
      expect(find.text('Groups that did not fit'), findsOneWidget);
      await really(tester, () async {
        await tester.tap(find.byKey(const Key('no-room-archive-#test')));
        await pumpEventQueue();
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
      expect((await really(tester, () => scene.store.conversation(idOf('#test'))))!.archived, isTrue);
      expect(find.byKey(const Key('no-room-archive-#test')), findsNothing);
      expect(find.byKey(const Key('no-room-archive-#fika')), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('no-room'))).data, 'No room on your radio for #fika.');
      await really(tester, () async {
        await scene.store.setArchived(idOf('#fika'), archived: true);
        await scene.bench.app.copyGroups();
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('no-room')), findsNothing);
    });

    testWidgets('the band names the radio when it is not the one in use', (tester) async {
      final scene = await really(tester, () async {
        final scene = await Scene.open(radio: meshRadio()..slots = {0: hashtag(0, '#fika')});
        await holdAnother(scene, (meshRadio()..slots = {for (var at = 0; at < 4; at++) at: channelFrame(at, '#hidden-$at', secret: List.filled(16, at + 1))}).answer);
        await scene.bench.settle();
        return scene;
      });
      await show(tester, scene.bench.app, people: false);
      expect(tester.widget<Text>(find.byKey(const Key('no-room'))).data, 'No room on Spare for #fika.');
    });

    testWidgets('a hidden band comes back when it is about another radio', (tester) async {
      final scene = await full(tester);
      await show(tester, scene.bench.app, people: false);
      await tester.tap(find.byKey(const Key('band-hide')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('no-room')), findsNothing);
      await really(tester, () async {
        await holdAnother(scene, (meshRadio()..slots = {for (var at = 0; at < 4; at++) at: channelFrame(at, '#hidden-$at', secret: List.filled(16, at + 1))}).answer);
        scene.bench.radio.slots = {0: channelFrame(0, 'Public', secret: publicSecret), 1: hashtag(1, '#fika')};
        await scene.store.setArchived(idOf('#test'), archived: true);
        for (final name in ['#a', '#b']) {
          await scene.store.setArchived(idOf(name), archived: true);
        }
        scene.bench.link.drop();
        await scene.bench.link.open();
        await scene.bench.settle();
        await scene.bench.pass(const Duration(seconds: 11));
      });
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('no-room'))).data, startsWith('No room on Spare for '));
    });

    testWidgets('the band can be hidden', (tester) async {
      final scene = await full(tester);
      await show(tester, scene.bench.app, people: false);
      await tester.tap(find.byKey(const Key('band-hide')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('no-room')), findsNothing);
      // All fit once both are archived; a group that does not fit later is said again.
      await really(tester, () async {
        await scene.store.setArchived(idOf('#test'), archived: true);
        await scene.store.setArchived(idOf('#fika'), archived: true);
        await scene.bench.app.copyGroups();
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
      await really(tester, () async {
        await scene.store.setArchived(idOf('#fika'), archived: false);
        await scene.bench.app.copyGroups();
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('no-room'))).data, 'No room on your radio for #fika.');
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how the band and its sheet look, ${mode.name}', (tester) async {
        final scene = await full(tester);
        await show(tester, scene.bench.app, people: false, mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_no_room_${mode.name}.png'));
        await tester.tap(find.byKey(const Key('no-room-choose')));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/no_room_sheet_${mode.name}.png'));
      });
    }
  });

  group('People: the favourites and All (NEWCOMER-APP-49)', () {
    /// The mesh radio with Karin a favourite on it.
    withFavourite() => meshRadio()
      ..contacts = [
        contactFrame(seed: 80, name: tall),
        contactFrame(seed: 1, name: hill, flags: 0x01),
        contactFrame(seed: 120, name: mast, type: 2),
        contactFrame(seed: 40, name: lake),
      ];

    Future<Scene> withLake(WidgetTester tester, {bool favourite = false}) async {
      final scene = await really(tester, () => Scene.open(radio: favourite ? withFavourite() : null));
      await really(tester, () => scene.heardFrom(lakeContact, 'Back at the cabin now'));
      await show(tester, scene.bench.app);
      return scene;
    }

    void chosen(WidgetTester tester, String key, bool yes) =>
        expect(tester.getSemantics(find.byKey(Key(key))), isSemantics(isSelected: yes, isButton: true), reason: key);

    List<String> titles(WidgetTester tester) => [
      for (final row in tester.widgetList<Text>(find.descendant(of: find.byKey(const PageStorageKey('people')), matching: find.byType(Text))))
        if ([hill, lake, tall, mast, 'Vännen'].contains(row.data)) row.data!,
    ];

    testWidgets('at the largest text a name beside its time goes on under itself, and is not cut', (tester) async {
      const long = 'SE-JKG-Storängen-5B6C';
      final scene = await really(tester, Scene.open);
      await really(tester, () => scene.heardFrom(person(41, long), 'Back at the cabin now'));
      await show(tester, scene.bench.app, textScale: 2);
      final name = find.descendant(of: find.byKey(const PageStorageKey('people')), matching: find.text(long));
      expect(tester.renderObject<RenderParagraph>(name).didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    });

    for (final textScale in [1.0, 2.0]) {
      testWidgets('the longest name a radio keeps, text $textScale: whole at the largest, with the time under it', (tester) async {
        const longest = 'SE-JKG-Almserum-MobilRp-Norra-7'; // 31 characters
        final scene = await really(tester, Scene.open);
        await really(tester, () => scene.heardFrom(person(41, longest), 'Back at the cabin now'));
        await show(tester, scene.bench.app, textScale: textScale);
        Finder inList(Finder of) => find.descendant(of: find.byKey(const PageStorageKey('people')), matching: of);
        final row = find.ancestor(of: inList(find.text(longest)), matching: find.byType(InkWell)).first;
        final texts = find.descendant(of: row, matching: find.byType(Text));
        final times = [for (final t in tester.widgetList<Text>(texts)) t.data].where((t) => RegExp(r'^\d\d:\d\d$').hasMatch(t ?? ''));
        expect(times, hasLength(1), reason: 'the time stands there once');
        final name = tester.getRect(inList(find.text(longest)));
        final time = tester.getRect(find.descendant(of: row, matching: find.text(times.single!)));
        final cut = tester.renderObject<RenderParagraph>(inList(find.text(longest))).didExceedMaxLines;
        if (textScale == 2) {
          expect(cut, isFalse);
          expect(time.top, greaterThanOrEqualTo(name.bottom));
          expect(time.left, name.left);
        } else {
          expect(time.left, greaterThan(name.right), reason: 'beside the name, as before');
          expect(name.height, lessThan(30), reason: 'one line');
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('with no favourite it opens on All: the chats with people, then everyone else the radio knows by name, no repeater, and no plus', (tester) async {
      final scene = await withLake(tester);
      chosen(tester, 'people-all', true);
      chosen(tester, 'people-favourites', false);
      expect(find.descendant(of: find.byKey(const Key('people-all')), matching: find.text('All')), findsOneWidget);
      expect(find.bySemanticsLabel('Favourites'), findsOneWidget, reason: 'the star half, for a screen reader');
      expect(titles(tester), [lake, hill, tall]);
      expect(find.text(mast), findsNothing, reason: 'a repeater is in the Repeaters tab');
      expect(newChatButton, findsNothing, reason: 'People has no plus');
      final kept = [for (final c in await really(tester, () => scene.store.conversations())) c.title];
      expect(kept, isNot(contains(hill)), reason: 'listing a person keeps no chat for them');
      await really(tester, () async {
        scene.bench.link.fromRadio(contactFrame(code: 0x8A, seed: 6, name: 'Vännen'));
        await scene.bench.settle();
      });
      await tester.pumpAndSettle();
      expect(titles(tester), [lake, hill, tall, 'Vännen'], reason: 'a person heard later is listed at once');
    });

    testWidgets('a chat with a repeater is not among the people', (tester) async {
      final scene = await really(tester, () => Scene.open());
      await really(tester, () => scene.heardFrom(Contact.parse(Uint8List.fromList(contactFrame(seed: 120, name: mast, type: 2))), 'Status ok'));
      await show(tester, scene.bench.app);
      expect(rowOf(hill), findsOneWidget);
      expect(find.text(mast), findsNothing);
    });

    List<Uint8List> hellos(Scene scene) => [for (final f in scene.bench.link.sent) if (f[0] == HelloRadio.sayName) f];

    Future<void> tapAndSettle(WidgetTester tester, Finder target) async {
      await tester.tap(target);
      for (var i = 0; i < 3; i++) {
        await really(tester, pumpEventQueue);
      }
      await tester.pumpAndSettle();
    }

    testWidgets('"Tell people nearby I am here" is in the three dots on People: a tap sends one with no hop and says so; not on Groups', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: HelloRadio()));
      await show(tester, scene.bench.app, hello: NearbyHello(enabled: true));
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      expect(hellos(scene), isEmpty, reason: 'nothing is sent before a tap');
      await tapAndSettle(tester, find.byKey(const Key('menu-tell-nearby')));
      expect(hellos(scene).map((f) => f.toList()), [
        [HelloRadio.sayName, 0],
      ]);
      expect(tester.widget<Text>(find.byKey(const Key('told'))).data, startsWith('Done. Your radio has said your name'));
      await showGroups(tester);
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('menu-tell-nearby')), findsNothing);
    });

    testWidgets('an unforeseen error on People leaves the button working: the next tap asks again', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: HelloRadio()..contacts = []));
      final hello = _ToldHello(null);
      await show(tester, scene.bench.app, hello: hello);
      final button = find.byKey(const Key('tell-nearby'));
      expect(await tapWithErrors(tester, button), [isStateError]);
      hello.told = HelloOutcome.sent;
      await tapAndSettle(tester, button);
      expect(tester.widget<Text>(find.byKey(const Key('told'))).data, startsWith('Done.'));
    });

    testWidgets('entries of the menu whose words take two lines stand apart; with one line an entry is as tall as a finger needs', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: HelloRadio()));
      for (final (scale, apart) in [(2.0, 2 * Space.s), (1.0, 2 * Space.s)]) {
        await show(tester, scene.bench.app, hello: NearbyHello(enabled: true), onOpenRadio: () {}, textScale: scale);
        await tester.tap(find.byKey(const Key('menu')));
        await tester.pumpAndSettle();
        final tell = tester.getRect(find.text('Tell people nearby I am here'));
        final ticks = tester.getRect(find.text('What the ticks mean'));
        expect(ticks.top - tell.bottom, greaterThanOrEqualTo(apart), reason: 'at $scale');
        if (scale == 1) expect(tester.getSize(find.byKey(const Key('menu-tell-nearby'))).height, Shape.touch);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('"Tell people nearby I am here" is the action of People with nobody known, and each tap sends one', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: HelloRadio()..contacts = []));
      await show(tester, scene.bench.app, hello: NearbyHello(enabled: true));
      expect(find.widgetWithText(OutlinedButton, 'Tell people nearby I am here'), findsOneWidget);
      await tapAndSettle(tester, find.byKey(const Key('tell-nearby')));
      expect(hellos(scene), hasLength(1));
      await tapAndSettle(tester, find.byKey(const Key('tell-nearby')));
      expect(hellos(scene), hasLength(2));
      expect(tester.widget<Text>(find.byKey(const Key('told'))).data, startsWith('Done.'));
    });

    testWidgets('"Tell people nearby I am here" switched off, or no radio connected: neither place offers it', (tester) async {
      for (final (on, connect) in [(false, true), (true, false)]) {
        final scene = await really(tester, () => Scene.open(radio: HelloRadio()..contacts = [], connect: connect));
        await show(tester, scene.bench.app, hello: NearbyHello(enabled: on));
        expect(find.byKey(const Key('tell-nearby')), findsNothing, reason: 'on $on, connected $connect');
        await tester.tap(find.byKey(const Key('menu')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('menu-tell-nearby')), findsNothing, reason: 'on $on, connected $connect');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('Groups keeps its plus', (tester) async {
      await withLake(tester);
      await showGroups(tester);
      expect(newChatButton, findsOneWidget);
    });

    testWidgets('with a favourite on the radio it opens on the star and lists the favourites only; All brings everyone back and is kept', (tester) async {
      final scene = await withLake(tester, favourite: true);
      chosen(tester, 'people-favourites', true);
      expect(rowOf(hill), findsOneWidget);
      expect(find.text(lake), findsNothing, reason: 'a chat with someone who is no favourite is under All');
      expect(find.text(tall), findsNothing);
      await tester.tap(find.byKey(const Key('people-all')));
      await tester.pumpAndSettle();
      chosen(tester, 'people-all', true);
      expect(titles(tester), [lake, hill, tall]);
      expect(await really(tester, () => scene.store.setting(AppState.peopleViewKey)), 'all');
      expect(scene.bench.app.showsFavourites, isFalse, reason: 'the choice wins over the favourite');
    });

    testWidgets('the star with no favourite says how to make one, and that choice is kept', (tester) async {
      final scene = await withLake(tester);
      await tester.tap(find.byKey(const Key('people-favourites')));
      await tester.pumpAndSettle();
      chosen(tester, 'people-favourites', true);
      expect(find.text("No favourites yet.\nTap the star by a person's name on their page."), findsOneWidget);
      expect(find.text(lake), findsNothing);
      expect(await really(tester, () => scene.store.setting(AppState.peopleViewKey)), 'favourites');
    });

    testWidgets('a tap on a person with no chat opens a chat with them and keeps it; a long press opens their page', (tester) async {
      final scene = await withLake(tester);
      await tester.longPress(rowOf(hill));
      await tester.pumpAndSettle();
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(find.byKey(const Key('row-mute')), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(rowOf(hill));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      final kept = [for (final c in await really(tester, () => scene.store.conversations())) c.title];
      expect(kept, contains(hill));
    });

    testWidgets('a long press on a person with a chat still offers "Mute" and "Delete chat"', (tester) async {
      await withLake(tester);
      await tester.longPress(rowOf(lake));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('row-mute')), findsOneWidget);
    });

    testWidgets('with no chat at all, the search is there and finds a person with no chat', (tester) async {
      final scene = await really(tester, () => Scene.open(autoGroups: false));
      await show(tester, scene.bench.app);
      await tester.tap(find.byKey(const Key('search')));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'kar');
      await tester.pumpAndSettle();
      expect(rowOf(hill), findsOneWidget);
      expect(find.text(tall), findsNothing);
    });

    testWidgets('a radio that knows nobody and no chat: what to wait for, and no switch', (tester) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts = []));
      await show(tester, scene.bench.app);
      expect(find.text('No people yet.'), findsOneWidget);
      expect(find.byKey(const Key('people-how')), findsOneWidget);
      expect(find.byKey(const Key('people-all')), findsNothing);
    });
  });

  group('how the screens look', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      // The welcome (no radio and no chat) is drawn by the first run's tests: firstrun_welcome.
      testWidgets('chats and no radio chosen, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open(connect: false));
        await scene.fiveConversations();
        await show(tester, scene.bench.app, hasRadio: false, onPairRadio: () {}, onOpenRadio: () {}, mode: mode);
        expect(statusLine(tester), 'No radio connected');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_chats_no_radio_${mode.name}.png'));
      });

      testWidgets('chats and the radio out of reach, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.fiveConversations();
        await show(tester, scene.bench.app, onPairRadio: () {}, onOpenRadio: () {}, mode: mode);
        await really(tester, () async {
          scene.bench.link.drop(LinkFault.outOfRange);
          await scene.bench.settle();
        });
        expect(statusLine(tester), 'Radio out of reach');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_chats_radio_away_${mode.name}.png'));
      });

      testWidgets('what the ticks mean, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await show(tester, scene.bench.app, onOpenRadio: () {}, mode: mode);
        await tester.tap(find.byKey(const Key('menu')));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/menu_${mode.name}.png'));
        await tester.tap(find.text('What the ticks mean'));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/ticks_${mode.name}.png'));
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
        expect(statusLine(tester), 'Connected · 3 relays nearby');
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_five_${mode.name}.png'));
        await showGroups(tester);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_five_groups_${mode.name}.png'));
        await tester.tap(newChatButton);
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/new_group_${mode.name}.png'));
      });

      testWidgets('People on the star, with one favourite, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.fiveConversations();
        await really(tester, () => scene.bench.app.setFavourite(ConversationId.contact(hillContact), on: true));
        await show(tester, scene.bench.app, onOpenRadio: () {}, mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_favourites_${mode.name}.png'));
      });

      testWidgets('People with nobody known, and its three dots, with "Tell people nearby I am here", ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open(radio: HelloRadio()..contacts = []));
        await show(tester, scene.bench.app, hello: NearbyHello(enabled: true), mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_people_empty_tell_${mode.name}.png'));
        await tester.tap(find.byKey(const Key('menu')));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/menu_people_tell_${mode.name}.png'));
      });

      testWidgets('a long press on a row: "Mute" and "Delete chat", ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.fiveConversations();
        await show(tester, scene.bench.app, onOpenRadio: () {}, mode: mode);
        await tester.longPress(rowOf('Karin'));
        await tester.pumpAndSettle();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_row_sheet_${mode.name}.png'));
      });

      testWidgets('the list with twelve conversations, a long name and a long message, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.twelveConversations();
        // Two muted chats, one of them with unread messages: the mark is in the picture.
        await scene.store.setMuted(ConversationId.channel(trailSlot), muted: true);
        await scene.store.setMuted(ConversationId.contact(person(220, longName)), muted: true);
        // Chats with delivered messages under "Waiting to hear other radios" would not go together.
        await really(tester, () async {
          for (final repeater in [0x4c, 0x5a]) {
            await scene.bench.hear(heardFrame(path: [repeater], payload: [1, 2]));
          }
        });
        await show(tester, scene.bench.app, onOpenRadio: () {}, mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_twelve_${mode.name}.png'));
      });

      testWidgets('the search in the list, with what was typed, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open());
        await scene.twelveConversations();
        await really(tester, () async {
          for (final repeater in [0x4c, 0x5a]) {
            await scene.bench.hear(heardFrame(path: [repeater], payload: [1, 2]));
          }
        });
        await show(tester, scene.bench.app, onOpenRadio: () {}, mode: mode);
        await tester.tap(find.byKey(const Key('search')));
        await tester.pump();
        await tester.enterText(find.byKey(const Key('chat-search')), 'an');
        await tester.pump();
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/list_search_${mode.name}.png'));
      });

      // As a release build shows it: with the words that make the radio say its name. The radio
      // here is a fake; nothing is sent anywhere.
      testWidgets('new chat, and after "Tell people nearby I am here", ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open(radio: HelloRadio()));
        final hello = NearbyHello(enabled: true);
        await show(tester, scene.bench.app, hello: hello, mode: mode);
        await openPeoplePicker(tester, scene.bench.app, hello);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/new_chat_${mode.name}.png'));
        await tester.tap(find.byKey(const Key('tell-nearby')));
        for (var i = 0; i < 3; i++) {
          await really(tester, pumpEventQueue);
        }
        await tester.pump(const Duration(milliseconds: 300));
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/new_chat_told_${mode.name}.png'));
      });

      testWidgets('new chat with nobody heard yet, ${mode.name}', (tester) async {
        final scene = await really(tester, () => Scene.open(radio: HelloRadio()..contacts = []));
        final hello = NearbyHello(enabled: true);
        await show(tester, scene.bench.app, hello: hello, mode: mode);
        await openPeoplePicker(tester, scene.bench.app, hello);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/new_chat_nobody_${mode.name}.png'));
      });
    }
  });
}

/// A store that waits for [gate] before it keeps a chat, when that is set.
class _GatedStore extends MemoryChatStore {
  Completer<void>? gate;

  @override
  Future<void> keepConversation(ConversationId id, {required String title}) async {
    await gate?.future;
    return super.keepConversation(id, title: title);
  }
}
