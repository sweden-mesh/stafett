import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/group_links.dart';
import 'package:stafett/src/background/background.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/ui/screens/chat_screen.dart';
import 'package:stafett/src/ui/screens/conversations_screen.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';
import 'package:stafett/src/ui/screens/my_radio_screen.dart';
import 'package:stafett/src/ui/screens/person_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/strings.dart';

import '../background/support.dart';
import '../radio/support.dart';
import 'first_run_support.dart';
import 'support.dart';

const kept = KeptRadio(RadioKind.bluetooth, boxId, name: boxName);

/// The app with a remembered Bluetooth radio, and its background on fakes.
class Phone {
  Phone(this.rig, this.notifier, this.lifecycle, this.background);

  final Rig rig;
  final FakeNotifier notifier;
  final FakeLifecycle lifecycle;
  final Background background;

  ConversationId get lakeId => ConversationId.contact(lakeContact);
  ConversationId get hillId => ConversationId.contact(hillContact);

  /// A direct message comes in from the radio's contact with [seed].
  Future<void> receive(WidgetTester tester, {required int seed, required String text, int time = 1700000200}) async {
    var arrived = false;
    final arrivals = rig.app.arrivals.listen((_) => arrived = true);
    rig.radio.rest.waiting.add(directFrame(seed: seed, text: text, time: time));
    rig.box.notify([0x83]);
    for (var round = 0; round < 10 && !arrived; round++) {
      await settle(tester);
    }
    arrivals.cancel();
    expect(arrived, isTrue, reason: 'the message was stored');
    await tester.runAsync(() => background.messages.settled);
    await settle(tester);
  }

  Future<int> unread(WidgetTester tester, ConversationId id) async =>
      (await tester.runAsync(() => rig.store.conversation(id)))?.unread ?? 0;
}

Future<Phone> openPhone(WidgetTester tester, {ThemeMode mode = ThemeMode.light, bool notifications = true, GroupLinks? links}) async {
  final lifecycle = FakeLifecycle();
  final rig = (await tester.runAsync(() => Rig.open(kept: kept, lifecycle: lifecycle)))!;
  rig.permissions.notifications = notifications;
  rig.radio.rest.contacts = [contactFrame(seed: 1, name: hill), contactFrame(seed: 40, name: lake)];
  final notifier = FakeNotifier();
  final background = (await tester.runAsync(() => Background.start(rig.app, rig.link, notifier, newTimer: rig.timers.call)))!;
  await showShell(tester, rig, mode: mode, background: background, links: links);
  return Phone(rig, notifier, lifecycle, background);
}

Future<void> openMyRadio(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('status-line')));
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
}

/// A row of the top page of Settings is tapped: `radio`, `app` or `advanced`, and its page slid in.
Future<void> openSettingsPage(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(Key('settings-$name')));
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
}

/// The switch as it is drawn: the knob at the right on a filled track, or at the left.
bool isOn(WidgetTester tester) {
  final on = find.byKey(const Key('service-on')).evaluate().length;
  final off = find.byKey(const Key('service-off')).evaluate().length;
  expect(on + off, 1, reason: 'one switch, in one state');
  return on == 1;
}

String text(WidgetTester tester, String key) {
  final keyed = find.byKey(Key(key));
  final words = tester.widget(keyed) is Text ? keyed : find.descendant(of: keyed, matching: find.byType(Text));
  return tester.widget<Text>(words).data!;
}

/// The screen change after a push or a pop.
Future<void> changed(WidgetTester tester) async {
  await settle(tester);
  await tester.pump(const Duration(seconds: 1));
  await settle(tester);
}

void main() {
  setUpAll(loadFonts);

  group('the switch on Settings, Radio', () {
    testWidgets('is on from the start, and says what that means and what off would', (tester) async {
      final phone = await openPhone(tester);
      await openMyRadio(tester);
      await openSettingsPage(tester, 'radio');
      expect(find.text('Keep connected in the background'), findsOneWidget);
      expect(isOn(tester), isTrue);
      expect(
        text(tester, 'service-what'),
        'Messages come in while the screen is off, and the phone shows one quiet notification for it.',
      );
      expect(phone.notifier.service!.title, 'Connected to your radio.');
      expect(
        phone.notifier.service!.text,
        'Disconnect to use it in another app.',
        reason: 'one short line, and under it how to hand the radio over: another app cannot find it while connected',
      );
      expect(find.byKey(const Key('notifications-refused')), findsNothing);
    });

    testWidgets('a tap turns it off: the service stops, and the sentence says what off means', (tester) async {
      final phone = await openPhone(tester);
      await openMyRadio(tester);
      await openSettingsPage(tester, 'radio');
      await tester.tap(find.byKey(const Key('service-switch')));
      await settle(tester);
      expect(isOn(tester), isFalse);
      expect(text(tester, 'service-what'), 'Messages come in only while Stafett is open.');
      expect(phone.notifier.service, isNull);
      expect(phone.background.service.on, isFalse);
      await tester.tap(find.byKey(const Key('service-switch')));
      await settle(tester);
      expect(isOn(tester), isTrue);
      expect(phone.notifier.service, isNotNull);
    });

    testWidgets('it is a row of at least 56, said as a switch to a screen reader', (tester) async {
      await openPhone(tester);
      await openMyRadio(tester);
      await openSettingsPage(tester, 'radio');
      final handle = tester.ensureSemantics();
      expect(tester.getSize(find.byKey(const Key('service-switch'))).height, greaterThanOrEqualTo(56));
      expect(
        tester.getSemantics(find.byKey(const Key('service-switch'))),
        isSemantics(hasToggledState: true, isToggled: true, hasTapAction: true),
      );
      handle.dispose();
    });

    testWidgets('it is there while the radio is away too', (tester) async {
      final lifecycle = FakeLifecycle();
      final rig = (await tester.runAsync(() => Rig.open(kept: kept, lifecycle: lifecycle)))!;
      rig.box.connectError = const BleFailure(BleFailureKind.timeout);
      final notifier = FakeNotifier();
      final background = (await tester.runAsync(() => Background.start(rig.app, rig.link, notifier, newTimer: rig.timers.call)))!;
      await showShell(tester, rig, background: background);
      await openMyRadio(tester);
      await openSettingsPage(tester, 'radio');
      expect(isOn(tester), isTrue);
      expect(notifier.service!.title, 'Radio out of reach. Trying again.');
    });

    testWidgets('without a service there is no switch', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await showShell(tester, rig);
      await openMyRadio(tester);
      expect(find.byType(MyRadioScreen), findsOneWidget);
      await openSettingsPage(tester, 'radio');
      expect(find.byKey(const Key('page-radio')), findsOneWidget);
      expect(find.byKey(const Key('service-switch')), findsNothing);
    });

    testWidgets('"Forget this radio" stops the service', (tester) async {
      final phone = await openPhone(tester);
      await openMyRadio(tester);
      await openSettingsPage(tester, 'radio');
      await press(tester, 'Use another radio');
      await press(tester, 'Forget this radio');
      await changed(tester);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(phone.notifier.service, isNull);
      expect(phone.notifier.calls.last, 'service stopped');
    });
  });

  group('notifications that were refused', () {
    testWidgets('one sentence says what that costs, and "Open settings" opens the phone\'s settings', (tester) async {
      final phone = await openPhone(tester, notifications: false);
      await openMyRadio(tester);
      await openSettingsPage(tester, 'app');
      expect(text(tester, 'notifications-refused'), 'Notifications are off, so you see a new message only when you open Stafett.');
      await press(tester, 'Open settings');
      expect(phone.rig.permissions.calls, ['openAppSettings']);
      await tester.pageBack();
      await changed(tester);
      await openSettingsPage(tester, 'radio');
      expect(isOn(tester), isTrue, reason: 'the app works without them');
    });

    testWidgets('while they are allowed, the App page says so, with the button to the phone\'s settings (NEWCOMER-APP-60)', (tester) async {
      final phone = await openPhone(tester);
      await openMyRadio(tester);
      expect(find.textContaining('otification'), findsNothing, reason: 'nothing on the top page');
      await openSettingsPage(tester, 'app');
      expect(find.text('Notifications'), findsOneWidget);
      expect(text(tester, 'notifications-on'), 'On. A notification comes with each new message, also when Stafett is closed.');
      expect(find.byKey(const Key('notifications-refused')), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Open settings'), findsOneWidget);
      await press(tester, 'Open settings');
      expect(phone.rig.permissions.calls, ['openAppSettings']);
      await tester.pageBack();
      await changed(tester);
      await openSettingsPage(tester, 'radio');
      expect(find.textContaining('otification'), findsOneWidget, reason: 'on the Radio page only the switch\'s sentence');
    });

    testWidgets('allowed in the settings: the sentence goes when the app is in front again', (tester) async {
      final phone = await openPhone(tester, notifications: false);
      await openMyRadio(tester);
      await openSettingsPage(tester, 'app');
      phone.lifecycle.toBack();
      phone.rig.permissions.notifications = true;
      await settle(tester);
      expect(find.byKey(const Key('notifications-refused')), findsOneWidget, reason: 'not asked while in the background');
      phone.lifecycle.toFront();
      await settle(tester);
      expect(find.byKey(const Key('notifications-refused')), findsNothing);
      expect(find.byKey(const Key('notifications-on')), findsOneWidget);
    });
  });

  group('a tap on a message\'s notification', () {
    testWidgets('opens that conversation and clears the notification', (tester) async {
      final phone = await openPhone(tester);
      await phone.receive(tester, seed: 40, text: 'Back at the cabin now');
      expect(phone.notifier.messages.keys, [phone.lakeId]);
      expect(phone.notifier.messages[phone.lakeId]!.title, lake);
      phone.notifier.tap(phone.lakeId);
      await changed(tester);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, lake), findsOneWidget);
      expect(find.text('Back at the cabin now'), findsOneWidget);
      expect(phone.notifier.messages, isEmpty);
      expect(await phone.unread(tester, phone.lakeId), 0);
    });

    testWidgets('for the conversation on the screen opens nothing more; for one that is gone, nothing', (tester) async {
      final phone = await openPhone(tester);
      await phone.receive(tester, seed: 40, text: 'Back at the cabin now');
      phone.notifier.tap(phone.lakeId);
      await changed(tester);
      phone.notifier.tap(phone.lakeId);
      phone.notifier.tap(phone.hillId);
      await changed(tester);
      expect(find.byType(ChatScreen), findsOneWidget);
    });
  });

  testWidgets('a tap on the notification of an alarm that was given up opens "Radio", also over a chat', (tester) async {
    final phone = await openPhone(tester);
    await phone.receive(tester, seed: 40, text: 'Back at the cabin now');
    phone.notifier.tap(phone.lakeId);
    await changed(tester);
    phone.notifier.tapAlarmGivenUp();
    await changed(tester);
    expect(find.byKey(const Key('page-radio')), findsOneWidget);
    // Back to Settings, and from there to the list: the chat is not under it.
    await tester.pageBack();
    await changed(tester);
    await tester.pageBack();
    await changed(tester);
    expect(find.byType(ConversationsScreen), findsOneWidget);
    expect(find.byType(ChatScreen), findsNothing);
  });

  group('back from a chat opened by a notification or a link', () {
    // The list, and nothing over it.
    void onTheList() {
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.byType(PersonScreen), findsNothing);
      expect(find.byType(ConversationsScreen), findsOneWidget);
    }

    testWidgets('chat A open, a notification for B: back goes to the list, not to A', (tester) async {
      final phone = await openPhone(tester);
      await phone.receive(tester, seed: 40, text: 'from the lake');
      await phone.receive(tester, seed: 1, text: 'from the hill', time: 1700000300);
      phone.notifier.tap(phone.lakeId);
      await changed(tester);
      phone.notifier.tap(phone.hillId);
      await changed(tester);
      expect(find.widgetWithText(AppBar, hill), findsOneWidget);
      await tester.pageBack();
      await changed(tester);
      onTheList();
    });

    testWidgets('a person\'s page open, a notification: back goes to the list', (tester) async {
      final phone = await openPhone(tester);
      await phone.receive(tester, seed: 40, text: 'from the lake');
      await phone.receive(tester, seed: 1, text: 'from the hill', time: 1700000300);
      phone.notifier.tap(phone.lakeId);
      await changed(tester);
      await tester.tap(find.byKey(const Key('bar-person')));
      await changed(tester);
      expect(find.byType(PersonScreen), findsOneWidget);
      phone.notifier.tap(phone.hillId);
      await changed(tester);
      expect(find.widgetWithText(AppBar, hill), findsOneWidget);
      await tester.pageBack();
      await changed(tester);
      onTheList();
    });

    testWidgets('a chat open, a group joined from a link: back goes to the list', (tester) async {
      final links = GroupLinks();
      final phone = await openPhone(tester, links: links);
      await phone.receive(tester, seed: 40, text: 'from the lake');
      phone.notifier.tap(phone.lakeId);
      await changed(tester);
      // An invented key: no real group's.
      links.offer('meshcore://channel/add?name=Family&secret=000102030405060708090a0b0c0d0e0f');
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Join'));
      for (var i = 0; i < 4; i++) {
        await settle(tester);
      }
      await changed(tester);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('Family')), findsOneWidget);
      await tester.pageBack();
      await changed(tester);
      onTheList();
    });
  });

  group('a chat that is not what the person looks at', () {
    testWidgets('under another screen: its messages are unread and notified, until it is uncovered', (tester) async {
      final phone = await openPhone(tester);
      await phone.receive(tester, seed: 40, text: 'first');
      phone.notifier.tap(phone.lakeId);
      await changed(tester);
      await tester.tap(find.byKey(const Key('bar-person')));
      await changed(tester);
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(phone.rig.app.attention.onScreen, isNull);
      await phone.receive(tester, seed: 40, text: 'second', time: 1700000201);
      expect(await phone.unread(tester, phone.lakeId), 1);
      expect(phone.notifier.messages.keys, [phone.lakeId]);
      await tester.pageBack();
      await changed(tester);
      expect(find.widgetWithText(AppBar, lake), findsOneWidget);
      expect(phone.rig.app.attention.onScreen, phone.lakeId);
      expect(await phone.unread(tester, phone.lakeId), 0);
      expect(phone.notifier.messages, isEmpty);
    });

    testWidgets('with the app in the background: unread and notified, and read when the app is back', (tester) async {
      final phone = await openPhone(tester);
      await phone.receive(tester, seed: 40, text: 'first');
      phone.notifier.tap(phone.lakeId);
      await changed(tester);
      phone.lifecycle.toBack();
      await phone.receive(tester, seed: 40, text: 'second', time: 1700000201);
      expect(await phone.unread(tester, phone.lakeId), 1);
      expect(phone.notifier.messages.keys, [phone.lakeId]);
      phone.lifecycle.toFront();
      await settle(tester);
      expect(await phone.unread(tester, phone.lakeId), 0);
      expect(phone.notifier.messages, isEmpty);
    });

    testWidgets('closed: what comes in is unread again', (tester) async {
      final phone = await openPhone(tester);
      await phone.receive(tester, seed: 40, text: 'first');
      phone.notifier.tap(phone.lakeId);
      await changed(tester);
      await tester.pageBack();
      await changed(tester);
      expect(phone.rig.app.attention.onScreen, isNull);
      await phone.receive(tester, seed: 40, text: 'second', time: 1700000201);
      expect(await phone.unread(tester, phone.lakeId), 1);
    });
  });

  group('how the switch looks', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      Future<void> golden(WidgetTester tester, String name) =>
          expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/myradio_service_${name}_${mode.name}.png'));

      testWidgets('on, ${mode.name}', (tester) async {
        await openPhone(tester, mode: mode);
        await openMyRadio(tester);
        await openSettingsPage(tester, 'radio');
        await golden(tester, 'on');
      });

      testWidgets('off, ${mode.name}', (tester) async {
        await openPhone(tester, mode: mode);
        await openMyRadio(tester);
        await openSettingsPage(tester, 'radio');
        await tester.tap(find.byKey(const Key('service-switch')));
        await settle(tester);
        await golden(tester, 'off');
      });

      testWidgets('notifications refused, on the App page, ${mode.name}', (tester) async {
        await openPhone(tester, mode: mode, notifications: false);
        await openMyRadio(tester);
        await openSettingsPage(tester, 'app');
        await golden(tester, 'refused');
      });
    }
  });

  test('the words of the switch and of the channels are plain sentences', () {
    for (final words in [
      strings.stayConnectedOn,
      strings.stayConnectedOff,
      strings.notificationsRefused,
      strings.serviceChannelAbout,
      strings.messagesChannelAbout,
    ]) {
      expect(words.endsWith('.'), isTrue, reason: words);
      expect(words.contains('!'), isFalse, reason: words);
    }
    expect(strings.newMessages(3), '3 new messages');
  });

  test('the two kinds of notification have plain names in the phone\'s settings', () {
    expect(strings.messagesChannel, 'New messages');
    expect(strings.serviceChannel, 'Staying connected to your radio');
    for (final words in [strings.messagesChannel, strings.serviceChannel, strings.messagesChannelAbout, strings.serviceChannelAbout]) {
      for (final never in ['Connection', 'service', 'channel', 'silent', 'foreground']) {
        expect(words.contains(never), isFalse, reason: '$never in "$words"');
      }
    }
  });
}
