import 'dart:async';
import 'dart:typed_data';

import 'link.dart';

/// The link to whichever radio the owner chose, or to none. The app is built on this one link; the
/// first run puts a Bluetooth or USB link behind it, and may put another there later.
///
/// With no radio chosen it is off and cannot be opened. With one, it is that radio's link: the
/// same state, fault, frames and changes.
class ChosenLink implements Link {
  final StreamController<LinkState> _states = StreamController<LinkState>.broadcast(sync: true);
  final StreamController<Uint8List> _frames = StreamController<Uint8List>.broadcast(sync: true);
  Link? _link;
  StreamSubscription<LinkState>? _stateSubscription;
  StreamSubscription<Uint8List>? _frameSubscription;
  final StreamController<void> _choices = StreamController<void>.broadcast();

  /// A radio was chosen.
  bool get hasRadio => _link != null;

  int _choice = 0;

  /// The chosen radio's own link.
  Link? get chosen => _link;

  /// One event after every [choose], whatever was chosen.
  Stream<void> get choices => _choices.stream;

  /// Closes the link in use and puts [link] in its place; null for no radio. The new link is not
  /// opened here. When another is chosen before the old one has closed, that choice stands and [link] is
  /// left out.
  Future<void> choose(Link? link) async {
    final choice = ++_choice;
    final old = _link;
    final wasOff = state == LinkState.off;
    await _stateSubscription?.cancel();
    await _frameSubscription?.cancel();
    _stateSubscription = null;
    _frameSubscription = null;
    _link = null;
    if (!wasOff) _states.add(LinkState.off);
    await old?.close();
    if (choice != _choice) return;
    _link = link;
    _choices.add(null);
    if (link == null) return;
    _stateSubscription = link.states.listen(_states.add);
    _frameSubscription = link.frames.listen(_frames.add);
    if (link.state != LinkState.off) _states.add(link.state);
  }

  @override
  LinkState get state => _link?.state ?? LinkState.off;

  @override
  Stream<LinkState> get states => _states.stream;

  @override
  LinkFault? get fault => _link?.fault;

  @override
  Stream<Uint8List> get frames => _frames.stream;

  @override
  bool get reconnectsItself => _link?.reconnectsItself ?? false;

  @override
  Future<void> open() async {
    final link = _link;
    if (link == null) throw const LinkException(LinkFault.other, 'no radio is chosen');
    await link.open();
  }

  @override
  Future<void> send(Uint8List frame) async {
    final link = _link;
    if (link == null) throw const LinkException(LinkFault.radioGone, 'not connected');
    await link.send(frame);
  }

  @override
  Future<void> close() async => _link?.close();
}
