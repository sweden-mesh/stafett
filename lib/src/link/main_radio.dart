/// Which of the owner's radios sends. All that are connected receive.
///
/// The rules:
/// - the main radio is the first one in the owner's order that is connected;
/// - while the one in use stays connected, one before it in the order takes over only after it has
///   been connected for [hold]. A link that comes and goes then does not move the sender back and
///   forth;
/// - when the one in use is gone, or none was in use, nothing is worth waiting for: the first
///   connected one is taken at once;
/// - a radio that is not in the order (the owner took it away) is never the main one.
///
/// [order] has the radios' ids, the owner's first choice first. [connectedSince] has the connected
/// ones, each with the time it was connected and started. [now] and those times count from the same
/// moment, on a clock nobody can set (a [Stopwatch]), so that a change of the phone's clock does
/// not hold a radio back. [current] is the main radio until now, null for none.
///
/// Gives the main radio, null when none is connected, and when to ask again if nothing happens
/// before: a moment on the same clock as [now], so the wait from now is `askAgain - now`. It is null when only a radio that comes, goes or is moved can change the answer.
({String? main, Duration? askAgain}) mainRadio({
  required List<String> order,
  required Map<String, Duration> connectedSince,
  required Duration now,
  String? current,
  Duration hold = const Duration(seconds: 10),
}) {
  final inUse = order.contains(current) && connectedSince.containsKey(current);
  Duration? askAgain;
  for (final id in order) {
    final since = connectedSince[id];
    if (since == null) continue;
    final due = since + hold;
    if (!inUse || id == current || now >= due) return (main: id, askAgain: askAgain);
    if (askAgain == null || due < askAgain) askAgain = due;
  }
  return (main: null, askAgain: null);
}
