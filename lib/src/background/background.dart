import 'dart:async';

import '../app/app_state.dart';
import '../link/chosen_link.dart';
import '../store/chat_store.dart';
import 'alarm_given_up.dart';
import 'link_service.dart';
import 'message_notices.dart';
import 'notifier.dart';
import 'radio_gone.dart';

/// Everything the app does while nobody looks at it, on one [Notifier]: the service that keeps it
/// alive, the message notifications, the "radio disconnected" one and the one for an alarm that was
/// given up. Each part holds its own
/// rules; this only makes them and ends them.
class Background {
  Background._(this.service, this.messages, this.radioGone, this.alarmGivenUp, this._notifier);

  static Future<Background> start(
    AppState app,
    ChosenLink link,
    Notifier notifier, {
    DateTime Function() now = DateTime.now,
    Timer Function(Duration, void Function()) newTimer = Timer.new,
  }) async {
    return Background._(
      await LinkService.start(app, link, notifier),
      MessageNotices(app, notifier, now: now),
      RadioGone(app, notifier, choices: link.choices, newTimer: newTimer),
      AlarmGivenUp(app.alarm, app.attention.lifecycle, notifier),
      notifier,
    );
  }

  final LinkService service;
  final MessageNotices messages;
  final RadioGone radioGone;
  final AlarmGivenUp alarmGivenUp;
  final Notifier _notifier;

  /// The conversation of each message notification the person tapped.
  Stream<ConversationId> get opened => _notifier.opened;

  /// The person tapped the notification of an alarm that was given up.
  Stream<void> get alarmOpened => _notifier.alarmOpened;

  Future<void> dispose() async {
    await service.dispose();
    await messages.dispose();
    await radioGone.dispose();
    await alarmGivenUp.dispose();
  }
}
