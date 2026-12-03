import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';

void main() {
  test('open goes through connecting to connected, and says each change once', () async {
    final link = ScriptedLink();
    final seen = <LinkState>[];
    link.states.listen(seen.add);
    await link.open();
    await link.open();
    await pumpEventQueue();
    expect(seen, [LinkState.connecting, LinkState.connected, LinkState.connecting, LinkState.connected]);
    expect(link.fault, isNull);
  });

  test('a refused open ends off, with the reason, and throws it', () async {
    final link = ScriptedLink()..refuseOpen = LinkFault.pairingRefused;
    await expectLater(link.open(), throwsA(isA<LinkException>().having((e) => e.fault, 'fault', LinkFault.pairingRefused)));
    expect(link.state, LinkState.off);
    expect(link.fault, LinkFault.pairingRefused);
  });

  test('sending while off is refused and nothing is recorded', () async {
    final link = ScriptedLink();
    await expectLater(link.send(Uint8List.fromList([1])), throwsA(isA<LinkException>()));
    expect(link.sent, isEmpty);
  });

  test("the radio's answers and its own frames arrive in order", () async {
    final link = ScriptedLink()..onSend = (frame) => [[frame[0] + 1], [frame[0] + 2]];
    final got = <int>[];
    link.frames.listen((f) => got.add(f[0]));
    await link.open();
    await link.send(Uint8List.fromList([10]));
    link.fromRadio([99]);
    await pumpEventQueue();
    expect(got, [11, 12, 99]);
    expect(link.sent.single, [10]);
  });

  test('a radio that goes away leaves a fault; closing on purpose leaves none', () async {
    final link = ScriptedLink();
    await link.open();
    link.drop();
    expect(link.state, LinkState.off);
    expect(link.fault, LinkFault.radioGone);
    await link.open();
    expect(link.fault, isNull);
    await link.close();
    expect(link.state, LinkState.off);
    expect(link.fault, isNull);
  });
}
