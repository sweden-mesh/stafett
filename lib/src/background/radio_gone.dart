import 'dart:async';

import '../app/app_state.dart';
import '../link/ble_link.dart';
import '../link/link.dart';
import '../ui/strings.dart';
import 'notifier.dart';

/// How the link to the radio is, for the "radio disconnected" notification.
enum LinkHealth {
  /// Connected, and the radio answered the start.
  working,

  /// Off by itself, or on its way up.
  down,

  /// Off on purpose, or no radio chosen.
  closed,
}

LinkHealth linkHealth(AppStatus status) {
  if (status.link == LinkState.connected && status.isStarted) return LinkHealth.working;
  if (status.link == LinkState.off && status.fault == null) return LinkHealth.closed;
  return LinkHealth.down;
}

/// What the "radio disconnected" notification says: what happened, then what to do. The radio is
/// "your radio" and not its name: the name is what other people call the person.
NoticeWords radioGoneWords(LinkFault? fault) => switch (fault) {
  LinkFault.bluetoothOff => NoticeWords(strings.goneBluetoothOff, strings.goneBluetoothOffDo),
  LinkFault.staleBond || LinkFault.pairingRefused => NoticeWords(strings.gonePairingLost, strings.gonePairingLostDo),
  LinkFault.permissionMissing => NoticeWords(strings.goneNotAllowed, strings.goneNotAllowedDo),
  LinkFault.outOfRange || LinkFault.radioGone || LinkFault.other || null => NoticeWords(
    strings.goneOutOfReach,
    strings.goneOutOfReachDo,
  ),
};

/// Says once that the radio is gone, when a link that worked has been down for [grace].
///
/// The rules:
/// - with several radios the link is that of the one in use: as long as one is connected there is one, and
///   nothing is said until the last is gone;
/// - the wait starts when a link that was [LinkHealth.working] is [LinkHealth.down], and runs on
///   through the tries to reconnect, which are all "down";
/// - when it runs out and the link is still down, ONE notification is shown, with the words of the
///   fault the link has then. Nothing more is shown while the link stays down, whatever it does;
/// - a link that works again ends the wait and withdraws the notification. So does one closed on
///   purpose ("Use another radio"), and after that nothing is said until a link worked again;
/// - a link that never worked since the app started says nothing: the status line does.
///
/// Why 2 minutes: a radio that restarts, or a walk past the edge of its reach, is over within the
/// quick tries of [BleLink.reconnectDelays]. They wait 1, 2, 5 and 10 seconds and each may take
/// [BleLink.connectTimeout] to fail, 78 seconds in all, and the first of the slow tries starts 30
/// seconds later, at 108. At 120 the quick tries and the wait before the slow ones are spent, and
/// what is left is a try every 30 to 45 seconds: the radio is off or far away, and that is worth
/// one notification. A shorter wait would say it for a radio that is on its way back.
class RadioGone {
  /// [choices] says when another radio, or none, was chosen: a link that was off already goes
  /// from "down" to "closed" without a change of its state.
  RadioGone(
    this.app,
    this.notifier, {
    Stream<void> choices = const Stream<void>.empty(),
    Timer Function(Duration, void Function()) newTimer = Timer.new,
  }) : _newTimer = newTimer {
    _subscriptions = [
      app.statuses.listen(_follow),
      choices.listen((_) => _follow(app.status)),
    ];
    _follow(app.status);
  }

  static const Duration grace = Duration(minutes: 2);

  final AppState app;
  final Notifier notifier;
  final Timer Function(Duration, void Function()) _newTimer;
  late final List<StreamSubscription<Object?>> _subscriptions;
  Timer? _wait;
  bool _worked = false;
  bool _said = false;

  /// The notification is showing.
  bool get said => _said;

  void _follow(AppStatus status) {
    switch (linkHealth(status)) {
      case LinkHealth.working:
        _worked = true;
        _end();
      case LinkHealth.closed:
        _worked = false;
        _end();
      case LinkHealth.down:
        if (!_worked || _said || _wait != null) return;
        _wait = _newTimer(grace, _say);
    }
  }

  void _say() {
    _wait = null;
    final status = app.status;
    if (linkHealth(status) != LinkHealth.down) return;
    _said = true;
    notifier.showRadioGone(radioGoneWords(status.fault));
  }

  void _end() {
    _wait?.cancel();
    _wait = null;
    if (!_said) return;
    _said = false;
    notifier.clearRadioGone();
  }

  Future<void> dispose() async {
    _wait?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }
}
