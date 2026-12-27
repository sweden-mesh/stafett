import '../../connector/meshcore_protocol.dart';
import '../app/app_state.dart';
import '../app/radio_parts.dart';
import '../radio/radio_exception.dart';
import '../scope/country_scopes.dart';
import 'kept_radio.dart';

/// What became of the setup advert.
enum AdvertOutcome {
  /// The radio took the command.
  sent,

  /// The switch is off: nothing was asked of the radio.
  switchedOff,

  /// This radio's advert went out before.
  sentBefore,

  /// The radio is not started, refused or did not answer. Nothing is remembered.
  failed,
}

/// The one advert at the end of setup, so that repeaters and people can see the new radio.
///
/// The rules:
/// - it is a transmission, so it is behind [enabled], which is off unless the build turns it on;
/// - once per radio: the radio's public key is remembered when the radio took the command, and a
///   radio whose key is remembered is never asked again;
/// - it is a flood: command 7 with the byte 1 (MyMesh.cpp, CMD_SEND_SELF_ADVERT: 1 is a flood, 0
///   or nothing reaches direct neighbours only);
/// - the firmware sends that flood with the radio's default scope (`sendFloodScoped` with the
///   scope of command 63) and the command itself carries none. So the scope is put on the radio
///   first: the country's where the country table has one, none elsewhere. Afterwards the radio
///   gets the scope in use back;
/// - when the radio does not take the scope, the advert is not sent.
class SetupAdvert {
  const SetupAdvert({required this.enabled});

  final bool enabled;

  /// The scope the advert of a radio in [countryCode] goes out with. Null for none.
  static String? scopeFor(String? countryCode) => scopeForCountry(countryCode);

  /// [radio]: the one that was set up. The one in use when none is given.
  Future<AdvertOutcome> send(AppState app, {required String? countryCode, RadioParts? radio}) async {
    if (!enabled) return AdvertOutcome.switchedOff;
    // The radio of now, also when another takes over meanwhile.
    final scope = (radio ?? app.radioInUse).scope, session = scope.session;
    final key = session.selfInfo?.publicKey;
    if (key == null) return AdvertOutcome.failed;
    if (await app.store.advertSent(key)) return AdvertOutcome.sentBefore;
    try {
      await scope.during(
        scopeFor(countryCode),
        () => session.request(buildSendSelfAdvertFrame(flood: true), expect: const {respCodeOk}),
      );
    } on RadioException {
      return AdvertOutcome.failed;
    }
    await app.store.markAdvertSent(key);
    return AdvertOutcome.sent;
  }
}
