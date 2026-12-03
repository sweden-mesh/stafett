import 'dart:typed_data';

import '../radio/heard_packet.dart';
import '../scope/region_announcement.dart';

/// The repeaters this radio heard itself, lately. It is what the status line counts.
///
/// What counts as hearing a repeater, from what the radio pushes to the app:
/// - a flooded packet that was sent on at least once (push 0x88 with a hop in its path). The last
///   entry of the path is the repeater whose transmission this radio received, known by the first 1
///   to 3 bytes of its key. This is the common evidence: any traffic a repeater passes on gives it;
/// - a repeater's own advert, heard with no hop (push 0x88, payload type 4, type "repeater" in the
///   advert's flags), known by the first 4 bytes of its key;
/// - a repeater's region announcement (push 0x8E, type 0xD0), known by the first 4 bytes of its key.
///
/// The three know a repeater by a different number of bytes. Two of them are taken for the same
/// repeater when one's bytes are the start of the other's. So two repeaters whose keys start with
/// the same byte count as one while both are known by that byte only: the count can be one short,
/// never too high.
///
/// A direct packet's path says where it is going, not who sent it, and is no evidence.
class RepeatersHeard {
  RepeatersHeard({required DateTime Function() now, this.window = const Duration(minutes: 30)}) : _now = now;

  /// The firmware's ADV_TYPE_REPEATER, in the low 4 bits of an advert's flags.
  static const int advertTypeRepeater = 2;

  /// Where an advert's flags are in its payload: after the key (32), the time (4), the signature (64).
  static const int advertFlagsOffset = 100;

  /// How long a repeater counts after it was last heard.
  final Duration window;

  final DateTime Function() _now;

  /// When each was last heard, by the bytes it is known by, in hex.
  final Map<String, DateTime> _last = {};

  /// The bytes, in hex, of the repeater that [frame] is evidence of. Null when it is none.
  static String? repeaterIn(Uint8List frame) {
    final announcement = RegionAnnouncement.fromPushFrame(frame);
    if (announcement != null) return announcement.repeater;
    final heard = HeardPacket.tryParse(frame);
    if (heard == null) return null;
    if (heard.isRelayed) return _hex(heard.lastHop);
    // With no hop, an advert was sent by the one it is about.
    final isOwnAdvert = heard.isFlood && heard.payloadType == HeardPacket.payloadAdvert;
    if (isOwnAdvert &&
        heard.payload.length > advertFlagsOffset &&
        heard.payload[advertFlagsOffset] & 0x0F == advertTypeRepeater) {
      return _hex(heard.payload.sublist(0, 4));
    }
    return null;
  }

  /// Takes a frame from the radio. True when it was evidence of a repeater.
  bool take(Uint8List frame) {
    final repeater = repeaterIn(frame);
    if (repeater == null) return false;
    _last[repeater] = _now();
    return true;
  }

  /// The repeaters heard within [window].
  int get count {
    _forget();
    final known = _last.keys.toList();
    return known.where((one) => !known.any((other) => other.length > one.length && other.startsWith(one))).length;
  }

  /// How long until the one heard longest ago leaves the window, which is the soonest [count] can
  /// change by time alone. Null when none is counted.
  Duration? get untilNextChange {
    _forget();
    if (_last.isEmpty) return null;
    final oldest = _last.values.reduce((a, b) => a.isBefore(b) ? a : b);
    return oldest.add(window).difference(_now());
  }

  void _forget() {
    final now = _now();
    _last.removeWhere((_, at) => now.difference(at) >= window);
  }

  static String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
