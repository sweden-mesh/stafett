import 'dart:async';

import '../app/app_state.dart';
import '../link/ble_link.dart';
import '../link/link.dart';

/// Opens the remembered radio's link when the app starts, again while the radio is not found, and
/// again after a link that does not reconnect by itself has dropped.
///
/// The rules:
/// - a try that fails because the radio is away (out of reach, gone, anything unnamed) is made
///   again after [delays], the last of which repeats: there is no last try. The schedule is
///   [BleLink.reconnectDelays], which says all of it;
/// - a failure the person has to act on (Bluetooth off, permission, pairing) ends the tries: the
///   status line says what to do;
/// - once the link is open the tries end. A Bluetooth link then reconnects by itself;
/// - a link that does not ([Link.reconnectsItself], a USB cable's) and goes off by a fault the
///   person need not act on is tried again from the first wait: the radio is opened when it is
///   plugged back in;
/// - a link that is not off when [start] is called is left as it is, and watched, unless a "Disconnect" is on its
///   way: it is opened after that;
/// - [stop] ends the tries and the watching at once.
class StartConnect {
  StartConnect(this.app, {TimerFactory timer = Timer.new, this.delays = BleLink.reconnectDelays}) : _newTimer = timer;

  final AppState app;
  final List<Duration> delays;
  final TimerFactory _newTimer;
  StreamSubscription<LinkState>? _watch;
  Timer? _timer;
  int _run = 0;
  int _tries = 0;

  /// A try is running or waiting.
  bool get trying => _trying;
  bool _trying = false;

  static bool needsPerson(LinkFault fault) =>
      fault == LinkFault.pairingRefused ||
      fault == LinkFault.staleBond ||
      fault == LinkFault.bluetoothOff ||
      fault == LinkFault.permissionMissing;

  /// Whether a link that is [state] with [fault] is opened again from here.
  static bool reopens(LinkState state, LinkFault? fault, {required bool reconnectsItself}) =>
      state == LinkState.off && fault != null && !needsPerson(fault) && !reconnectsItself;

  void start() {
    _watch ??= app.link.states.listen((_) => _dropped());
    // "Disconnect" in the notification came while a try waited: that try is over, and this is a new start.
    if (_timer != null && app.heldByYou) {
      _timer!.cancel();
      _timer = null;
      _trying = false;
    }
    if (_trying || app.link.state != LinkState.off && !app.isLeaving) return;
    _begin();
  }

  void stop() {
    _run++;
    _trying = false;
    _timer?.cancel();
    _timer = null;
    _watch?.cancel();
    _watch = null;
  }

  void _begin() {
    _trying = true;
    _tries = 0;
    _try(++_run);
  }

  void _dropped() {
    final link = app.link;
    if (_trying || app.heldByYou || !reopens(link.state, link.fault, reconnectsItself: link.reconnectsItself)) return;
    _begin();
  }

  Future<void> _try(int run) async {
    LinkFault? fault;
    try {
      await app.connect();
    } on LinkException catch (error) {
      fault = error.fault;
    }
    if (run != _run) return;
    if (fault == null || needsPerson(fault)) {
      _trying = false;
      return;
    }
    final delay = delays[_tries < delays.length ? _tries : delays.length - 1];
    _tries++;
    _timer = _newTimer(delay, () {
      _timer = null;
      // "Disconnect" in the notification can come between two tries.
      if (app.heldByYou) {
        _trying = false;
        return;
      }
      _try(run);
    });
  }
}
