import 'dart:async';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart' show buildDeviceQueryFrame;
import 'ble_faults.dart';
import 'ble_radio.dart';
import 'connect_turns.dart';
import 'link.dart';

typedef TimerFactory = Timer Function(Duration delay, void Function() run);

/// Finds radios. A scan ends by itself after [timeout], and at [stop]. Who connects to a radio that was
/// found stops it first; a link that connects again by itself leaves it running.
class BleScanner {
  BleScanner(this._radio, {this.timeout = const Duration(seconds: 10)});

  final BleRadio _radio;
  final Duration timeout;

  Stream<FoundRadio> get found => _radio.found;

  /// Throws [LinkException] when the phone cannot scan (Bluetooth off, permission missing).
  Future<void> start() async {
    try {
      _requireOn(await _radio.adapter());
      await _radio.startScan(timeout);
    } catch (error) {
      final fault = bleFault(error, bonded: false, settingUp: true);
      throw LinkException(fault.fault, fault.words, fault.about);
    }
  }

  Future<void> stop() => _radio.stopScan();
}

void _requireOn(BleAdapter adapter) {
  if (adapter == BleAdapter.off) throw const BleFailure(BleFailureKind.adapterOff);
  if (adapter == BleAdapter.unauthorized) throw const BleFailure(BleFailureKind.permission);
}

/// A radio over Bluetooth LE. One notification from the radio is one frame, and one frame to the radio
/// is one write: this transport has no framing of its own (USB has).
///
/// After a drop it connects again by itself, waiting [reconnectDelays] between tries: see there
/// for when the tries end and when they start again.
///
/// Links that share a [ConnectTurns] connect one at a time. One that waits for its turn is `connecting`;
/// the pause before a second try is not part of a turn.
class BleLink extends LinkBase {
  BleLink(
    this.radioId, {
    required BleRadio radio,
    TimerFactory timer = Timer.new,
    Future<void> Function(Duration)? pause,
    TimerFactory pairingTimer = Timer.new,
    ConnectTurns? turns,
  }) : _radio = radio,
       _newTimer = timer,
       _pause = pause ?? Future<void>.delayed,
       _newPairingTimer = pairingTimer,
       _turns = turns ?? ConnectTurns();

  /// The waits between tries to connect: 1, 2, 5, 10 and 30 seconds, and then 30 seconds again
  /// for as long as it takes. There is no last try. This is the one schedule of the app, and the
  /// one place that says it:
  ///
  /// - a Bluetooth link that dropped runs it by itself, from the first wait. A try that fails
  ///   takes the next wait; one that connects ends it, and the next drop starts at 1 second;
  /// - `StartConnect` runs the same waits around a link that could not be opened when the app
  ///   started, and around a USB link that dropped: a cable's radio is opened again when it is
  ///   plugged back in;
  /// - the tries end at [close], and at a fault only the person can mend: the pairing, the
  ///   permission, Bluetooth switched off;
  /// - Bluetooth switched on again starts them over, from 1 second;
  /// - nothing here knows whether the app is on the screen. The timers run in the app's process,
  ///   which the foreground service keeps alive with the screen off: the schedule is the same
  ///   there.
  static const List<Duration> reconnectDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ];

  /// What upstream asks for: room for the longest companion frame in one write.
  /// The wait before [open] tries a second time, after a first try that failed with [retriedCodes].
  static const Duration openRetryDelay = Duration(seconds: 2);

  /// Android's codes for a connect that timed out (147) or failed for no stated reason (133). Right
  /// after another app let go of the radio the first try often ends so and the second works: [open]
  /// tries once more by itself before it gives up.
  static const Set<int> retriedCodes = {133, 147};

  /// Statuses of a link that ended for the distance, the air or a radio switched off, not for the pairing.
  static const Set<int> lostCodes = {8, 21, 62, 133, 147};

  /// How long the rest of the story may come after the first word of a failed pairing.
  static const Duration dropReasonDelay = Duration(milliseconds: 500);

  static const int wantedMtu = 185;
  static const Duration connectTimeout = Duration(seconds: 15);

  /// How long a try may take when the phone holds no pairing for the radio yet, in place of
  /// [connectTimeout]: the phone asks for the PIN, and the person may first have to find that question
  /// among the phone's notifications (NEWCOMER-APP-48: a bond finished 28 s after the request). Android
  /// gives up on its own question after about 30 s; twice that lets a question that comes late still
  /// run its full time, and waiting longer buys nothing once the phone has given up itself.
  static const Duration pairingTimeout = Duration(seconds: 60);

  /// Bytes of each write that the link itself uses.
  static const int _writeOverhead = 3;

  final String radioId;
  final BleRadio _radio;
  final TimerFactory _newTimer;
  final Future<void> Function(Duration) _pause;
  final TimerFactory _newPairingTimer;
  final ConnectTurns _turns;
  final StreamController<bool> _pairingChanges = StreamController<bool>.broadcast();

  ConnectTurn? _turn;
  BleDevice? _device;
  StreamSubscription<BleAdapter>? _adapterSubscription;
  StreamSubscription<BleConnection>? _connectionSubscription;
  StreamSubscription<Uint8List>? _notifySubscription;
  Timer? _timer;
  String _words = '';
  FaultDetail? _about;
  int _mtu = 23;
  int _run = 0;
  int _tries = 0;
  bool _wanted = false;
  bool _bonded = false;
  bool _droppedInSetup = false;

  /// The try has come to the write that asks for the PIN.
  bool _askingByWrite = false;
  int? _dropCode;
  bool _pairing = false;
  Completer<void>? _pairingEnd;

  /// The sentence for [fault], or null when there is none.
  String? get faultWords => fault == null ? null : _words;

  /// The longest frame [send] takes on the link as it is now.
  int get maxFrame => _mtu - _writeOverhead;

  /// A try waits while the phone pairs with the radio for the first time: the person is asked for the PIN.
  bool get pairing => _pairing;

  /// Every change of [pairing].
  Stream<bool> get pairingChanges => _pairingChanges.stream;

  /// A try to reconnect is waiting.
  bool get reconnecting => _timer != null;

  @override
  bool get reconnectsItself => true;

  @override
  Future<void> open() async {
    if (state != LinkState.off) return;
    _wanted = true;
    _cancelTimer();
    _tries = 0;
    final fault = await _attempt(retry: true);
    if (fault == null) return;
    // Stopped from outside while connecting: by close(), or by Bluetooth being switched off.
    if (identical(fault, _closed) && this.fault != null) throw LinkException(this.fault!, _words, _about);
    throw LinkException(fault.fault, fault.words, fault.about);
  }

  static const BleFault _closed = BleFault(LinkFault.other, 'closed');

  /// One try to connect. Returns null when connected, the fault when not, [_closed] when [close] came first.
  /// With [retry], a first try that fails with one of [retriedCodes] is followed by a second after
  /// [openRetryDelay], and the link shows as connecting all the while.
  Future<BleFault?> _attempt({bool retry = false}) async {
    final run = ++_run;
    setState(LinkState.connecting);
    _droppedInSetup = false;
    _askingByWrite = false;
    _dropCode = null;
    _bonded = false;
    final turn = _turn = _turns.ask();
    try {
      await turn.come;
      _stillWanted(run);
      _adapterSubscription ??= _radio.adapterChanges.listen(_onAdapter);
      _requireOn(await _radio.adapter());
      _stillWanted(run);
      final device = _device = _radio.device(radioId);
      _bonded = await device.bonded();
      _stillWanted(run);
      if (_bonded) {
        await _setUp(device, () => _stillWanted(run));
      } else {
        await _whilePairing(device, run);
      }
      _stillWanted(run);
      if (_droppedInSetup) throw BleFailure(BleFailureKind.link, code: _dropCode);
      setState(LinkState.connected);
      return null;
    } catch (error) {
      if (run != _run) return _closed;
      // How the link ended says more than a failure without a code, but not more than one of these.
      const known = {BleFailureKind.pairing, BleFailureKind.adapterOff, BleFailureKind.permission};
      final cause = error is BleFailure && !known.contains(error.kind) && error.code == null && _droppedInSetup
          ? BleFailure(BleFailureKind.link, code: _dropCode)
          : error;
      final fault = bleFault(cause, bonded: _bonded, settingUp: true);
      await _letGo();
      if (run != _run) return _closed;
      if (retry && _retried(cause)) {
        turn.end();
        await _pause(openRetryDelay);
        if (run != _run) return _closed;
        return _attempt();
      }
      _fail(fault);
      return fault;
    } finally {
      turn.end();
    }
  }

  /// Connect, MTU, discover, subscribe, and on a first pairing one write. [check] throws when the try is over; with [limit] (a first
  /// pairing) every step that may wait for the PIN gets that much time.
  Future<void> _setUp(BleDevice device, void Function() check, {Duration? limit}) async {
    await device.connect(limit ?? connectTimeout);
    check();
    _connectionSubscription = device.connection.listen(_onConnection);
    try {
      _mtu = await device.requestMtu(wantedMtu);
    } on BleFailure {
      _mtu = device.mtu;
    }
    check();
    await device.discover(timeout: limit);
    check();
    _notifySubscription = device.notifications.listen(_onNotification);
    await device.subscribe(timeout: limit);
    check();
    // An nRF52 radio asks for the PIN at the subscription, an ESP32 one only at the first write
    // (SerialBLEInterface.cpp: the notifications are open, the write needs the pairing). So the first
    // write is made here too, inside the time for the PIN: it ends when the pairing is made. The query
    // for the version changes nothing in the radio, and a second answer to it is passed over.
    if (limit != null && !await device.bonded()) {
      check();
      _askingByWrite = true;
      await device.write(buildDeviceQueryFrame(), timeout: limit);
    }
  }

  /// Judges a failure at the write that asks for the PIN. The phone tells of the write, the pairing, the
  /// link's end and Bluetooth in no fixed order, so none of them is believed alone: after a short wait it is
  /// asked how things stand. Returns when the pairing was made after all (a link that ended is then the
  /// caller's to see), and throws why it was not.
  Future<void> _whyNotPaired(BleDevice device, int run) async {
    await _pause(dropReasonDelay);
    _stillWanted(run);
    _requireOn(await _radio.adapter());
    final made = await device.bonded();
    _stillWanted(run);
    if (made) {
      // The statuses of a refused pairing (5, 6, 22) cannot mean that any more.
      if (!lostCodes.contains(_dropCode)) _dropCode = null;
      return;
    }
    if (_droppedInSetup && lostCodes.contains(_dropCode)) throw BleFailure(BleFailureKind.link, code: _dropCode);
    throw const BleFailure(BleFailureKind.pairing);
  }

  /// [_setUp] while the phone pairs: it may take [pairingTimeout]. A pairing the phone reports as failed,
  /// or one not made by then, ends the try as a refused pairing. A link that is lost meanwhile ends it as
  /// what it was, a refused pairing or a radio out of reach ([_whyNotPaired]).
  Future<void> _whilePairing(BleDevice device, int run) async {
    final end = _pairingEnd = Completer<void>();
    var over = false;
    void unfinished() {
      if (!end.isCompleted) end.completeError(const BleFailure(BleFailureKind.pairing, text: 'pairing did not finish'));
    }

    final limit = _newPairingTimer(pairingTimeout, unfinished);
    final pairings = device.pairings.listen((made) {
      if (run != _run) return;
      made ? _setPairing(false) : unfinished();
    });
    _setPairing(true);
    try {
      await Future.any([
        _setUp(device, () {
          _stillWanted(run);
          if (over) throw const BleFailure(BleFailureKind.other, text: 'closed');
        }, limit: pairingTimeout),
        end.future,
      ]);
    } on BleFailure {
      if (!_askingByWrite || run != _run) rethrow;
      await _whyNotPaired(device, run);
    } finally {
      over = true;
      limit.cancel();
      if (identical(_pairingEnd, end)) _pairingEnd = null;
      unawaited(pairings.cancel());
      if (run == _run) _setPairing(false);
    }
  }

  void _setPairing(bool next) {
    if (next == _pairing) return;
    _pairing = next;
    _pairingChanges.add(next);
  }

  /// Ends a wait for a pairing at once, when the try is stopped from outside.
  void _stopPairing() {
    final end = _pairingEnd;
    _pairingEnd = null;
    _setPairing(false);
    if (end != null && !end.isCompleted) end.completeError(const BleFailure(BleFailureKind.other, text: 'closed'));
  }

  static bool _retried(Object cause) =>
      cause is BleFailure &&
      (cause.kind == BleFailureKind.link || cause.kind == BleFailureKind.gatt) &&
      retriedCodes.contains(cause.code);

  void _stillWanted(int run) {
    if (run != _run) throw const BleFailure(BleFailureKind.other, text: 'closed');
  }

  void _onConnection(BleConnection event) {
    if (event.connected) return;
    if (state == LinkState.connected) {
      _dropped(bleFault(BleFailure(BleFailureKind.link, code: event.code), bonded: _bonded, settingUp: false));
    } else {
      _droppedInSetup = true;
      _dropCode = event.code;
    }
  }

  /// A connected link ended without the app asking: off with [fault], and the tries start unless
  /// only the person can mend it.
  void _dropped(BleFault fault) {
    unawaited(_letGo());
    _fail(fault);
    if (!fault.needsPerson) _schedule();
  }

  void _onAdapter(BleAdapter adapter) {
    if (adapter == BleAdapter.on) {
      // Bluetooth is back, and it was the reason the link is off: the tries start over.
      if (state != LinkState.off || fault != LinkFault.bluetoothOff || _timer != null) return;
      _tries = 0;
      _schedule();
      return;
    }
    if (adapter != BleAdapter.off) return;
    if (state == LinkState.off && _timer == null) return;
    _run++;
    _stopPairing();
    _cancelTimer();
    unawaited(_stopTry());
    _fail(const BleFault(LinkFault.bluetoothOff, bluetoothOffWords));
  }

  void _onNotification(Uint8List frame) {
    if (frame.isNotEmpty) deliver(frame);
  }

  void _fail(BleFault fault) {
    _words = fault.words;
    _about = fault.about;
    setState(LinkState.off, fault: fault.fault);
  }

  void _schedule() {
    final delay = reconnectDelays[_tries < reconnectDelays.length ? _tries : reconnectDelays.length - 1];
    _tries++;
    _timer = _newTimer(delay, () async {
      _timer = null;
      final fault = await _attempt();
      if (fault == null) {
        _tries = 0;
      } else if (!identical(fault, _closed) && _wanted && !fault.needsPerson) {
        _schedule();
      }
    });
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// Ends the subscriptions and the connection of the try that is over.
  Future<void> _letGo() async {
    final connection = _connectionSubscription;
    final notify = _notifySubscription;
    final device = _device;
    _connectionSubscription = null;
    _notifySubscription = null;
    _device = null;
    await connection?.cancel();
    await notify?.cancel();
    await device?.disconnect();
  }

  @override
  Future<void> send(Uint8List frame) async {
    requireConnected();
    if (frame.length > maxFrame) {
      throw LinkException(LinkFault.other, 'A frame of ${frame.length} bytes does not fit in one write of $maxFrame.');
    }
    try {
      await _device!.write(frame);
    } on BleFailure catch (error) {
      final fault = bleFault(error, bonded: _bonded, settingUp: false);
      // A write that finds the connection gone is a drop, whether or not its event came: the link
      // goes off and the tries start, so the app never says "Connected" for a link that is gone
      // (NEWCOMER-APP-33). An operation refused on a live connection leaves the state alone.
      if (error.kind == BleFailureKind.link && state == LinkState.connected) _dropped(fault);
      throw LinkException(fault.fault, fault.words, fault.about);
    }
  }

  @override
  Future<void> close() async {
    _wanted = false;
    _run++;
    _stopPairing();
    _cancelTimer();
    final adapter = _adapterSubscription;
    _adapterSubscription = null;
    setState(LinkState.off);
    await adapter?.cancel();
    await _stopTry();
  }

  /// [_letGo] for a try stopped from outside, which also gives its turn to the next: a phone may take
  /// long to end the call the try is in.
  Future<void> _stopTry() async {
    final turn = _turn;
    try {
      await _letGo();
    } finally {
      turn?.end();
    }
  }
}
