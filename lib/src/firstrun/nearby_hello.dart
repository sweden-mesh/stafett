import '../../connector/meshcore_protocol.dart';
import '../app/app_state.dart';
import '../radio/radio_exception.dart';
import '../radio/radio_session.dart';
import 'setup_advert.dart';

/// What became of a tap on "Tell people nearby I am here".
enum HelloOutcome {
  /// The radio took the command.
  sent,

  /// The switch is off: nothing was asked of the radio.
  switchedOff,

  /// The radio was given the command and did not answer, or the connection went off first: it may
  /// have gone out.
  unsure,

  /// The radio answered with an error, to the advert or to the scope before it. Nothing went out.
  refused,

  /// The radio is not started, or did not answer about the scope. Nothing went out.
  failed,
}

/// The radio says its name when the person asks for it: the way to show up in a friend's list
/// without waiting. To the radios in direct reach ([send]), or to the whole mesh ([sendToAll]).
///
/// The rules:
/// - both are transmissions, so they only ever follow a tap, and they are behind [enabled], the
///   same switch as the setup advert's: off unless the build turns it on;
/// - neither has a waiting time: how often is the person's own choice (operator 2026-12-24);
/// - a tap while one is going out gets the outcome of that one, and no second goes out.
class NearbyHello {
  NearbyHello({required this.enabled});

  final bool enabled;

  Future<HelloOutcome>? _nearby;
  Future<HelloOutcome>? _toAll;

  /// "Tell people nearby I am here". It reaches direct neighbours only: command 7 with the byte 0
  /// (MyMesh.cpp, CMD_SEND_SELF_ADVERT: 0 is sent with no hop, 1 is a flood). No other radio passes
  /// it on, and it carries no scope.
  Future<HelloOutcome> send(AppState app) =>
      _nearby ??= _advert(app.session, flood: false).whenComplete(() => _nearby = null);

  /// "Tell people far away I am here": the same, as a flood, so repeaters pass it on.
  ///
  /// It carries the country's scope, as the setup advert does and for the same reason: the scope in
  /// use may be a county's, which would not reach the whole mesh. The radio gets the scope in use
  /// back afterwards. One that learns its scope by itself then asks the repeaters nearby for it, at
  /// most once a minute, with a transmission that no one passes on.
  Future<HelloOutcome> sendToAll(AppState app) =>
      _toAll ??= _flood(app).whenComplete(() => _toAll = null);

  Future<HelloOutcome> _flood(AppState app) async {
    if (!enabled) return HelloOutcome.switchedOff;
    // The radio of now, also when another takes over meanwhile: only this one is lent the scope.
    final scope = app.scope;
    HelloOutcome? told;
    try {
      await scope.during(
        SetupAdvert.scopeFor(scope.engine.countryCode),
        () async => told = await _advert(scope.session, flood: true),
      );
    } on RadioRefused {
      // The radio did not take the scope: the advert was never asked for.
      told ??= HelloOutcome.refused;
    } on RadioException {
      told ??= HelloOutcome.failed;
    }
    return told ?? HelloOutcome.failed;
  }

  /// Asks the radio for one advert.
  Future<HelloOutcome> _advert(RadioSession session, {required bool flood}) async {
    if (!enabled) return HelloOutcome.switchedOff;
    if (!session.isStarted) return HelloOutcome.failed;
    try {
      await session.request(buildSendSelfAdvertFrame(flood: flood), expect: const {respCodeOk});
      return HelloOutcome.sent;
    } on RadioTimeout {
      return HelloOutcome.unsure;
    } on RadioLinkLost {
      return HelloOutcome.unsure;
    } on RadioRefused {
      return HelloOutcome.refused;
    } on RadioException {
      return HelloOutcome.failed;
    }
  }
}
