import '../link/link.dart';
import 'app_state.dart';

/// Whether it is time to say that there may be no other radio within reach.
///
/// The rules:
/// - the wait runs while the radio is connected, has answered the start, and counts no other radio
///   heard (the count of the status line, which forgets a radio 30 minutes after it was heard);
/// - after [after] of that without a break, [isTime] is true, and stays true;
/// - a radio heard, a link that drops, and a radio that has not answered yet each end the wait:
///   it starts from nothing the next time;
/// - a clock that was set back does not hold the wait up: it starts again from the new time.
class NothingHeard {
  NothingHeard({required DateTime Function() now}) : _now = now;

  static const Duration after = Duration(minutes: 10);

  final DateTime Function() _now;
  DateTime? _since;

  /// Takes the status as it is now. To be called at every change of it.
  void look(AppStatus status) {
    final nothing = status.link == LinkState.connected && status.isStarted && status.repeatersHeard == 0;
    if (!nothing) {
      _since = null;
      return;
    }
    final now = _now();
    final since = _since;
    if (since == null || now.isBefore(since)) _since = now;
  }

  bool get isTime {
    final since = _since;
    return since != null && _now().difference(since) >= after;
  }

  /// How long until [isTime] turns true by time alone. Null when it is true already, or when
  /// nothing is waited for.
  Duration? get untilTime {
    final since = _since;
    if (since == null) return null;
    final left = after - _now().difference(since);
    return left > Duration.zero ? left : null;
  }
}
