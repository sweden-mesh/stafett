import 'dart:async';
import 'dart:typed_data';

import '../../services/usb_serial_service.dart';
import '../../utils/usb_port_labels.dart';
import 'link.dart';

/// The port to open for a radio remembered on [remembered], when the phone has [present] plugged
/// in (ports by their names, without the labels' descriptions). A radio that is plugged in again
/// may get another port name from the phone, so when exactly one port is there, that one is the
/// radio, whatever it is called. With none, or several, the remembered name is tried.
String portToOpen(String remembered, List<String> present) =>
    present.length == 1 ? present.single : remembered;

/// A radio on a USB cable, over upstream's serial service (which frames and unframes).
///
/// It does not reconnect by itself. After the cable is pulled the link is off with the fault
/// "radio gone", and `StartConnect` opens it again on the app's one schedule
/// (`BleLink.reconnectDelays`) until the radio is back.
class UsbLink extends LinkBase {
  UsbLink(this.portName, {UsbSerialService? service}) : _service = service ?? UsbSerialService();

  final String portName;
  final UsbSerialService _service;
  StreamSubscription<Uint8List>? _subscription;

  static Future<List<String>> ports() => UsbSerialService().listPorts();

  @override
  Future<void> open() async {
    setState(LinkState.connecting);
    try {
      final present = [for (final label in await _service.listPorts()) normalizeUsbPortName(label)];
      await _service.connect(portName: portToOpen(portName, present));
    } catch (error) {
      setState(LinkState.off, fault: LinkFault.other);
      throw LinkException(LinkFault.other, '$error');
    }
    _subscription = _service.frameStream.listen(
      deliver,
      onError: (Object _) => _gone(),
      onDone: _gone,
    );
    setState(LinkState.connected);
  }

  void _gone() {
    if (state == LinkState.off) return;
    _subscription?.cancel();
    _subscription = null;
    // The serial service is let go of, so that the next open finds it free.
    unawaited(_service.disconnect().catchError((Object _) {}));
    setState(LinkState.off, fault: LinkFault.radioGone);
  }

  @override
  Future<void> send(Uint8List frame) async {
    requireConnected();
    try {
      await _service.write(frame);
    } catch (error) {
      throw LinkException(LinkFault.radioGone, '$error');
    }
  }

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    _subscription = null;
    await _service.disconnect();
    setState(LinkState.off);
  }
}
