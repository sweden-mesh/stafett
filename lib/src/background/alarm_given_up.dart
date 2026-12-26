import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import '../app/alarm_sender.dart';
import '../ui/strings.dart';
import 'notifier.dart';

/// Says that the person's own alarm was given up. Only the page "Radio" says it otherwise: with the
/// phone in the pocket, or in a chat, they would believe that it is still tried. It comes over that
/// page too, since one said twice does no harm, and one not said can.
///
/// One notification each time an alarm is given up after its ten minutes, or at the start after them
/// when the app was ended meanwhile, and none for one the
/// person stopped. It goes when they send a new alarm or the all-clear.
class AlarmGivenUp {
  AlarmGivenUp(this._alarm, this._notifier) {
    _subscriptions = [_alarm.givenUp.listen((_) => _say()), _alarm.changed.listen((_) => _follow())];
    if (_alarm.overAtStart) _say();
  }

  final Alarm _alarm;
  final Notifier _notifier;
  late final List<StreamSubscription<void>> _subscriptions;

  /// It may be showing. So it may from before Android ended the app: it stays when the app goes.
  bool _said = true;

  void _say() {
    _said = true;
    // The time stands in the words: Android does not let a notification dated a day back pop up.
    final from = _alarm.givenUpFrom;
    final when = from == null
        ? ''
        : '${strings.alarmGivenUpFrom(strings.nameDay(from, _alarm.now()), strings.clock(from, use24Hour: PlatformDispatcher.instance.alwaysUse24HourFormat))} ';
    _notifier.showAlarmGivenUp(NoticeWords(strings.alarmGivenUp, '$when${strings.alarmGivenUpDo}'));
  }

  void _follow() {
    if (!_said || _alarm.state == AlarmState.gaveUp) return;
    _said = false;
    _notifier.clearAlarmGivenUp();
  }

  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }
}
