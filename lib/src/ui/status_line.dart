import '../app/app_state.dart';
import '../link/link.dart';
import 'strings.dart';

/// The state of the connection as a sentence, and whether it is a fault. "Settings" shows it, and
/// the notification while Stafett stays connected.
class StatusWords {
  const StatusWords(this.words, {this.isFault = false});

  final String words;
  final bool isFault;

  @override
  bool operator ==(Object other) => other is StatusWords && other.words == words && other.isFault == isFault;

  @override
  int get hashCode => Object.hash(words, isFault);

  @override
  String toString() => 'StatusWords($words${isFault ? ', fault' : ''})';
}

/// The sentence for [status], for a radio that was chosen. It is always true, and never says the
/// region.
StatusWords statusWords(AppStatus status) {
  switch (status.link) {
    case LinkState.connecting:
      return StatusWords(_connecting(status));
    case LinkState.connected:
      if (!status.isStarted) return StatusWords(_connecting(status));
      return StatusWords(strings.statusConnected(status.repeatersHeard));
    case LinkState.off:
      return switch (status.fault) {
        null when status.heldByYou => StatusWords(strings.statusHeldByYou),
        null => StatusWords(strings.statusNotConnected),
        LinkFault.bluetoothOff => StatusWords(strings.statusBluetoothOff, isFault: true),
        LinkFault.staleBond || LinkFault.pairingRefused => StatusWords(strings.statusPairingLost, isFault: true),
        LinkFault.permissionMissing => StatusWords(strings.statusNotAllowed, isFault: true),
        LinkFault.outOfRange || LinkFault.radioGone || LinkFault.other => StatusWords(strings.statusOutOfReach, isFault: true),
      };
  }
}

String _connecting(AppStatus status) {
  final name = status.radioName;
  return name == null || name.isEmpty ? strings.statusConnecting : strings.statusConnectingTo(name);
}

/// What to do about a link that is off by a fault, in one short sentence. Null when there is
/// nothing to say: a link has no fault while it is not off, or was closed on purpose.
String? linkTodo(AppStatus status) => switch (status.fault) {
  null => null,
  LinkFault.bluetoothOff => strings.doBluetoothOn,
  LinkFault.staleBond || LinkFault.pairingRefused => strings.doPairAgain,
  LinkFault.permissionMissing => strings.doAllowAgain,
  LinkFault.outOfRange || LinkFault.radioGone || LinkFault.other => strings.doOutOfRange,
};

/// What a tap on the list's header opens.
enum StatusTap { nothing, pairing, radio }

/// The one short line under the app's name on the list of chats: a few words that never wrap.
class HeaderWords {
  const HeaderWords(this.words, {this.more, this.isFault = false, this.tap = StatusTap.nothing});

  final String words;

  /// "Tap to fix", said after [words] only where the line has room for both. Null when a tap mends
  /// nothing.
  final String? more;
  final bool isFault;
  final StatusTap tap;

  /// [words] with [more] after them, as the line says the two together.
  String get withMore => more == null ? words : strings.headWithMore(words, more!);

  @override
  bool operator ==(Object other) =>
      other is HeaderWords && other.words == words && other.more == more && other.isFault == isFault && other.tap == tap;

  @override
  int get hashCode => Object.hash(words, more, isFault, tap);

  @override
  String toString() => 'HeaderWords($withMore, ${isFault ? 'fault, ' : ''}${tap.name})';
}

/// The tint the header stands on: the state of the link in one colour, always beside the words that
/// say it (operator 2026-12-19). Red while no radio is chosen, or the chosen one is not connected;
/// yellow while it connects, until the radio has answered; green once it is connected.
enum HeaderTint { off, connecting, connected }

HeaderTint headerTint(AppStatus status, {required bool hasRadio}) {
  if (!hasRadio) return HeaderTint.off;
  return switch (status.link) {
    LinkState.off => HeaderTint.off,
    LinkState.connecting => HeaderTint.connecting,
    LinkState.connected => status.isStarted ? HeaderTint.connected : HeaderTint.connecting,
  };
}

/// The header's line for [status]. It never says the radio's name, which may be long, and never the
/// region. The sentence that explains each state is [statusWords], on "Settings".
///
/// [hasRadio]: a radio was chosen, so there is a link to speak of. [canPair] and [canOpenRadio]:
/// there is a pairing screen, and a "Settings" screen, for a tap to open. "Tap to fix" is offered
/// only for a fault that the person has to mend and only when the tap leads somewhere: a radio out
/// of reach is tried again by the app itself.
HeaderWords headerWords(AppStatus status, {required bool hasRadio, bool canPair = false, bool canOpenRadio = false}) {
  if (!hasRadio) return HeaderWords(strings.headNoRadio, tap: canPair ? StatusTap.pairing : StatusTap.nothing);
  final tap = canOpenRadio ? StatusTap.radio : StatusTap.nothing;
  switch (status.link) {
    case LinkState.connecting:
      return HeaderWords(strings.headConnecting, tap: tap);
    case LinkState.connected:
      if (!status.isStarted) return HeaderWords(strings.headConnecting, tap: tap);
      return HeaderWords(strings.headConnected(status.repeatersHeard), tap: tap);
    case LinkState.off:
      final needed = switch (status.fault) {
        null => null,
        LinkFault.bluetoothOff => strings.headBluetoothOff,
        LinkFault.staleBond || LinkFault.pairingRefused => strings.headConnectAgain,
        LinkFault.permissionMissing => strings.headNotAllowed,
        LinkFault.outOfRange || LinkFault.radioGone || LinkFault.other => '',
      };
      if (needed == null) return HeaderWords(status.heldByYou ? strings.headHeldByYou : strings.headNotConnected, tap: tap);
      if (needed.isEmpty) return HeaderWords(strings.headOutOfReach, isFault: true, tap: tap);
      return HeaderWords(needed, more: canOpenRadio ? strings.headTapToFix : null, isFault: true, tap: tap);
  }
}

/// What can stand in the one quiet band under the header.
enum HeaderBand {
  /// No radio is chosen: the way to connect one.
  connect,

  /// An earlier run kept a report of something that went wrong: the offer to send it.
  report,

  /// Groups the phone keeps found no free place on the radio (NEWCOMER-APP-55): which, and a way to
  /// choose what to do.
  noRoom,

  /// Connected, and no other radio heard for a while: the hint, and the map where there is one.
  noRadios,
}

/// The one band to show, or null for none. Only one stands under the header at a time, the most
/// pressing first: the way to connect a radio, then the report that waits for an answer, then the
/// groups that did not fit on the radio, then the hint. A newer beta is a toast above the tabs instead (NEWCOMER-APP-50). A radio that is away has no band: the header says so, and a band that came
/// and went with every try to reconnect pushed the list up and down (NEWCOMER-APP-38). [hidden] holds the bands the person has closed; [HeaderBand.connect] cannot be closed,
/// because nothing else on the list leads to a radio, and the report goes with either of its answers.
HeaderBand? headerBand({
  required bool hasRadio,
  required bool canPair,
  required bool reportWaiting,
  required bool nothingHeard,
  bool noRoom = false,
  Set<HeaderBand> hidden = const {},
}) {
  if (!hasRadio && canPair) return HeaderBand.connect;
  if (reportWaiting) return HeaderBand.report;
  if (noRoom && !hidden.contains(HeaderBand.noRoom)) return HeaderBand.noRoom;
  if (hasRadio && nothingHeard && !hidden.contains(HeaderBand.noRadios)) return HeaderBand.noRadios;
  return null;
}
