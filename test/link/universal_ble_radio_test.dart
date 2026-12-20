import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/ble_faults.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/universal_ble_radio.dart';
import 'package:universal_ble/universal_ble.dart' show UniversalBleErrorCode;

void main() {
  test('every link is closed with its Flutter engine on Android (NEWCOMER-APP-32)', () {
    // Back ends the engine while the process lives on; a link left open there held the radio after
    // Disconnect in the next engine (phone test 2026-12-20: two GATT holders, one closed).
    expect(connectConfig.android?.closeGattOnDetach, isTrue);
  });

  const e = UniversalBleErrorCode.values;
  BleFailure of(UniversalBleErrorCode code, {bool connecting = false, int? down}) =>
      universalFailure(code, 'words', connecting: connecting, downCode: down);

  group('what the Bluetooth package reports, as BleLink reads it', () {
    test('a refused pairing in any of its names is a pairing failure', () {
      for (final code in [
        UniversalBleErrorCode.notPaired,
        UniversalBleErrorCode.pairingFailed,
        UniversalBleErrorCode.pairingCancelled,
        UniversalBleErrorCode.pairingTimeout,
        UniversalBleErrorCode.pairingNotAllowed,
        UniversalBleErrorCode.authenticationFailure,
        UniversalBleErrorCode.insufficientAuthentication,
        UniversalBleErrorCode.insufficientAuthorization,
        UniversalBleErrorCode.insufficientEncryption,
        UniversalBleErrorCode.insufficientKeySize,
        UniversalBleErrorCode.protectionLevelNotMet,
      ]) {
        expect(of(code).kind, BleFailureKind.pairing, reason: code.name);
      }
    });

    test('with a pairing the phone still holds, that is the radio that no longer knows this phone', () {
      final failure = of(UniversalBleErrorCode.insufficientAuthentication);
      expect(bleFault(failure, bonded: true, settingUp: true).fault, LinkFault.staleBond);
      expect(bleFault(failure, bonded: false, settingUp: true).fault, LinkFault.pairingRefused);
    });

    test('Bluetooth off, and not allowed', () {
      expect(of(UniversalBleErrorCode.bluetoothNotEnabled).kind, BleFailureKind.adapterOff);
      expect(of(UniversalBleErrorCode.bluetoothNotAvailable).kind, BleFailureKind.adapterOff);
      for (final code in [UniversalBleErrorCode.bluetoothNotAllowed, UniversalBleErrorCode.bluetoothUnauthorized, UniversalBleErrorCode.accessDenied]) {
        expect(of(code).kind, BleFailureKind.permission, reason: code.name);
      }
    });

    test('a radio without the MeshCore service or its characteristics is not a MeshCore radio', () {
      expect(of(UniversalBleErrorCode.serviceNotFound).kind, BleFailureKind.notMeshCore);
      expect(of(UniversalBleErrorCode.characteristicNotFound).kind, BleFailureKind.notMeshCore);
    });

    test('a link that ended carries the phone\'s status of its end', () {
      for (final code in [
        UniversalBleErrorCode.deviceDisconnected,
        UniversalBleErrorCode.connectionFailed,
        UniversalBleErrorCode.connectionRejected,
        UniversalBleErrorCode.connectionLimitExceeded,
        UniversalBleErrorCode.connectionTerminated,
      ]) {
        final failure = of(code, down: 19);
        expect(failure.kind, BleFailureKind.link, reason: code.name);
        expect(failure.code, 19, reason: code.name);
      }
      expect(of(UniversalBleErrorCode.deviceDisconnected).code, isNull);
    });

    test('a timeout is a timeout, unless the phone gave the link\'s end a status', () {
      expect(of(UniversalBleErrorCode.connectionTimeout).kind, BleFailureKind.timeout);
      expect(of(UniversalBleErrorCode.operationTimeout).kind, BleFailureKind.timeout);
      final ended = of(UniversalBleErrorCode.connectionTimeout, down: 22);
      expect(ended.kind, BleFailureKind.link);
      expect(ended.code, 22);
      expect(bleFault(ended, bonded: true, settingUp: true).fault, LinkFault.staleBond, reason: 'the phone gave up on pairing');
    });

    test('anything else: a failed connect is a link failure, another call keeps the package\'s name for the report', () {
      final connect = of(UniversalBleErrorCode.failed, connecting: true, down: 133);
      expect(connect.kind, BleFailureKind.link);
      expect(connect.code, 133);
      final other = of(UniversalBleErrorCode.writeFailed);
      expect(other.kind, BleFailureKind.other);
      expect(other.text, 'writeFailed: words');
    });

    test('every code of the package maps to something', () {
      for (final code in e) {
        expect(() => of(code), returnsNormally, reason: code.name);
      }
    });
  });
}
