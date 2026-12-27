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

  /// Counts what was asked for, so that an [open] knows when something else was asked for meanwhile.
  int _run = 0;

  /// The latest [open] that is not over.
  Future<void>? _opening;

  /// Opening can take as long as Android asks the person for the permission. When [close] comes meanwhile, the
  /// port is closed as soon as it is open. The service has one connection, so the next open waits for that.
  @override
  Future<void> open() async {
    if (state != LinkState.off) return;
    final run = ++_run, before = _opening, over = Completer<void>();
    _opening = over.future;
    setState(LinkState.connecting);
    try {
      await before;
      _stillWanted(run);
      final present = [for (final label in await _service.listPorts()) normalizeUsbPortName(label)];
      await _service.connect(portName: portToOpen(portName, present));
      if (run != _run) await _service.disconnect();
      _stillWanted(run);
    } catch (error) {
      if (run == _run) setState(LinkState.off, fault: LinkFault.other);
      throw LinkException(LinkFault.other, '$error');
    } finally {
      over.complete();
    }
    _subscription = _service.frameStream.listen(
      deliver,
      onError: (Object _) => _gone(),
      onDone: _gone,
    );
    setState(LinkState.connected);
  }

  void _stillWanted(int run) {
    if (run != _run) throw StateError('closed');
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
    _run++;
    await _subscription?.cancel();
    _subscription = null;
    await _service.disconnect();
    setState(LinkState.off);
  }
}
