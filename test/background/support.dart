import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/background/app_lifecycle.dart';
import 'package:stafett/src/background/background.dart';
import 'package:stafett/src/background/notifier.dart';
import 'package:stafett/src/firstrun/own_radios.dart';
import 'package:stafett/src/link/chosen_link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../app/app_state_test.dart' show Bench, Radio;
import '../radio/support.dart';

/// The phone's notifications with nothing behind them: every call is written down.
class FakeNotifier implements Notifier {
  /// Every call, oldest first, in words a test can read.
  final List<String> calls = [];

  /// What the service's notification says now. Null while the service is not running.
  NoticeWords? service;

  /// The message notifications showing, by conversation.
  final Map<ConversationId, MessageNotice> messages = {};

  /// The alarms showing, each beside its conversation's own notification.
  final Map<ConversationId, MessageNotice> alarms = {};

  /// The "radio disconnected" notification. Null while there is none.
  NoticeWords? radioGone;

  /// When set, Android does not start the service.
  bool refuseService = false;

  final StreamController<ConversationId> _opened = StreamController<ConversationId>.broadcast();

  /// The person taps the notification of [id].
  void tap(ConversationId id) => _opened.add(id);

  @override
  Stream<ConversationId> get opened => _opened.stream;

  final StreamController<void> _disconnects = StreamController<void>.broadcast();

  /// The person taps the button in the service's notification.
  void tapDisconnect() => _disconnects.add(null);

  @override
  Stream<void> get disconnects => _disconnects.stream;

  @override
  Future<bool> keepAlive(NoticeWords words) async {
    calls.add('service: ${words.title}${words.text == null ? '' : ' | ${words.text}'}');
    if (refuseService) return false;
    final ran = service != null;
    service = words;
    return ran;
  }

  @override
  Future<void> letGo() async {
    calls.add('service stopped');
    service = null;
  }

  @override
  Future<void> showMessage(MessageNotice notice) async {
    calls.add('message: ${notice.title} | ${notice.text}');
    (notice.alarm ? alarms : messages)[notice.conversation] = notice;
  }

  @override
  Future<void> clearMessage(ConversationId conversation) async {
    calls.add('message cleared: $conversation');
    messages.remove(conversation);
    alarms.remove(conversation);
  }

  @override
  Future<void> showRadioGone(NoticeWords words) async {
    calls.add('radio gone: ${words.title} | ${words.text}');
    radioGone = words;
  }

  @override
  Future<void> clearRadioGone() async {
    calls.add('radio gone cleared');
    radioGone = null;
  }

  /// The notification of the person's own alarm that was given up. Null while there is none.
  NoticeWords? alarmGivenUp;

  final StreamController<void> _alarmOpened = StreamController<void>.broadcast();

  /// The person taps it.
  void tapAlarmGivenUp() => _alarmOpened.add(null);

  @override
  Stream<void> get alarmOpened => _alarmOpened.stream;

  @override
  Future<void> showAlarmGivenUp(NoticeWords words) async {
    calls.add('alarm given up: ${words.title} | ${words.text}');
    alarmGivenUp = words;
  }

  @override
  Future<void> clearAlarmGivenUp() async {
    calls.add('alarm given up cleared');
    alarmGivenUp = null;
  }

  /// The calls that start with [what].
  List<String> said(String what) => [
    for (final call in calls)
      if (call.startsWith(what)) call,
  ];
}

/// The app's place on the phone, as the test puts it.
class FakeLifecycle implements AppLifecycle {
  final StreamController<bool> _changes = StreamController<bool>.broadcast(sync: true);

  @override
  bool inFront = true;

  @override
  Stream<bool> get changes => _changes.stream;

  /// Another app comes over this one, or the screen goes off.
  void toBack() => _move(false);

  void toFront() => _move(true);

  void _move(bool front) {
    if (inFront == front) return;
    inFront = front;
    _changes.add(front);
  }
}

/// The app on a chosen scripted link, with everything of the background on fakes.
class Back {
  Back(this.b, this.chosen, this.notifier, this.lifecycle, this.background);

  final Bench b;
  final ChosenLink chosen;
  final FakeNotifier notifier;
  final FakeLifecycle lifecycle;
  final Background background;

  AppState get app => b.app;

  Future<void> settle() async {
    await b.settle();
    await background.messages.settled;
    await background.service.settled;
    await pumpEventQueue();
  }

  Future<void> receive(List<int> frame) async {
    await b.receive(frame);
    await settle();
  }

  /// The radio goes away, and the app has heard of it.
  Future<void> drop() async {
    b.link.drop();
    await settle();
  }

  Future<void> pass(Duration span) async {
    b.timers.elapse(span);
    await settle();
  }

  /// [connect] opens the link; [radio] false starts with no radio chosen.
  static Future<Back> open({bool connect = true, bool radio = true, ChatStore? store, Radio? answers}) async {
    final timers = FakeTimers();
    final link = ScriptedLink();
    answers ??= Radio();
    link.onSend = answers.answer;
    final chosen = ChosenLink();
    if (radio) await chosen.choose(link);
    DateTime now() => phoneTime.add(timers.time);
    store ??= MemoryChatStore(now: now);
    final lifecycle = FakeLifecycle();
    final app = await AppState.open(chosen, store, now: now, newTimer: timers.call, lifecycle: lifecycle);
    final b = Bench(link, answers, timers, store, app);
    final notifier = FakeNotifier();
    final own = await OwnRadios.open(app, chosen, linkFor: (_) => link);
    final background = await Background.start(app, own, notifier, now: now, newTimer: timers.call);
    final back = Back(b, chosen, notifier, lifecycle, background);
    if (connect) {
      expect(await app.connect(), isTrue);
      await back.settle();
    }
    return back;
  }
}
