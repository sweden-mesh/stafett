import 'dart:async';

import '../app/app_state.dart';
import '../link/ble_link.dart';
import '../link/link.dart';

/// Opens the remembered radio's link when the app starts, and again while the radio is not found.
///
/// The rules:
/// - a try that fails because the radio is away (out of reach, gone, anything unnamed) is made
///   again after [delays], the last of which repeats;
/// - a failure the person has to act on (Bluetooth off, permission, pairing) ends the tries: the
///   status line says what to do;
/// - once the link is open the tries end. A Bluetooth link then reconnects by itself;
/// - [stop] ends the tries at once.
class StartConnect {
  StartConnect(this.app, {TimerFactory timer = Timer.new, this.delays = BleLink.reconnectDelays}) : _newTimer = timer;

  final AppState app;
  final List<Duration> delays;
  final TimerFactory _newTimer;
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

  void start() {
    if (_trying) return;
    _trying = true;
    _tries = 0;
    _try(++_run);
  }

  void stop() {
    _run++;
    _trying = false;
    _timer?.cancel();
    _timer = null;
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
      _try(run);
    });
  }
}
