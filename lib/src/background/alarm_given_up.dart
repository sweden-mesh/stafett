import 'dart:async';

import '../app/alarm_sender.dart';
import '../ui/strings.dart';
import 'app_lifecycle.dart';
import 'notifier.dart';

/// Says that the person's own alarm was given up, when they are not looking at the app: with the
/// phone in the pocket nothing else tells them that nobody may have heard it.
///
/// One notification each time an alarm is given up after its ten minutes, and none for one the
/// person stopped. It goes when they send a new alarm or the all-clear.
class AlarmGivenUp {
  AlarmGivenUp(this._alarm, this._lifecycle, this._notifier) {
    _subscriptions = [_alarm.givenUp.listen((_) => _say()), _alarm.changed.listen((_) => _follow())];
  }

  final Alarm _alarm;
  final AppLifecycle _lifecycle;
  final Notifier _notifier;
  late final List<StreamSubscription<void>> _subscriptions;

  /// It may be showing. So it may from before Android ended the app: it stays when the app goes.
  bool _said = true;

  void _say() {
    if (_lifecycle.inFront) return;
    _said = true;
    _notifier.showAlarmGivenUp(NoticeWords(strings.alarmGivenUp, strings.alarmGivenUpDo));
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
