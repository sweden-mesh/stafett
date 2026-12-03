import '../app/app_state.dart';
import '../link/link.dart';
import 'strings.dart';

/// What a tap on the status line opens.
enum StatusTap { nothing, pairing, radio }

/// The one line under the app's name: what it says, whether it is a fault, and what a tap opens.
class StatusWords {
  const StatusWords(this.words, {this.isFault = false, this.tap = StatusTap.nothing});

  final String words;
  final bool isFault;
  final StatusTap tap;

  @override
  bool operator ==(Object other) =>
      other is StatusWords && other.words == words && other.isFault == isFault && other.tap == tap;

  @override
  int get hashCode => Object.hash(words, isFault, tap);

  @override
  String toString() => 'StatusWords($words, ${isFault ? 'fault, ' : ''}${tap.name})';
}

/// The status line for [status]. It is always true, and never says the region.
///
/// [hasRadio]: a radio was chosen, so there is a link to speak of. [canPair] and [canOpenRadio]:
/// there is a pairing screen, and a "My radio" screen, to open; "Tap to ..." is only said when
/// the tap leads somewhere.
StatusWords statusWords(AppStatus status, {required bool hasRadio, bool canPair = false, bool canOpenRadio = false}) {
  if (!hasRadio) {
    return canPair
        ? StatusWords('${strings.statusNoRadio} ${strings.statusTapToPair}', tap: StatusTap.pairing)
        : StatusWords(strings.statusNoRadio);
  }
  final tap = canOpenRadio ? StatusTap.radio : StatusTap.nothing;
  switch (status.link) {
    case LinkState.connecting:
      return StatusWords(_connecting(status), tap: tap);
    case LinkState.connected:
      if (!status.isStarted) return StatusWords(_connecting(status), tap: tap);
      return StatusWords(strings.statusConnected(status.repeatersHeard), tap: tap);
    case LinkState.off:
      final needed = switch (status.fault) {
        null => null,
        LinkFault.bluetoothOff => strings.statusBluetoothOff,
        LinkFault.staleBond || LinkFault.pairingRefused => strings.statusPairingLost,
        LinkFault.permissionMissing => strings.statusNotAllowed,
        LinkFault.outOfRange || LinkFault.radioGone || LinkFault.other => '',
      };
      if (needed == null) return StatusWords(strings.statusNotConnected, tap: tap);
      if (needed.isEmpty) return StatusWords(strings.statusOutOfReach, isFault: true, tap: tap);
      return StatusWords(canOpenRadio ? '$needed ${strings.statusTapToFix}' : needed, isFault: true, tap: tap);
  }
}

String _connecting(AppStatus status) {
  final name = status.radioName;
  return name == null || name.isEmpty ? strings.statusConnecting : strings.statusConnectingTo(name);
}
