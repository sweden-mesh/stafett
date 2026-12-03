import 'ble_radio.dart';
import 'link.dart';

/// A fault, a line about it for a log, and for one with no plain words what the screens say of it.
/// The screens take their words from [fault] and [about], never from [words].
class BleFault {
  const BleFault(this.fault, this.words, [this.about]);
  final LinkFault fault;
  final String words;
  final FaultDetail? about;

  /// Trying again by itself cannot help: the person has to do something first.
  bool get needsPerson =>
      fault == LinkFault.pairingRefused ||
      fault == LinkFault.staleBond ||
      fault == LinkFault.bluetoothOff ||
      fault == LinkFault.permissionMissing;
}

const outOfRangeWords = 'The radio was not found. It may be switched off or too far away.';
const pairingRefusedWords = 'Pairing did not go through: the PIN was wrong, or pairing was declined.';
const staleBondWords =
    'The phone remembers a pairing that the radio has forgotten. '
    'Remove the radio from the phone\'s Bluetooth settings and pair again.';
const bluetoothOffWords = 'Bluetooth is switched off on the phone.';
const permissionMissingWords = 'The app is not allowed to use Bluetooth. Allow "Nearby devices" for it in the phone\'s settings.';
const radioGoneWords = 'The radio dropped the link.';
const notMeshCoreWords = 'This does not answer as a MeshCore radio.';

/// What went wrong, from what the phone reported.
///
/// [bonded]: the phone held a pairing for the radio before this attempt, so a refusal means the radio
/// no longer knows the phone. [settingUp]: the link was not yet in use.
///
/// The codes are Android's. A connection's status and an operation's status are different lists that
/// share numbers (8 is a supervision timeout on a connection and "not authorised" on an operation).
BleFault bleFault(Object error, {required bool bonded, required bool settingUp}) {
  if (error is! BleFailure) return BleFault(LinkFault.other, 'Bluetooth failed: $error', FaultDetail.bluetooth(text: '$error'));
  final refused = bonded
      ? const BleFault(LinkFault.staleBond, staleBondWords)
      : const BleFault(LinkFault.pairingRefused, pairingRefusedWords);
  const away = BleFault(LinkFault.outOfRange, outOfRangeWords);
  const gone = BleFault(LinkFault.radioGone, radioGoneWords);
  final code = error.code;
  switch (error.kind) {
    case BleFailureKind.adapterOff:
      return const BleFault(LinkFault.bluetoothOff, bluetoothOffWords);
    case BleFailureKind.permission:
      return const BleFault(LinkFault.permissionMissing, permissionMissingWords);
    case BleFailureKind.timeout:
      return away;
    case BleFailureKind.pairing:
      return refused;
    case BleFailureKind.notMeshCore:
      return const BleFault(LinkFault.other, notMeshCoreWords, FaultDetail.notMeshCore());
    case BleFailureKind.link:
      switch (code) {
        case null:
          return gone;
        case 8: // supervision timeout
        case 62: // the connection was never established
        case 133: // Android's catch-all for a connect that failed
          return away;
        case 19: // ended by the radio
        case 21: // the radio switched off
          return gone;
        case 5: // authentication failure
        case 6: // PIN or key missing
          return refused;
        case 22: // ended by the phone: while setting up, that is the phone giving up on pairing
          return settingUp ? refused : gone;
      }
    case BleFailureKind.gatt:
      switch (code) {
        case 5: // insufficient authentication
        case 8: // insufficient authorisation
        case 15: // insufficient encryption
        case 137: // authentication failed
          return refused;
        case 133:
          return away;
      }
    case BleFailureKind.other:
      break;
  }
  if (code != null) return BleFault(LinkFault.other, 'Bluetooth failed (code $code).', FaultDetail.bluetooth(code: code));
  return BleFault(
    LinkFault.other,
    error.text.isEmpty ? 'Bluetooth failed.' : 'Bluetooth failed: ${error.text}',
    FaultDetail.bluetooth(text: error.text),
  );
}
