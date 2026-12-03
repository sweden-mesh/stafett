import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/ble_faults.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';

BleFault of(BleFailureKind kind, {int? code, bool bonded = false, bool settingUp = true, String text = ''}) =>
    bleFault(BleFailure(kind, code: code, text: text), bonded: bonded, settingUp: settingUp);

void main() {
  group('a connection that failed or ended', () {
    test('8, 62 and 133 are a radio out of range or not found', () {
      for (final code in [8, 62, 133]) {
        final fault = of(BleFailureKind.link, code: code);
        expect(fault.fault, LinkFault.outOfRange, reason: '$code');
        expect(fault.words, 'The radio was not found. It may be switched off or too far away.');
      }
    });

    test('19 and 21 are the radio dropping the link', () {
      for (final code in [19, 21]) {
        final fault = of(BleFailureKind.link, code: code);
        expect(fault.fault, LinkFault.radioGone, reason: '$code');
        expect(fault.words, 'The radio dropped the link.');
      }
    });

    test('a drop with no code is the radio dropping the link', () {
      expect(of(BleFailureKind.link).fault, LinkFault.radioGone);
    });

    test('5 and 6 are a refused pairing when the phone had none', () {
      for (final code in [5, 6]) {
        final fault = of(BleFailureKind.link, code: code);
        expect(fault.fault, LinkFault.pairingRefused, reason: '$code');
        expect(fault.words, contains('PIN'));
      }
    });

    test('5 and 6 are a stale bond when the phone had a pairing, and the words say how to clear it', () {
      for (final code in [5, 6]) {
        final fault = of(BleFailureKind.link, code: code, bonded: true);
        expect(fault.fault, LinkFault.staleBond, reason: '$code');
        expect(fault.words, contains('Remove the radio from the phone\'s Bluetooth settings and pair again.'));
      }
    });

    test('22 while setting up is the pairing: refused without a bond, stale with one', () {
      expect(of(BleFailureKind.link, code: 22).fault, LinkFault.pairingRefused);
      expect(of(BleFailureKind.link, code: 22, bonded: true).fault, LinkFault.staleBond);
    });

    test('22 on a link in use is a dropped link, bond or not', () {
      expect(of(BleFailureKind.link, code: 22, settingUp: false).fault, LinkFault.radioGone);
      expect(of(BleFailureKind.link, code: 22, settingUp: false, bonded: true).fault, LinkFault.radioGone);
    });

    test('an unknown code keeps its number in the words', () {
      final fault = of(BleFailureKind.link, code: 59);
      expect(fault.fault, LinkFault.other);
      expect(fault.words, 'Bluetooth failed (code 59).');
    });

    test('15 is not a pairing code on a connection', () {
      expect(of(BleFailureKind.link, code: 15).fault, LinkFault.other);
    });
  });

  group('an operation that failed', () {
    test('5, 8, 15 and 137 are the pairing', () {
      for (final code in [5, 8, 15, 137]) {
        expect(of(BleFailureKind.gatt, code: code).fault, LinkFault.pairingRefused, reason: '$code');
        expect(of(BleFailureKind.gatt, code: code, bonded: true).fault, LinkFault.staleBond, reason: '$code');
      }
    });

    test('133 is a radio out of range', () {
      expect(of(BleFailureKind.gatt, code: 133).fault, LinkFault.outOfRange);
    });

    test('19 and 22 mean nothing here, and keep their number', () {
      for (final code in [19, 22]) {
        final fault = of(BleFailureKind.gatt, code: code);
        expect(fault.fault, LinkFault.other, reason: '$code');
        expect(fault.words, contains('code $code'));
      }
    });
  });

  test('the other kinds', () {
    expect(of(BleFailureKind.timeout).fault, LinkFault.outOfRange);
    expect(of(BleFailureKind.adapterOff).fault, LinkFault.bluetoothOff);
    expect(of(BleFailureKind.adapterOff).words, 'Bluetooth is switched off on the phone.');
    expect(of(BleFailureKind.permission).fault, LinkFault.permissionMissing);
    expect(of(BleFailureKind.permission).words, contains('not allowed to use Bluetooth'));
    expect(of(BleFailureKind.pairing).fault, LinkFault.pairingRefused);
    expect(of(BleFailureKind.pairing, bonded: true).fault, LinkFault.staleBond);
    expect(of(BleFailureKind.notMeshCore).fault, LinkFault.other);
    expect(of(BleFailureKind.notMeshCore).words, contains('MeshCore'));
    expect(of(BleFailureKind.other, text: 'startScan: busy').words, 'Bluetooth failed: startScan: busy');
    expect(of(BleFailureKind.other).words, 'Bluetooth failed.');
    expect(bleFault(StateError('x'), bonded: false, settingUp: true).fault, LinkFault.other);
  });

  test('a fault with no plain words says what it is in values, for the screens to put in words', () {
    expect(of(BleFailureKind.notMeshCore).about, const FaultDetail.notMeshCore());
    expect(of(BleFailureKind.link, code: 59).about, const FaultDetail.bluetooth(code: 59));
    expect(of(BleFailureKind.other, text: 'startScan: busy').about, const FaultDetail.bluetooth(text: 'startScan: busy'));
    expect(of(BleFailureKind.other).about, const FaultDetail.bluetooth());
    expect(bleFault(StateError('x'), bonded: false, settingUp: true).about, const FaultDetail.bluetooth(text: 'Bad state: x'));
    // A fault that has plain words needs none.
    expect(of(BleFailureKind.timeout).about, isNull);
    expect(of(BleFailureKind.pairing).about, isNull);
    expect(of(BleFailureKind.adapterOff).about, isNull);
  });

  test('only the faults a person has to act on stop the retries', () {
    final stops = {
      for (final fault in LinkFault.values) fault: BleFault(fault, '').needsPerson,
    };
    expect(stops, {
      LinkFault.outOfRange: false,
      LinkFault.pairingRefused: true,
      LinkFault.staleBond: true,
      LinkFault.bluetoothOff: true,
      LinkFault.permissionMissing: true,
      LinkFault.radioGone: false,
      LinkFault.other: false,
    });
  });
}
