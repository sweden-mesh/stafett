import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../connector/meshcore_uuids.dart';
import '../../utils/platform_info.dart';
import 'ble_radio.dart';

/// The phone's Bluetooth through flutter_blue_plus. Thin on purpose: every decision is in BleLink and
/// `bleFault`, which are tested with a fake; this file only translates.
class FbpBleRadio implements BleRadio {
  @override
  Future<BleAdapter> adapter() =>
      adapterChanges.first.timeout(const Duration(seconds: 5), onTimeout: () => BleAdapter.off);

  @override
  Stream<BleAdapter> get adapterChanges => FlutterBluePlus.adapterState
      .where((s) => s != BluetoothAdapterState.unknown && s != BluetoothAdapterState.turningOn)
      .map(
        (s) => switch (s) {
          BluetoothAdapterState.on => BleAdapter.on,
          BluetoothAdapterState.unauthorized => BleAdapter.unauthorized,
          _ => BleAdapter.off,
        },
      );

  @override
  Stream<FoundRadio> get found => FlutterBluePlus.onScanResults
      .expand((results) => results)
      .map(
        (r) => FoundRadio(
          id: r.device.remoteId.str,
          name: r.advertisementData.advName.isNotEmpty ? r.advertisementData.advName : r.device.platformName,
          signal: r.rssi,
        ),
      );

  /// By service, as upstream scans: every MeshCore firmware advertises it, whatever name it uses.
  /// The location-services check is off because the scan is declared `neverForLocation`.
  @override
  Future<void> startScan(Duration timeout) => _translated(
    () => FlutterBluePlus.startScan(
      withServices: [Guid(MeshCoreUuids.service)],
      timeout: timeout,
      androidScanMode: AndroidScanMode.lowLatency,
      androidCheckLocationServices: false,
    ),
  );

  @override
  Future<void> stopScan() async {
    if (!FlutterBluePlus.isScanningNow) return;
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }

  @override
  BleDevice device(String id) => _FbpDevice(BluetoothDevice.fromId(id));
}

class _FbpDevice implements BleDevice {
  _FbpDevice(this._device);

  final BluetoothDevice _device;
  BluetoothCharacteristic? _toRadio;
  BluetoothCharacteristic? _fromRadio;

  @override
  Future<bool> bonded() async {
    if (!PlatformInfo.isAndroid) return false;
    try {
      return await _device.bondState.first == BluetoothBondState.bonded;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> connect(Duration timeout) =>
      _translated(() => _device.connect(license: License.nonprofit, timeout: timeout, mtu: null), _device);

  @override
  Future<void> disconnect() async {
    try {
      await _device.disconnect(queue: false);
    } catch (_) {}
  }

  @override
  int get mtu => _device.mtuNow;

  @override
  Future<int> requestMtu(int wanted) async =>
      PlatformInfo.isAndroid ? await _translated(() => _device.requestMtu(wanted), _device) : _device.mtuNow;

  @override
  Future<void> discover() async {
    final services = await _translated(() => _device.discoverServices(), _device);
    for (final service in services.where((s) => s.uuid == Guid(MeshCoreUuids.service))) {
      for (final characteristic in service.characteristics) {
        if (characteristic.uuid == Guid(MeshCoreUuids.rxCharacteristic)) _toRadio = characteristic;
        if (characteristic.uuid == Guid(MeshCoreUuids.txCharacteristic)) _fromRadio = characteristic;
      }
    }
    if (_toRadio == null || _fromRadio == null) throw const BleFailure(BleFailureKind.notMeshCore);
  }

  @override
  Future<void> subscribe() => _translated(() => _fromRadio!.setNotifyValue(true), _device);

  @override
  Stream<Uint8List> get notifications => _fromRadio!.onValueReceived.map(Uint8List.fromList);

  /// Without response when the radio offers it, as upstream writes.
  @override
  Future<void> write(Uint8List bytes) => _translated(
    () => _toRadio!.write(bytes, withoutResponse: _toRadio!.properties.writeWithoutResponse),
    _device,
  );

  @override
  Stream<BleConnection> get connection => _device.connectionState.map(
    (s) => s == BluetoothConnectionState.connected
        ? const BleConnection.up()
        : BleConnection.down(_device.disconnectReason?.code),
  );
}

Future<T> _translated<T>(Future<T> Function() call, [BluetoothDevice? device]) async {
  try {
    return await call();
  } on FlutterBluePlusException catch (e) {
    throw _failure(e, device);
  } on PlatformException catch (e) {
    final text = '${e.code}: ${e.message}';
    throw BleFailure(text.contains('ermission') ? BleFailureKind.permission : BleFailureKind.other, text: text);
  } on TimeoutException {
    throw const BleFailure(BleFailureKind.timeout);
  }
}

BleFailure _failure(FlutterBluePlusException e, BluetoothDevice? device) {
  final text = '${e.function}: ${e.description}';
  final code = e.code;
  if (e.platform == ErrorPlatform.fbp && code != null && code >= 0 && code < FbpErrorCode.values.length) {
    return switch (FbpErrorCode.values[code]) {
      FbpErrorCode.timeout => const BleFailure(BleFailureKind.timeout),
      FbpErrorCode.adapterIsOff => const BleFailure(BleFailureKind.adapterOff),
      FbpErrorCode.createBondFailed => const BleFailure(BleFailureKind.pairing),
      FbpErrorCode.deviceIsDisconnected => BleFailure(BleFailureKind.link, code: device?.disconnectReason?.code),
      FbpErrorCode.serviceNotFound || FbpErrorCode.characteristicNotFound => const BleFailure(BleFailureKind.notMeshCore),
      _ => BleFailure(BleFailureKind.other, text: text),
    };
  }
  if (e.platform != ErrorPlatform.android) return BleFailure(BleFailureKind.other, text: text);
  return BleFailure(e.function == 'connect' ? BleFailureKind.link : BleFailureKind.gatt, code: code, text: text);
}
