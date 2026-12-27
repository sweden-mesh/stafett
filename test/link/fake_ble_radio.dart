import 'dart:async';
import 'dart:typed_data';

import 'package:stafett/src/link/ble_radio.dart';

/// A phone's Bluetooth with nothing behind it: the test says what each call does.
class FakeBleRadio implements BleRadio {
  BleAdapter adapterNow = BleAdapter.on;
  bool scanning = false;

  /// Holds the start of a search until it completes, when set.
  Completer<void>? scanGate;

  /// Holds the end of a search until it completes, when set.
  Completer<void>? stopGate;
  Object? scanError;
  Duration? scanTimeout;

  /// Every call made on the radio and its devices, oldest first.
  final List<String> calls = [];
  final Map<String, FakeBleDevice> devices = {};
  final Set<MultiStreamController<BleAdapter>> adapterListeners = {};
  final StreamController<FoundRadio> _found = StreamController<FoundRadio>.broadcast();

  FakeBleDevice radio(String id) => devices.putIfAbsent(id, () => FakeBleDevice(calls));

  void switchAdapter(BleAdapter next) {
    adapterNow = next;
    for (final listener in adapterListeners.toList()) {
      listener.add(next);
    }
  }

  void see(FoundRadio radio) => _found.add(radio);

  @override
  Future<BleAdapter> adapter() async => adapterNow;

  @override
  Stream<BleAdapter> get adapterChanges => Stream.multi((controller) {
    adapterListeners.add(controller);
    controller.onCancel = () => adapterListeners.remove(controller);
  });

  @override
  Stream<FoundRadio> get found => _found.stream;

  @override
  Future<void> startScan(Duration timeout) async {
    calls.add('startScan');
    await scanGate?.future;
    if (scanError != null) throw scanError!;
    scanTimeout = timeout;
    scanning = true;
  }

  @override
  Future<void> stopScan() async {
    calls.add('stopScan');
    await stopGate?.future;
    scanning = false;
  }

  @override
  BleDevice device(String id) => radio(id);
}

class FakeBleDevice implements BleDevice {
  FakeBleDevice(this.calls);

  final List<String> calls;
  bool isBonded = false;
  bool connected = false;

  /// How many times it was asked to connect.
  int connectCalls = 0;
  int agreedMtu = 185;
  int? askedMtu;
  Duration? connectTimeout, discoverTimeout, subscribeTimeout, writeTimeout;

  /// When set, connect takes this long, and fails as a timeout when its limit is shorter: for fake time.
  Duration? connectTakes;

  /// Set to make the next call of that kind fail; it stays until cleared.
  Object? connectError, mtuError, discoverError, subscribeError, writeError;

  /// When set, connect waits for it.
  Completer<void>? connectGate;

  /// When set, a write waits for it: an ESP32 radio, whose first write waits for the PIN.
  Completer<void>? writeGate;

  /// Runs inside subscribe, before it returns: for things that happen while the phone asks for the PIN.
  void Function()? duringSubscribe;

  final List<Uint8List> written = [];
  final Set<MultiStreamController<Uint8List>> notificationListeners = {};
  final Set<MultiStreamController<BleConnection>> connectionListeners = {};
  final StreamController<bool> _pairings = StreamController<bool>.broadcast(sync: true);

  /// The phone reports the end of a pairing: made, or failed.
  void paired(bool made) {
    if (made) isBonded = true;
    _pairings.add(made);
  }

  @override
  Stream<bool> get pairings => _pairings.stream;

  /// The radio notifies.
  void notify(List<int> bytes) {
    for (final listener in notificationListeners.toList()) {
      listener.add(Uint8List.fromList(bytes));
    }
  }

  /// The connection ends without the app asking.
  void drop([int? code]) {
    connected = false;
    for (final listener in connectionListeners.toList()) {
      listener.add(BleConnection.down(code));
    }
  }

  @override
  Future<bool> bonded() async => isBonded;

  @override
  Future<void> connect(Duration timeout) async {
    calls.add('connect');
    connectTimeout = timeout;
    final takes = connectTakes;
    if (takes != null) {
      await Future<void>.delayed(takes < timeout ? takes : timeout);
      if (takes >= timeout) throw const BleFailure(BleFailureKind.timeout);
    }
    connectCalls++;
    await connectGate?.future;
    if (connectError != null) throw connectError!;
    connected = true;
  }

  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    connected = false;
  }

  @override
  int mtu = 23;

  @override
  Future<int> requestMtu(int wanted) async {
    calls.add('requestMtu');
    askedMtu = wanted;
    if (mtuError != null) throw mtuError!;
    return mtu = agreedMtu;
  }

  @override
  Future<void> discover({Duration? timeout}) async {
    calls.add('discover');
    discoverTimeout = timeout;
    if (discoverError != null) throw discoverError!;
  }

  @override
  Future<void> subscribe({Duration? timeout}) async {
    calls.add('subscribe');
    subscribeTimeout = timeout;
    duringSubscribe?.call();
    if (subscribeError != null) throw subscribeError!;
  }

  @override
  Stream<Uint8List> get notifications => Stream.multi((controller) {
    notificationListeners.add(controller);
    controller.onCancel = () => notificationListeners.remove(controller);
  });

  @override
  Future<void> write(Uint8List bytes, {Duration? timeout}) async {
    calls.add('write');
    writeTimeout = timeout;
    await writeGate?.future;
    if (writeError != null) throw writeError!;
    written.add(bytes);
  }

  @override
  Stream<BleConnection> get connection => Stream.multi((controller) {
    connectionListeners.add(controller);
    controller.onCancel = () => connectionListeners.remove(controller);
    controller.add(connected ? const BleConnection.up() : const BleConnection.down());
  });
}

/// Timers that run when the test says so.
class FakeTimers {
  /// Every delay asked for, oldest first.
  final List<Duration> asked = [];
  final List<FakeTimer> made = [];

  Timer call(Duration delay, void Function() run) {
    asked.add(delay);
    final timer = FakeTimer(run);
    made.add(timer);
    return timer;
  }

  int get waiting => made.where((t) => t.isActive).length;

  /// Lets the one waiting timer run out.
  void fire() {
    final timer = made.singleWhere((t) => t.isActive);
    timer.isActive = false;
    timer.run();
  }
}

class FakeTimer implements Timer {
  FakeTimer(this.run);
  final void Function() run;

  @override
  bool isActive = true;

  @override
  int get tick => 0;

  @override
  void cancel() => isActive = false;
}
