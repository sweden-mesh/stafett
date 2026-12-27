import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/services/usb_serial_service.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/usb_link.dart';

/// The serial service as it behaves on Android: one connection, and a close that comes while the phone is
/// still asking for the permission does not call the opening back.
class Service implements UsbSerialService {
  List<String> present = ['usb1 - Radio - n/a'];
  final asking = <Completer<void>>[];
  bool asks = true;
  bool open = false;
  Completer<void>? closing;
  final log = <String>[];
  StreamController<Uint8List> frames = StreamController<Uint8List>.broadcast();

  @override
  Future<List<String>> listPorts() async => present;

  @override
  Future<void> connect({required String portName, int baudRate = 115200}) async {
    if (open) throw StateError('USB serial transport is already active');
    log.add('connect $portName');
    if (asks) {
      final answer = Completer<void>();
      asking.add(answer);
      await answer.future;
    }
    open = true;
  }

  @override
  Future<void> disconnect() async {
    log.add('disconnect');
    await closing?.future;
    open = false;
  }

  @override
  Stream<Uint8List> get frameStream => frames.stream;

  @override
  Future<void> write(Uint8List data) async => open ? log.add('write $data') : throw StateError('not open');

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Service service;
  late UsbLink link;

  setUp(() {
    service = Service();
    link = UsbLink('usb1', service: service);
  });

  Matcher fails(LinkFault fault) => throwsA(isA<LinkException>().having((error) => error.fault, 'fault', fault));

  test('opens, sends, receives and closes', () async {
    service.asks = false;
    await link.open();
    expect(link.state, LinkState.connected);
    final frame = link.frames.first;
    service.frames.add(Uint8List.fromList([5]));
    expect(await frame, [5]);
    await link.send(Uint8List.fromList([1]));
    await link.close();
    expect((link.state, link.fault, service.open), (LinkState.off, null, false));
    expect(service.log, ['connect usb1', 'write [1]', 'disconnect']);
  });

  test('a port that cannot be opened leaves it off with a fault', () async {
    final opening = expectLater(link.open(), fails(LinkFault.other));
    await pumpEventQueue();
    expect(link.state, LinkState.connecting);
    service.asking.single.completeError(StateError('no permission'));
    await opening;
    expect((link.state, link.fault), (LinkState.off, LinkFault.other));
  });

  test('a cable that is pulled out leaves it off as gone, and lets go of the port', () async {
    service.asks = false;
    await link.open();
    service.frames.addError(StateError('gone'));
    await pumpEventQueue();
    expect((link.state, link.fault, service.open), (LinkState.off, LinkFault.radioGone, false));
    await expectLater(link.send(Uint8List(1)), fails(LinkFault.radioGone));
  });

  test('closed while it opens, it stays closed when the phone has opened it', () async {
    final opening = expectLater(link.open(), fails(LinkFault.other));
    await pumpEventQueue();
    await link.close();
    expect((link.state, link.fault), (LinkState.off, null));
    service.asking.single.complete();
    await opening;
    expect((link.state, link.fault, service.open), (LinkState.off, null, false));
    expect(service.frames.hasListener, isFalse);
  });

  test('closed while it opens, a port that then fails says nothing', () async {
    final opening = expectLater(link.open(), fails(LinkFault.other));
    await pumpEventQueue();
    await link.close();
    service.asking.single.completeError(StateError('no'));
    await opening;
    expect((link.state, link.fault), (LinkState.off, null));
  });

  test('opened again after such a close, it waits for the first to end and is open once', () async {
    final first = expectLater(link.open(), fails(LinkFault.other));
    await pumpEventQueue();
    await link.close();
    final second = link.open();
    await pumpEventQueue();
    expect((link.state, service.asking.length), (LinkState.connecting, 1));
    service.asks = false;
    service.asking.single.complete();
    await first;
    await second;
    expect((link.state, link.fault, service.open), (LinkState.connected, null, true));
    expect(service.log, ['connect usb1', 'disconnect', 'disconnect', 'connect usb1']);
  });

  test('opened again while the port is still closing, it does not end as closed', () async {
    service.asks = false;
    await link.open();
    service.closing = Completer();
    final closed = link.close();
    await pumpEventQueue();
    service
      ..open = false
      ..asks = true;
    final opening = link.open();
    await pumpEventQueue();
    service.closing!.complete();
    await closed;
    expect(link.state, LinkState.connecting);
    service.asking.single.complete();
    await opening;
    expect(link.state, LinkState.connected);
  });

  test('closed while it waits for the first, it asks for no port', () async {
    final first = expectLater(link.open(), fails(LinkFault.other));
    await pumpEventQueue();
    await link.close();
    final second = expectLater(link.open(), fails(LinkFault.other));
    await link.close();
    service.asking.single.complete();
    await first;
    await second;
    expect((link.state, service.open, service.asking.length), (LinkState.off, false, 1));
  });
}
