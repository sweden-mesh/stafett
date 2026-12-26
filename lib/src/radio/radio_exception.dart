/// Why a request to the radio failed. Every failure of the session is one of these, so a caller can
/// tell them apart without reading text.
sealed class RadioException implements Exception {
  const RadioException();
}

/// The radio did not answer within the time allowed.
class RadioTimeout extends RadioException {
  const RadioTimeout(this.command, this.after);

  /// The command code that got no answer.
  final int command;
  final Duration after;

  @override
  String toString() => 'RadioTimeout(command $command, after ${after.inMilliseconds} ms)';
}

/// The link was off when the request was made, or went off before the answer came.
class RadioLinkLost extends RadioException {
  const RadioLinkLost();

  @override
  String toString() => 'RadioLinkLost';
}

/// The radio answered with its error frame (response 1).
class RadioRefused extends RadioException {
  const RadioRefused(this.command, this.errorCode);

  /// The command code the radio refused.
  final int command;

  /// The firmware's ERR_CODE: 1 unsupported, 2 not found, 3 table full, 4 bad state, 5 file error,
  /// 6 illegal argument. 0 when the frame carried none.
  final int errorCode;

  @override
  String toString() => 'RadioRefused(command $command, error $errorCode)';
}

/// The radio's answer had the right code but was too short to hold its fields.
class RadioBadFrame extends RadioException {
  const RadioBadFrame(this.what, this.length, this.needed);

  final String what;
  final int length;
  final int needed;

  @override
  String toString() => 'RadioBadFrame($what: $length bytes, needs $needed)';
}

/// The radio has no empty channel slot for a new channel, or no room for one more contact.
class RadioNoRoom extends RadioException {
  const RadioNoRoom();

  @override
  String toString() => 'RadioNoRoom';
}

/// A request was made before [RadioSession.start] finished, or after the link went off.
class RadioNotStarted extends RadioException {
  const RadioNotStarted();

  @override
  String toString() => 'RadioNotStarted';
}
