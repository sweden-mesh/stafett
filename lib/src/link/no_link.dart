import 'dart:typed_data';

import 'link.dart';

/// The link of an app that has no radio chosen yet: always off, and it cannot be opened. The first
/// run puts a Bluetooth or USB link in its place.
class NoLink extends LinkBase {
  @override
  Future<void> open() async => throw const LinkException(LinkFault.other, 'no radio is chosen');

  @override
  Future<void> send(Uint8List frame) async => requireConnected();

  @override
  Future<void> close() async {}
}
