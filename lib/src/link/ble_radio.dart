import 'dart:async';
import 'dart:typed_data';

/// The phone's Bluetooth as BleLink needs it, and nothing more. The real one is `UniversalBleRadio`
/// (the only file that knows the Bluetooth package); the tests have a fake.
abstract class BleRadio {
  Future<BleAdapter> adapter();

  /// Every later change of the phone's Bluetooth switch or permission.
  Stream<BleAdapter> get adapterChanges;

  /// Radios seen by a running scan, one event per sighting (the same radio comes again as its signal changes).
  Stream<FoundRadio> get found;

  /// Scans for radios that advertise the MeshCore service. Ends by itself after [timeout].
  Future<void> startScan(Duration timeout);

  /// Stops a scan; does nothing when none runs.
  Future<void> stopScan();

  BleDevice device(String id);
}

enum BleAdapter { on, off, unauthorized }

class FoundRadio {
  const FoundRadio({required this.id, required this.name, required this.signal});

  /// What the phone calls the radio (an address on Android); [BleRadio.device] takes it.
  final String id;
  final String name;

  /// Received signal strength in dBm.
  final int signal;
}

/// One radio. The calls are made in this order: connect, requestMtu, discover, subscribe; then write.
abstract class BleDevice {
  /// Whether the phone holds a pairing for this radio.
  Future<bool> bonded();

  Future<void> connect(Duration timeout);

  /// Never throws.
  Future<void> disconnect();

  /// The size the link has now.
  int get mtu;

  /// Asks for a larger size and returns what was agreed.
  Future<int> requestMtu(int wanted);

  /// Finds the MeshCore service and its two characteristics. [timeout] null: the phone's own limit.
  Future<void> discover({Duration? timeout});

  /// Turns notifications on. This is where a phone asks for the PIN of an nRF52 radio. [timeout] null: the phone's own limit.
  Future<void> subscribe({Duration? timeout});

  /// How each pairing the phone makes with this radio ends: true when it was made, false when it failed.
  Stream<bool> get pairings;

  /// What the radio notifies, one event per notification.
  Stream<Uint8List> get notifications;

  /// One write to the radio, without response when the radio allows it. This is where a phone asks for
  /// the PIN of an ESP32 radio, and the write ends after the answer. [timeout] null: the phone's own limit.
  Future<void> write(Uint8List bytes, {Duration? timeout});

  /// Connected or not, with the phone's reason code when it is not.
  Stream<BleConnection> get connection;
}

class BleConnection {
  const BleConnection.up() : connected = true, code = null;
  const BleConnection.down([this.code]) : connected = false;
  final bool connected;
  final int? code;
}

enum BleFailureKind {
  /// The connection failed or ended; [BleFailure.code] is the phone's link status (Android: an HCI code, or 133).
  link,

  /// An operation on a live connection failed; [BleFailure.code] is the GATT status.
  gatt,
  timeout,
  adapterOff,
  permission,
  pairing,
  notMeshCore,
  other,
}

class BleFailure implements Exception {
  const BleFailure(this.kind, {this.code, this.text = ''});
  final BleFailureKind kind;
  final int? code;
  final String text;

  @override
  String toString() => 'BleFailure(${kind.name}${code == null ? '' : ' $code'}${text.isEmpty ? '' : ': $text'})';
}
