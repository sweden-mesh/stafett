import '../../connector/meshcore_protocol.dart';
import '../app/app_state.dart';
import '../radio/radio_exception.dart';
import 'setup_advert.dart';

/// What became of a tap on "Tell people nearby I am here".
enum HelloOutcome {
  /// The radio took the command.
  sent,

  /// The switch is off: nothing was asked of the radio.
  switchedOff,

  /// One went out less than [NearbyHello.atMostEvery] ago, or one is going out right now. Nothing
  /// was asked of the radio.
  tooSoon,

  /// The radio was given the command and did not answer, or the connection went off first: it may
  /// have gone out. Nothing is remembered, so the person can try again.
  unsure,

  /// The radio is not started or refused. Nothing went out, and nothing is remembered.
  failed,
}

/// The radio says its name to the radios in direct reach, when the person asks for it: the way to
/// show up in a friend's list without waiting.
///
/// The rules:
/// - it is a transmission, so it only ever follows a tap, and it is behind [enabled], the same
///   switch as the setup advert's: off unless the build turns it on;
/// - [send] reaches direct neighbours only: command 7 with the byte 0 (MyMesh.cpp,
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
      int? saved;
      try {
        saved = int.tryParse(await app.store.setting(settingKey) ?? '');
      } catch (_) {
        // A phone that cannot read its settings does not stop the radio: [_sentAt] still holds.
      }
      final at = now().millisecondsSinceEpoch;
      for (final last in [saved, _sentAt]) {
        if (last != null && last <= at && at - last < atMostEvery.inMilliseconds) return HelloOutcome.tooSoon;
      }
      final told = await _advert(app, flood: false);
      if (told != HelloOutcome.sent) return told;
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

  Future<HelloOutcome>? _toAll;

  /// "Tell people far away I am here": the same, as a flood, so repeaters pass it on. It has no
  /// waiting time: how often is the person's own choice. A tap while one is going out gets the
  /// outcome of that one, and no second goes out. It leaves the time of the last nearby one alone.
  ///
  /// It carries the country's scope, as the setup advert does and for the same reason: the scope in
  /// use may be a county's, which would not reach the whole mesh. The radio gets the scope in use
  /// back afterwards.
  Future<HelloOutcome> sendToAll(AppState app) =>
      _toAll ??= _flood(app).whenComplete(() => _toAll = null);

  Future<HelloOutcome> _flood(AppState app) async {
    if (!enabled) return HelloOutcome.switchedOff;
    var told = HelloOutcome.failed;
    try {
      await app.scope.during(
        SetupAdvert.scopeFor(app.scope.engine.countryCode),
        () async => told = await _advert(app, flood: true),
      );
    } on RadioException {
      // The radio did not take the scope: the advert was never asked for.
    }
    return told;
  }

  /// Asks the radio for one advert.
  Future<HelloOutcome> _advert(AppState app, {required bool flood}) async {
    if (!app.session.isStarted) return HelloOutcome.failed;
    try {
      await app.session.request(buildSendSelfAdvertFrame(flood: flood), expect: const {respCodeOk});
      return HelloOutcome.sent;
    } on RadioTimeout {
      return HelloOutcome.unsure;
    } on RadioLinkLost {
      return HelloOutcome.unsure;
    } on RadioException {
      return HelloOutcome.failed;
    }
  }
}
