import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/bridge/command_list.dart';
import 'package:stafett/bridge/guarded_link.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';

const List<String> onTheList = [
  'ver', 'clock', 'gps', 'gps on', 'gps off', 'gps fix', 'gps nav', 'gps diag', 'gps fix_stats', 'gps period', 'gps firstfix',
  'gps period 0', 'gps period 99999', 'get name', 'get radio', 'get freq', 'get tx', 'get role', 'get gps', 'get lowbatt',
  'get quiet', 'get pos.round', 'get adc.multiplier', //
];

/// What transmits, what tells a secret, what changes the radio, and near misses of the list.
const List<String> notOnTheList = [
  '', ' ', 'advert', 'advert.zerohop', 'sos', 'sos clear', 'gps advert share', 'gps guard off', 'gps fence', 'gps ref', 'gps sync',
  'gps once', 'get wifi.pwd', 'get wifi.ssid', 'get prv.key', 'get guest.password', 'get bridge.secret', 'get lat', 'get lon', 'get posXround',
  'set name x', 'set tx 22', 'reboot', 'erase', 'password x', 'ver ', ' ver', 'VER', 'ver\n', 'ver\nadvert', 'ver\r', 'ver\u0000advert',
  'gps on;advert', 'gps on advert', 'gps  on', 'gps period -1', 'gps period 100000', 'gps period 1\n', 'gps period ١', 'interval 5', 'gps on\u2028advert', //
];

Uint8List console(String line) => Uint8List.fromList([66, ...utf8.encode(line)]);

void main() {
  test('the list is exact', () {
    expect([for (final text in onTheList) if (!commandAllowed(text)) text], isEmpty);
    expect([for (final text in notOnTheList) if (commandAllowed(text)) text], isEmpty);
  });

  test('the interval is 1 to 3600 seconds', () {
    expect(['interval 1', 'interval 3600', 'interval 0005'].map(intervalOf), [1, 3600, 5]);
    for (final text in ['interval 0', 'interval 3601', 'interval', 'interval -1', 'interval 5 ', 'interval 5\n', 'interval 1.5', 'ver', 'interval 99999']) {
      expect(intervalOf(text), isNull, reason: text);
    }
  });

  test('of all 256 kinds of frame only the three that begin a session go through, and the console with the list', () async {
    final radio = ScriptedLink();
    final link = GuardedLink(radio);
    await link.open();
    Future<bool> goes(List<int> frame) async {
      final before = radio.sent.length;
      try {
        await link.send(Uint8List.fromList(frame));
      } on LinkException {
        expect(radio.sent.length, before, reason: 'refused before the radio');
        return false;
      }
      expect(radio.sent.last, frame);
      return true;
    }

    final through = <int>[];
    for (var code = 0; code < 256; code++) {
      // With something after it that the console would take.
      if (await goes([code, ...ascii.encode('ver')])) through.add(code);
    }
    expect(through, [1, 6, 22, 66]);
    for (final text in onTheList) {
      expect(await goes(console(text)), isTrue, reason: text);
    }
    for (final text in notOnTheList) {
      expect(await goes(console(text)), isFalse, reason: text);
    }
    expect(await goes([]), isFalse);
    expect(await goes([66, 0xff, 0xfe]), isFalse);
  });

  test('all else is the link\'s own', () async {
    final radio = ScriptedLink();
    final link = GuardedLink(radio);
    final states = <LinkState>[], frames = <Uint8List>[];
    link.states.listen(states.add);
    link.frames.listen(frames.add);
    await link.open();
    radio.fromRadio([1, 2]);
    await pumpEventQueue();
    expect(link.state, LinkState.connected);
    expect(frames, [
      [1, 2],
    ]);
    radio.drop(LinkFault.outOfRange);
    expect((link.state, link.fault, link.reconnectsItself), (LinkState.off, LinkFault.outOfRange, radio.reconnectsItself));
    await link.open();
    await link.close();
    expect(radio.state, LinkState.off);
    await pumpEventQueue();
    expect(states, hasLength(6));
  });
}
