import '../../connector/meshcore_protocol.dart';
import '../app/app_state.dart';
import '../radio/radio_exception.dart';

/// What became of a tap on "Tell people nearby I am here".
enum HelloOutcome {
  /// The radio took the command.
  sent,

  /// The switch is off: nothing was asked of the radio.
  switchedOff,

  /// One went out less than [NearbyHello.atMostEvery] ago, or one is going out right now. Nothing
  /// was asked of the radio.
  tooSoon,

  /// The radio is not started, refused or did not answer. Nothing is remembered.
  failed,
}

/// The radio says its name to the radios in direct reach, when the person asks for it: the way to
/// show up in a friend's list without waiting.
///
/// The rules:
/// - it is a transmission, so it only ever follows a tap, and it is behind [enabled], the same
///   switch as the setup advert's: off unless the build turns it on;
/// - it reaches direct neighbours only: command 7 with the byte 0 (MyMesh.cpp,
///   CMD_SEND_SELF_ADVERT: 0 is sent with no hop, 1 is a flood). No other radio passes it on, and
///   it carries no scope;
/// - at most one in [atMostEvery], whatever radio is connected. The time of the last one the radio
///   took is kept among the settings, so a restart does not open the limit, and in memory, so a
///   phone that cannot save does not either;
/// - a clock that was set back does not lock the limit: a remembered time in the future counts
///   as none;
/// - while one is going out, a second tap is too soon.
class NearbyHello {
  NearbyHello({required this.enabled, this.now = DateTime.now});

  final bool enabled;
  final DateTime Function() now;

  static const Duration atMostEvery = Duration(minutes: 10);

  /// Where the time of the last one is kept, in milliseconds since 1970.
  static const String settingKey = 'hello.sent.at';

  bool _sending = false;

  /// The time of the last one since this screen started, in milliseconds since 1970.
  int? _sentAt;

  Future<HelloOutcome> send(AppState app) async {
    if (!enabled) return HelloOutcome.switchedOff;
    if (_sending) return HelloOutcome.tooSoon;
    _sending = true;
    try {
      final saved = int.tryParse(await app.store.setting(settingKey) ?? '');
      final at = now().millisecondsSinceEpoch;
      for (final last in [saved, _sentAt]) {
        if (last != null && last <= at && at - last < atMostEvery.inMilliseconds) return HelloOutcome.tooSoon;
      }
      try {
        await app.session.request(buildSendSelfAdvertFrame(flood: false), expect: const {respCodeOk});
      } on RadioException {
        return HelloOutcome.failed;
      }
      _sentAt = at;
      try {
        await app.store.putSetting(settingKey, '$at');
      } catch (_) {
        // It is on the air: a phone that cannot save does not make it unsent.
      }
      return HelloOutcome.sent;
    } finally {
      _sending = false;
    }
  }
}
