import 'dart:typed_data';

import 'link.dart';

/// A link with no radio behind it: a test says what "the radio" answers. Used by the session's tests
/// and by nothing in the shipped app.
class ScriptedLink extends LinkBase {
  /// Every frame the app sent, oldest first.
  final List<Uint8List> sent = [];

  /// Called for each frame the app sends; what it returns is delivered as the radio's frames.
  Iterable<List<int>> Function(Uint8List frame)? onSend;

  /// When set, [open] fails with it.
  LinkFault? refuseOpen;

  @override
  Future<void> open() async {
    setState(LinkState.connecting);
    if (refuseOpen != null) {
      setState(LinkState.off, fault: refuseOpen);
      throw LinkException(refuseOpen!);
    }
    setState(LinkState.connected);
  }

  @override
  Future<void> send(Uint8List frame) async {
    requireConnected();
    sent.add(frame);
    for (final answer in onSend?.call(frame) ?? const <List<int>>[]) {
      fromRadio(answer);
    }
  }

  /// The radio sends a frame by itself.
  void fromRadio(List<int> frame) => deliver(Uint8List.fromList(frame));

  /// The radio goes away.
  void drop([LinkFault fault = LinkFault.radioGone]) => setState(LinkState.off, fault: fault);

  @override
  Future<void> close() async => setState(LinkState.off);
}
