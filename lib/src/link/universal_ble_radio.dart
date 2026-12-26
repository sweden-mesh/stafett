import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:universal_ble/universal_ble.dart' as ub;

import '../../connector/meshcore_uuids.dart';
import 'ble_radio.dart';

/// The phone's Bluetooth through universal_ble. Thin on purpose: every decision is in BleLink and
/// `bleFault`, which are tested with a fake; this file only translates.

/// How every link is opened: on Android the link is closed when its Flutter engine goes away.
final ub.ConnectionPlatformConfig connectConfig =
    ub.ConnectionPlatformConfig(android: ub.AndroidConnectionOptions(closeGattOnDetach: true));

class UniversalBleRadio implements BleRadio {
  Timer? _scanEnd;

  @override
  Future<BleAdapter> adapter() async {
    try {
      return _adapter(await ub.UniversalBle.getBluetoothAvailabilityState().timeout(const Duration(seconds: 5))) ??
          BleAdapter.off;
    } catch (_) {
      return BleAdapter.off;
    }
  }

  @override
  Stream<BleAdapter> get adapterChanges =>
      ub.UniversalBle.availabilityStream.map(_adapter).where((s) => s != null).cast<BleAdapter>();

  @override
  Stream<FoundRadio> get found => ub.UniversalBle.scanStream.map(
    (d) => FoundRadio(id: d.deviceId, name: d.name ?? d.rawName ?? '', signal: d.rssi ?? -127),
  );

  /// By service, as upstream scans: every MeshCore firmware advertises it, whatever name it uses.
  /// The package has no scan timeout of its own, so the end is timed here.
  @override
  Future<void> startScan(Duration timeout) async {
    _scanEnd?.cancel();
    await _translated(
      () => ub.UniversalBle.startScan(
        scanFilter: ub.ScanFilter(withServices: [MeshCoreUuids.service]),
        platformConfig: ub.PlatformConfig(
          android: ub.AndroidOptions(scanMode: ub.AndroidScanMode.lowLatency, requestLocationPermission: false),
        ),
      ),
    );
    _scanEnd = Timer(timeout, stopScan);
  }

  @override
  Future<void> stopScan() async {
    _scanEnd?.cancel();
    _scanEnd = null;
    try {
      if (await ub.UniversalBle.isScanning()) await ub.UniversalBle.stopScan();
    } catch (_) {}
  }

  @override
  BleDevice device(String id) => _UniversalDevice(id);
}

/// Null for a state that is on its way to another one.
BleAdapter? _adapter(ub.AvailabilityState state) => switch (state) {
  ub.AvailabilityState.poweredOn => BleAdapter.on,
  ub.AvailabilityState.unauthorized => BleAdapter.unauthorized,
  ub.AvailabilityState.unknown || ub.AvailabilityState.resetting => null,
  _ => BleAdapter.off,
};

class _UniversalDevice implements BleDevice {
  _UniversalDevice(this._id);

  final String _id;
  bool _withoutResponse = false;
  int _mtu = 23;

  /// The phone's status of the last time the link went down: what a failed call is judged by.
  int? _downCode;
  StreamSubscription<ub.BleConnectionChange>? _watch;

  void _watchLink() {
    _watch ??= ub.UniversalBle.connectionChangeStream(_id).listen((change) {
      _downCode = change.isConnected ? null : change.nativeErrorCode;
    });
  }

  /// Read from the phone's own list of pairings: no connection is made and nothing is sent.
  @override
  Future<bool> bonded() async {
    try {
      // Its own queue: the answer is wanted while a write waits for the PIN, and that write holds the
      // radio's queue until it ends.
      return await ub.UniversalBle.isPaired(_id, queueId: 'bonded $_id') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> connect(Duration timeout) {
    _watchLink();
    _downCode = null;
    // Closed with the Flutter engine: Back ends the screen and its engine while the process lives on,
    // and a link left open there holds the radio after Disconnect in the next engine (NEWCOMER-APP-32).
    return _translated(() => ub.UniversalBle.connect(_id, timeout: timeout, platformConfig: connectConfig),
        connecting: true, down: () => _downCode);
  }

  @override
  Future<void> disconnect() async {
    try {
      await ub.UniversalBle.disconnect(_id);
    } catch (_) {}
  }

  @override
  int get mtu => _mtu;

  @override
  Future<int> requestMtu(int wanted) async =>
      _mtu = await _translated(() => ub.UniversalBle.requestMtu(_id, wanted), down: () => _downCode);

  @override
  Future<void> discover({Duration? timeout}) async {
    final services =
        await _translated(() => ub.UniversalBle.discoverServices(_id, timeout: timeout), down: () => _downCode);
    bool same(String a, String b) => ub.BleUuidParser.compareStrings(a, b);
    var toRadio = false, fromRadio = false;
    for (final service in services.where((s) => same(s.uuid, MeshCoreUuids.service))) {
      for (final characteristic in service.characteristics) {
        if (same(characteristic.uuid, MeshCoreUuids.rxCharacteristic)) {
          toRadio = true;
          _withoutResponse = characteristic.properties.contains(ub.CharacteristicProperty.writeWithoutResponse);
        }
        if (same(characteristic.uuid, MeshCoreUuids.txCharacteristic)) fromRadio = true;
      }
    }
    if (!toRadio || !fromRadio) throw const BleFailure(BleFailureKind.notMeshCore);
  }

  @override
  Future<void> subscribe({Duration? timeout}) => _translated(
    () => ub.UniversalBle.subscribeNotifications(
      _id,
      MeshCoreUuids.service,
      MeshCoreUuids.txCharacteristic,
      timeout: timeout,
    ),
    down: () => _downCode,
  );

  /// The package reports the end of a pairing only (made, or failed), not its start.
  @override
  Stream<bool> get pairings => ub.UniversalBle.pairingStateStream(_id);

  @override
  Stream<Uint8List> get notifications =>
      ub.UniversalBle.characteristicValueStream(_id, MeshCoreUuids.txCharacteristic, serviceId: MeshCoreUuids.service);

  /// Without response when the radio offers it, as upstream writes.
  @override
  Future<void> write(Uint8List bytes, {Duration? timeout}) => _translated(
    () => ub.UniversalBle.write(
      _id,
      MeshCoreUuids.service,
      MeshCoreUuids.rxCharacteristic,
      bytes,
      withoutResponse: _withoutResponse,
      timeout: timeout,
    ),
    down: () => _downCode,
  );

  @override
  Stream<BleConnection> get connection => ub.UniversalBle.connectionChangeStream(_id).map(
    (change) => change.isConnected ? const BleConnection.up() : BleConnection.down(change.nativeErrorCode),
  );
}

Future<T> _translated<T>(Future<T> Function() call, {bool connecting = false, int? Function()? down}) async {
  try {
    return await call();
  } on ub.UniversalBleException catch (e) {
    throw universalFailure(e.code, e.message, connecting: connecting, downCode: down?.call());
  } on PlatformException catch (e) {
    final text = '${e.code}: ${e.message}';
    throw BleFailure(text.contains('ermission') ? BleFailureKind.permission : BleFailureKind.other, text: text);
  } on TimeoutException {
    throw const BleFailure(BleFailureKind.timeout);
  }
}

/// What the package's error means to BleLink. [downCode] is the phone's status of the link's end, when
/// there was one; [connecting] says the failed call was the connect itself.
BleFailure universalFailure(ub.UniversalBleErrorCode code, String message, {bool connecting = false, int? downCode}) {
  switch (code) {
    case ub.UniversalBleErrorCode.connectionTimeout:
    case ub.UniversalBleErrorCode.operationTimeout:
      // A connect that the phone itself ended has a status: that says more than "it took too long".
      return downCode == null ? const BleFailure(BleFailureKind.timeout) : BleFailure(BleFailureKind.link, code: downCode);
    case ub.UniversalBleErrorCode.bluetoothNotAvailable:
    case ub.UniversalBleErrorCode.bluetoothNotEnabled:
      return const BleFailure(BleFailureKind.adapterOff);
    case ub.UniversalBleErrorCode.bluetoothNotAllowed:
    case ub.UniversalBleErrorCode.bluetoothUnauthorized:
    case ub.UniversalBleErrorCode.accessDenied:
      return const BleFailure(BleFailureKind.permission);
    case ub.UniversalBleErrorCode.notPaired:
    case ub.UniversalBleErrorCode.pairingFailed:
    case ub.UniversalBleErrorCode.pairingCancelled:
    case ub.UniversalBleErrorCode.pairingTimeout:
    case ub.UniversalBleErrorCode.pairingNotAllowed:
    case ub.UniversalBleErrorCode.authenticationFailure:
    case ub.UniversalBleErrorCode.insufficientAuthentication:
    case ub.UniversalBleErrorCode.insufficientAuthorization:
    case ub.UniversalBleErrorCode.insufficientEncryption:
    case ub.UniversalBleErrorCode.insufficientKeySize:
    case ub.UniversalBleErrorCode.protectionLevelNotMet:
      return const BleFailure(BleFailureKind.pairing);
    case ub.UniversalBleErrorCode.serviceNotFound:
    case ub.UniversalBleErrorCode.characteristicNotFound:
      return const BleFailure(BleFailureKind.notMeshCore);
    case ub.UniversalBleErrorCode.deviceDisconnected:
    case ub.UniversalBleErrorCode.connectionFailed:
    case ub.UniversalBleErrorCode.connectionRejected:
    case ub.UniversalBleErrorCode.connectionLimitExceeded:
    case ub.UniversalBleErrorCode.connectionTerminated:
      return BleFailure(BleFailureKind.link, code: downCode, text: message);
    default:
      if (connecting) return BleFailure(BleFailureKind.link, code: downCode, text: message);
      return BleFailure(BleFailureKind.other, text: '${code.name}: $message');
  }
}
