import 'dart:async';
import 'dart:typed_data';

enum LinkState { off, connecting, connected }

/// Why a link is off, in words the app can show. Null while it is not off, or was closed on purpose.
enum LinkFault { outOfRange, pairingRefused, staleBond, bluetoothOff, permissionMissing, radioGone, other }

/// A byte pipe to one radio: whole companion frames in, whole frames out. Bluetooth and USB are links;
/// everything above (the session, the scope engine, the screens) sees only this.
abstract class Link {
  LinkState get state;

  /// Every change of [state], and nothing else.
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

class LinkException implements Exception {
  const LinkException(this.fault, [this.detail = '']);
  final LinkFault fault;
  final String detail;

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
    _fault = next == LinkState.off ? fault : null;
    if (next == _state) return;
    _state = next;
    _states.add(next);
  }

  void deliver(Uint8List frame) => _frames.add(frame);

  void requireConnected() {
    if (_state != LinkState.connected) throw const LinkException(LinkFault.radioGone, 'not connected');
  }
}
