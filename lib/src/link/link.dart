import 'dart:async';
import 'dart:typed_data';

enum LinkState { off, connecting, connected }

/// Why a link is off, in words the app can show. Null while it is not off, or was closed on purpose.
enum LinkFault {
  outOfRange,
  pairingRefused,
  staleBond,
  bluetoothOff,
  permissionMissing,
  radioGone,
  other;

  /// Trying again by itself cannot help: the person has to do something first.
  bool get needsPerson => this == pairingRefused || this == staleBond || this == bluetoothOff || this == permissionMissing;
}

/// A byte pipe to one radio: whole companion frames in, whole frames out. Bluetooth and USB are links;
/// everything above (the session, the scope engine, the screens) sees only this.
abstract class Link {
  LinkState get state;

  /// Every change of [state]. While it is off, also every change of [fault]: Bluetooth that is switched off is
  /// something to say about a radio that was out of reach already.
  Stream<LinkState> get states;

  /// Why the link went off by itself, if it did.
  LinkFault? get fault;

  /// After a drop this link tries to connect again by itself. One that does not is opened again
  /// from outside: see `StartConnect`.
  bool get reconnectsItself;

  /// Frames from the radio, one event per frame, without transport framing.
  Stream<Uint8List> get frames;

  /// Opens the link. Completes when connected; throws [LinkException] when it cannot.
  Future<void> open();

  /// Sends one frame. Throws [LinkException] when the link is not connected.
  Future<void> send(Uint8List frame);

  /// Closes on purpose: no fault, no reconnect.
  Future<void> close();
}

/// What is known of a fault that has no plain words ([LinkFault.other]), as values: the screens
/// make the words of their "Details" line from it, in the language in use.
class FaultDetail {
  /// Something answered, and it is no MeshCore radio.
  const FaultDetail.notMeshCore() : notMeshCore = true, code = null, text = '';

  /// Bluetooth failed, with the number the phone gave, or else its own text, or neither.
  const FaultDetail.bluetooth({this.code, this.text = ''}) : notMeshCore = false;

  final bool notMeshCore;
  final int? code;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is FaultDetail && other.notMeshCore == notMeshCore && other.code == code && other.text == text;

  @override
  int get hashCode => Object.hash(notMeshCore, code, text);

  @override
  String toString() => notMeshCore ? 'FaultDetail(not MeshCore)' : 'FaultDetail(Bluetooth, code $code, "$text")';
}

class LinkException implements Exception {
  const LinkException(this.fault, [this.detail = '', this.about]);
  final LinkFault fault;

  /// A line for a log and for a test, in English. No screen shows it when there is [about].
  final String detail;

  /// For the "Details" line of a fault with no plain words.
  final FaultDetail? about;

  @override
  String toString() => 'LinkException(${fault.name}${detail.isEmpty ? '' : ': $detail'})';
}

/// The state and fault bookkeeping every link shares.
abstract class LinkBase implements Link {
  final StreamController<LinkState> _states = StreamController<LinkState>.broadcast();
  final StreamController<Uint8List> _frames = StreamController<Uint8List>.broadcast();
  LinkState _state = LinkState.off;
  LinkFault? _fault;

  @override
  LinkState get state => _state;

  @override
  Stream<LinkState> get states => _states.stream;

  @override
  LinkFault? get fault => _fault;

  @override
  Stream<Uint8List> get frames => _frames.stream;

  @override
  bool get reconnectsItself => false;

  void setState(LinkState next, {LinkFault? fault}) {
    final before = _fault;
    _fault = next == LinkState.off ? fault : null;
    if (next == _state && _fault == before) return;
    _state = next;
    _states.add(next);
  }

  void deliver(Uint8List frame) => _frames.add(frame);

  void requireConnected() {
    if (_state != LinkState.connected) throw const LinkException(LinkFault.radioGone, 'not connected');
  }
}
