import 'dart:async';
import 'dart:typed_data';

import '../../services/usb_serial_service.dart';
import 'link.dart';

/// A radio on a USB cable, over upstream's serial service (which frames and unframes).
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
      await _service.connect(portName: portName);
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
    setState(LinkState.off, fault: LinkFault.radioGone);
  }

  @override
  Future<void> send(Uint8List frame) async {
    requireConnected();
    await _service.write(frame);
  }

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    _subscription = null;
    await _service.disconnect();
    setState(LinkState.off);
  }
}
