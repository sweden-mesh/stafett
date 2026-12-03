import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/repeaters_heard.dart';
import 'package:stafett/src/radio/heard_packet.dart';

import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show announcement;

Uint8List bytes(List<int> b) => Uint8List.fromList(b);

/// An advert's payload: key, time, signature, flags (the type in the low 4 bits), name.
List<int> advert({int seed = 0x40, int type = 2}) => [...key(seed), ...u32(1700000000), ...List.filled(64, 0x11), 0x80 | type, 0x52];

void main() {
  var clock = DateTime.utc(2026, 12, 3, 12);
  late RepeatersHeard heard;

  setUp(() {
    clock = DateTime.utc(2026, 12, 3, 12);
    heard = RepeatersHeard(now: () => clock);
  });

  group('what is evidence of a repeater', () {
    test('a relayed flood: the last entry of its path', () {
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(path: [0x4c, 0xf4], payload: [1, 2]))), 'f4');
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(route: 0, path: [0x4c], payload: [1, 2]))), '4c');
    });

    test('a path of 2 or 3 bytes a hop gives the whole last entry', () {
      expect(
        RepeatersHeard.repeaterIn(bytes(heardFrame(pathLength: 0x42, path: [1, 2, 0xab, 0xcd], payload: [1]))),
        'abcd',
      );
      expect(
        RepeatersHeard.repeaterIn(bytes(heardFrame(pathLength: 0x81, path: [0x0a, 0x0b, 0x0c], payload: [1]))),
        '0a0b0c',
      );
    });

    test('the heard packet keeps the last hop, and none with no hops', () {
      expect(HeardPacket.tryParse(bytes(heardFrame(path: [1, 2, 3], payload: [9])))!.lastHop, [3]);
      final none = HeardPacket.tryParse(bytes(heardFrame(path: [], payload: [9, 8])))!;
      expect(none.lastHop, isEmpty);
      expect(none.payload, [9, 8]);
      expect(() => HeardPacket.tryParse(bytes(heardFrame(path: [1], payload: [9])))!.lastHop[0] = 0, throwsUnsupportedError);
    });

    test('a packet nobody sent on is none, and a direct packet is none though it has a path', () {
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(path: [], payload: [1, 2]))), isNull);
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(route: 2, path: [0x4c], payload: [1, 2]))), isNull);
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(route: 3, path: [0x4c], payload: [1, 2]))), isNull);
    });

    test('a repeater\'s own advert heard with no hop: the first 4 bytes of its key', () {
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(type: 4, path: [], payload: advert()))), '40414243');
    });

    test('an advert of a chat radio, a room or a sensor is none', () {
      for (final type in [1, 3, 4]) {
        expect(RepeatersHeard.repeaterIn(bytes(heardFrame(type: 4, path: [], payload: advert(type: type)))), isNull);
      }
    });

    test('an advert that is cut before its flags is none, and so is another packet type that long', () {
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(type: 4, path: [], payload: advert().sublist(0, 100)))), isNull);
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(type: 5, path: [], payload: advert()))), isNull);
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(type: 4, route: 2, path: [], payload: advert()))), isNull);
    });

    test('a relayed advert is evidence of the repeater that sent it on, not of the one it is about', () {
      expect(RepeatersHeard.repeaterIn(bytes(heardFrame(type: 4, path: [0x77], payload: advert()))), '77');
    });

    test('a region announcement: the repeater\'s 4 bytes', () {
      expect(RepeatersHeard.repeaterIn(bytes(announcement('jkp', repeater: 0xf4))), 'f4020304');
    });

    test('any other frame is none', () {
      expect(RepeatersHeard.repeaterIn(bytes([0x83])), isNull);
      expect(RepeatersHeard.repeaterIn(bytes([0x8E, 0, 0, 0, 0xD1, 0, 0, 0, 0, 1, 2, 3, 4, 0, 0, 1, 0x61])), isNull);
      expect(heard.take(bytes([0x83])), isFalse);
      expect(heard.count, 0);
    });
  });

  group('the count', () {
    test('is 0 with nothing heard, and there is nothing to wait for', () {
      expect(heard.count, 0);
      expect(heard.untilNextChange, isNull);
    });

    test('one repeater heard many times is one', () {
      for (var i = 0; i < 3; i++) {
        expect(heard.take(bytes(heardFrame(path: [0x4c], payload: [i]))), isTrue);
      }
      expect(heard.count, 1);
    });

    test('different repeaters are counted each', () {
      heard.take(bytes(heardFrame(path: [0x4c], payload: [1])));
      heard.take(bytes(heardFrame(path: [0x5a], payload: [1])));
      heard.take(bytes(announcement('jkp', repeater: 0xf4)));
      expect(heard.count, 3);
    });

    test('a repeater known by 1 byte and by 4 bytes that start with it is one, in either order', () {
      heard.take(bytes(heardFrame(path: [0xf4], payload: [1])));
      heard.take(bytes(announcement('jkp', repeater: 0xf4)));
      expect(heard.count, 1);
      final other = RepeatersHeard(now: () => clock);
      other.take(bytes(announcement('jkp', repeater: 0xf4)));
      other.take(bytes(heardFrame(path: [0xf4], payload: [1])));
      expect(other.count, 1);
    });

    test('two known by 4 bytes with the same first byte are two, and the 1 byte they share adds none', () {
      heard.take(bytes(heardFrame(type: 4, path: [], payload: advert(seed: 0xf4))));
      heard.take(bytes(announcement('jkp', repeater: 0xf4)));
      expect(heard.count, 2);
      heard.take(bytes(heardFrame(path: [0xf4], payload: [1])));
      expect(heard.count, 2);
    });

    test('bytes that are not the start of the other\'s are another repeater', () {
      heard.take(bytes(heardFrame(path: [0x02], payload: [1])));
      heard.take(bytes(announcement('jkp', repeater: 0xf4)));
      expect(heard.count, 2, reason: 'f4020304 holds 02, but does not start with it');
    });
  });

  group('the 30 minutes', () {
    test('a repeater counts until 30 minutes after it was last heard, and not at that moment', () {
      heard.take(bytes(heardFrame(path: [0x4c], payload: [1])));
      expect(heard.untilNextChange, const Duration(minutes: 30));
      clock = clock.add(const Duration(minutes: 29, seconds: 59));
      expect(heard.count, 1);
      expect(heard.untilNextChange, const Duration(seconds: 1));
      clock = clock.add(const Duration(seconds: 1));
      expect(heard.count, 0);
      expect(heard.untilNextChange, isNull);
    });

    test('hearing it again starts its 30 minutes anew', () {
      heard.take(bytes(heardFrame(path: [0x4c], payload: [1])));
      clock = clock.add(const Duration(minutes: 20));
      heard.take(bytes(heardFrame(path: [0x4c], payload: [2])));
      clock = clock.add(const Duration(minutes: 20));
      expect(heard.count, 1);
      expect(heard.untilNextChange, const Duration(minutes: 10));
    });

    test('the wait is for the one heard longest ago', () {
      heard.take(bytes(heardFrame(path: [0x4c], payload: [1])));
      clock = clock.add(const Duration(minutes: 10));
      heard.take(bytes(heardFrame(path: [0x5a], payload: [1])));
      expect(heard.untilNextChange, const Duration(minutes: 20));
      clock = clock.add(const Duration(minutes: 20));
      expect(heard.count, 1);
      expect(heard.untilNextChange, const Duration(minutes: 10));
    });

    test('with every repeater gone there is nothing to wait for, also when the count was not asked first', () {
      heard.take(bytes(heardFrame(path: [0x4c], payload: [1])));
      clock = clock.add(const Duration(minutes: 30));
      expect(heard.untilNextChange, isNull);
    });

    test('another window can be given', () {
      final short = RepeatersHeard(now: () => clock, window: const Duration(minutes: 5));
      short.take(bytes(heardFrame(path: [0x4c], payload: [1])));
      clock = clock.add(const Duration(minutes: 5));
      expect(short.count, 0);
    });
  });
}
