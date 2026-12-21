import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/heard_ways.dart';
import 'package:stafett/src/app/message_hops.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/heard_packet.dart';

import '../radio/support.dart';

Uint8List heard({int snr = 0, int rssi = 0xA6, int type = 5, int route = 1, List<int> path = const [0x4C, 0x5A], int? pathLength, List<int> payload = const [0x11, 0x22, 9, 9]}) =>
    Uint8List.fromList(heardFrame(snr: snr, rssi: rssi, type: type, route: route, path: path, pathLength: pathLength, payload: payload));

Contact radio(int seed, String name, {int type = 2, double lat = 0, double lon = 0}) => Contact.parse(
  Uint8List.fromList(contactFrame(seed: seed, name: name, type: type, lat: (lat * 1e6).round(), lon: (lon * 1e6).round())),
);

void main() {
  group('a heard packet', () {
    test('keeps every hop of its path, and how many bytes each is', () {
      final one = HeardPacket.tryParse(heard(path: [0x4C, 0x5A, 0x73]))!;
      expect(one.path, [0x4C, 0x5A, 0x73]);
      expect(one.bytesPerHop, 1);
      final two = HeardPacket.tryParse(heard(path: [1, 2, 3, 4], pathLength: 0x42))!;
      expect(two.path, [1, 2, 3, 4]);
      expect(two.bytesPerHop, 2);
      expect(two.hops, 2);
      expect(HeardPacket.tryParse(heard(path: []))!.path, isEmpty);
    });
  });

  group('the way of a message, from the packets heard', () {
    late DateTime now;
    late HeardWays ways;
    setUp(() {
      now = DateTime.utc(2026, 12, 4, 12);
      ways = HeardWays(now: () => now);
    });

    test('a group message gets the path of the packet with its group, its number of hops, heard just before', () {
      expect(ways.take(heard(path: [0x4C, 0x5A])), isTrue);
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11)?.path, [0x4C, 0x5A]);
    });

    test('the packet\'s SNR and RSSI come with its path: how this radio heard the message', () {
      ways.take(heard(snr: 25, rssi: 0xA6));
      ways.take(heard(snr: -14, rssi: 0x8C));
      final first = ways.claim(group: true, pathLength: 2, mark: 0x11)!;
      expect((first.snr, first.rssi), (6.25, -90));
      final second = ways.claim(group: true, pathLength: 2, mark: 0x11)!;
      expect((second.snr, second.rssi), (-3.5, -116), reason: 'below the noise: signed');
    });

    test('a private message is known by the sender\'s first key byte, the second byte of the packet', () {
      ways.take(heard(type: 2, path: [0x73], payload: [0xAA, 0x28, 1, 2]));
      expect(ways.claim(group: false, pathLength: 1, mark: 0xAA), isNull, reason: 'the first byte is the receiver');
      expect(ways.claim(group: false, pathLength: 1, mark: 0x28)?.path, [0x73]);
    });

    test('another group, another number of hops or the other kind does not fit', () {
      ways.take(heard(path: [0x4C, 0x5A]));
      expect(ways.claim(group: true, pathLength: 2, mark: 0x12), isNull);
      expect(ways.claim(group: true, pathLength: 3, mark: 0x11), isNull);
      expect(ways.claim(group: true, pathLength: 0x42, mark: 0x11), isNull, reason: 'two hops of two bytes is another length');
      expect(ways.claim(group: false, pathLength: 2, mark: 0x22), isNull);
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11), isNotNull, reason: 'none of the misses used it up');
    });

    test('a packet is given out once', () {
      ways.take(heard());
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11), isNotNull);
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11), isNull);
    });

    test('of several copies of a flood the first heard is the one: the radio kept that copy\'s message', () {
      ways.take(heard(path: [0x4C, 0x5A]));
      now = now.add(const Duration(seconds: 1));
      ways.take(heard(path: [0x73, 0x5A]));
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11)?.path, [0x4C, 0x5A]);
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11)?.path, [0x73, 0x5A]);
    });

    test('a packet heard longer ago than the window is not the message\'s', () {
      ways.take(heard());
      now = now.add(const Duration(seconds: 15));
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11), isNotNull, reason: 'at the window\'s edge it still counts');
      ways.take(heard());
      now = now.add(const Duration(seconds: 16));
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11), isNull);
    });

    test('what is no flooded text with a path is not kept', () {
      expect(ways.take(heard(path: [])), isFalse, reason: 'straight from the sender: there is no path to show');
      expect(ways.take(heard(route: 2)), isFalse, reason: 'a direct packet\'s path is where it is going');
      expect(ways.take(heard(type: 4)), isFalse, reason: 'an advert');
      expect(ways.take(heard(payload: [0x11])), isFalse);
      expect(ways.take(Uint8List.fromList([0x83, 1, 2, 3, 4, 5, 6])), isFalse);
      expect(ways.claim(group: true, pathLength: 2, mark: 0x11), isNull);
    });

    test('only the newest packets are remembered', () {
      final few = HeardWays(now: () => now, kept: 2);
      few.take(heard(path: [1, 1]));
      few.take(heard(path: [2, 2]));
      few.take(heard(path: [3, 3]));
      expect(few.claim(group: true, pathLength: 2, mark: 0x11)?.path, [2, 2]);
      expect(few.claim(group: true, pathLength: 2, mark: 0x11)?.path, [3, 3]);
      expect(few.claim(group: true, pathLength: 2, mark: 0x11), isNull);
    });
  });

  group('the radios a message passed, by name', () {
    final known = [radio(0x4C, 'Mast North'), radio(0x5A, 'Hill'), radio(0x5A, 'Harbour'), radio(0x90, 'Ada', type: 1), radio(0x73, 'Notice board', type: 3)];

    test('a hop is the radio whose key starts with its bytes', () {
      final hops = hopsOf(Uint8List.fromList([0x4C]), 1, known);
      expect(hops.single.id, '4C');
      expect(hops.single.names, ['Mast North']);
      expect(hops.single.isKnown, isTrue);
    });

    test('bytes that fit several radios name them all, in the order of the alphabet', () {
      final hop = hopsOf(Uint8List.fromList([0x5A]), 1, known).single;
      expect(hop.names, ['Harbour', 'Hill']);
      expect(hop.isUnsure, isTrue);
      expect(hop.isKnown, isFalse);
    });

    test('bytes that fit nobody the radio knows have no name', () {
      final hop = hopsOf(Uint8List.fromList([0x0E]), 1, known).single;
      expect(hop.id, '0E');
      expect(hop.names, isEmpty);
      expect(hop.isKnown, isFalse);
      expect(hop.isUnsure, isFalse);
    });

    test('a person\'s radio passes nothing on and is no hop; a room can be', () {
      expect(hopsOf(Uint8List.fromList([0x90]), 1, known).single.names, isEmpty);
      expect(hopsOf(Uint8List.fromList([0x73]), 1, known).single.names, ['Notice board']);
    });

    test('the hops come in the order the message took them, and more bytes tell two radios apart', () {
      final hops = hopsOf(Uint8List.fromList([0x4C, 0x5A]), 1, known);
      expect(hops.map((h) => h.id), ['4C', '5A']);
      // Both keys start 5A 5B: the test's keys count up from their first byte.
      expect(hopsOf(Uint8List.fromList([0x5A, 0x5B]), 2, known).single.names, ['Harbour', 'Hill']);
      expect(hopsOf(Uint8List.fromList([0x5A, 0x5C]), 2, known).single.names, isEmpty);
      expect(hopsOf(Uint8List.fromList([0x4C, 0x4D, 0x73, 0x74]), 2, known).map((h) => h.id), ['4C4D', '7374']);
    });

    test('a radio that says where it is has its position; one that says nothing has none', () {
      final here = [radio(0x10, 'With a place', lat: 57.0, lon: 14.0), radio(0x20, 'Without')];
      final hops = hopsOf(Uint8List.fromList([0x10, 0x20]), 1, here);
      expect(hops[0].radios.single.hasPosition, isTrue);
      expect(hops[0].radios.single.latitude, 57.0);
      expect(hops[0].radios.single.longitude, 14.0);
      expect(hops[1].radios.single.hasPosition, isFalse);
    });

    test('the distance is from the stop before, when that is one radio with a position', () {
      final here = [
        radio(0x10, 'First', lat: 57.0, lon: 14.0),
        radio(0x20, 'Near', lat: 57.0, lon: 14.5),
        radio(0x20, 'Far', lat: 55.0, lon: 14.0),
        radio(0x30, 'Third', lat: 57.0, lon: 14.6),
        radio(0x40, 'Fourth', lat: 57.1, lon: 14.6),
      ];
      final hops = hopsOf(Uint8List.fromList([0x10, 0x20, 0x30, 0x40]), 1, here);
      expect(hops[0].radios.single.kmFromBefore, isNull, reason: 'nothing is known of where the sender is');
      final near = hops[1].radios.firstWhere((r) => r.name == 'Near'), far = hops[1].radios.firstWhere((r) => r.name == 'Far');
      expect(near.kmFromBefore, closeTo(30.3, 0.1), reason: 'half a degree east at 57 north');
      expect(far.kmFromBefore, closeTo(222.4, 0.1), reason: 'two degrees south');
      expect(hops[2].radios.single.kmFromBefore, isNull, reason: 'the stop before is one of two: no place to measure from');
      expect(hops[3].radios.single.kmFromBefore, closeTo(11.1, 0.1));
    });

    test('no distance from a stop that gave no position, or to a radio that gave none', () {
      final here = [radio(0x10, 'No place'), radio(0x20, 'Second', lat: 57.0, lon: 14.0), radio(0x30, 'Third')];
      final hops = hopsOf(Uint8List.fromList([0x10, 0x20, 0x30]), 1, here);
      expect(hops[1].radios.single.kmFromBefore, isNull);
      expect(hops[2].radios.single.kmFromBefore, isNull);
    });

    test('bytes that are no whole number of hops are no path', () {
      expect(hopsOf(Uint8List.fromList([1, 2, 3]), 2, known), isEmpty);
      expect(hopsOf(Uint8List.fromList([1]), 0, known), isEmpty);
      expect(hopsOf(Uint8List(0), 1, known), isEmpty);
    });
  });
}
