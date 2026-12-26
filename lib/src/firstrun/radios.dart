import 'dart:async';

import '../link/ble_link.dart';
import '../link/ble_radio.dart';
import '../link/connect_turns.dart';
import '../link/universal_ble_radio.dart';
import '../link/link.dart';
import '../link/usb_link.dart';
import '../../utils/usb_port_labels.dart';
import 'kept_radio.dart';

/// Where the first run gets radios and their links from. The phone's own is [Radios.phone]; the
/// tests pass a fake Bluetooth and scripted links.
class Radios {
  Radios({
    required this.bluetooth,
    required this.usbPorts,
    required this.usbLink,
    this.timer = Timer.new,
    this.scanTime = const Duration(seconds: 10),
  });

  factory Radios.phone() => Radios(bluetooth: UniversalBleRadio(), usbPorts: UsbLink.ports, usbLink: (port) => UsbLink(port));

  final BleRadio bluetooth;

  /// The serial ports with something plugged in, as the serial service labels them.
  final Future<List<String>> Function() usbPorts;
  final Link Function(String port) usbLink;
  final TimerFactory timer;

  /// How long one search for radios runs.
  final Duration scanTime;

  /// Shared by every Bluetooth link made here.
  final ConnectTurns _turns = ConnectTurns();

  BleScanner scanner() => BleScanner(bluetooth, timeout: scanTime);

  Link linkFor(KeptRadio radio) => switch (radio.kind) {
    RadioKind.bluetooth => BleLink(radio.id, radio: bluetooth, timer: timer, turns: _turns),
    RadioKind.usb => usbLink(radio.id),
  };

  /// The radio on the port the serial service labels [label].
  static KeptRadio onUsb(String label) =>
      KeptRadio(RadioKind.usb, normalizeUsbPortName(label), name: friendlyUsbPortName(label));
}

/// How well the phone hears a radio, in three steps. The number itself is never shown.
enum Signal { strong, good, weak }

/// [dbm] is the received signal strength a scan reports.
Signal signalOf(int dbm) {
  if (dbm >= -65) return Signal.strong;
  if (dbm >= -80) return Signal.good;
  return Signal.weak;
}
