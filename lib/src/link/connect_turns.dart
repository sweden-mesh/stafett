import 'dart:async';

/// Lets one Bluetooth link at a time make its connection: a phone that sets up two at once fails one of
/// them, or both. Links that are up are not counted, only the tries to connect.
class ConnectTurns {
  final List<ConnectTurn> _asked = [];

  /// A turn, after those asked for earlier.
  ConnectTurn ask() {
    final turn = ConnectTurn._(this);
    _asked.add(turn);
    _next();
    return turn;
  }

  void _next() {
    if (_asked.isNotEmpty && _asked.first.waiting) _asked.first._come.complete(true);
  }
}

class ConnectTurn {
  ConnectTurn._(this._turns);

  final ConnectTurns _turns;
  final Completer<bool> _come = Completer<bool>();

  bool get waiting => !_come.isCompleted;

  /// True when it is this one's turn, false when [end] came first.
  Future<bool> get come => _come.future;

  /// Gives the turn to the next, or the place in the line up. Nothing happens the second time.
  void end() {
    _turns._asked.remove(this);
    if (waiting) _come.complete(false);
    _turns._next();
  }
}
