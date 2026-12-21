import 'dart:typed_data';

import '../radio/heard_packet.dart';

/// The paths of the text packets this radio heard lately, kept until the message each one carried
/// arrives. A message frame says only how many radios passed it on; the packet the radio reports
/// beside it (push 0x88) holds which ones.
///
/// A packet and a message are taken for the same thing when the packet was heard at most [window]
/// before the message came, is of the message's kind, has the same number of hops, and has the
/// message's first byte: a group's hash, or the sender's first key byte for a private message.
/// The oldest such packet is taken: a flood arrives over several paths, and the radio keeps the
/// message of the first copy. Each packet is given out once.
///
/// It is evidence, not proof: a message that waited in the radio while the app was away has no
/// packet here, and gets no path.
/// What [HeardWays.claim] gives: the path of the packet that carried a message, and how strongly
/// this radio heard that packet (SNR in dB, RSSI in dBm, as the push gave them).
typedef HeardWay = ({Uint8List path, double snr, int rssi});

class HeardWays {
  HeardWays({
    required DateTime Function() now,
    this.window = const Duration(seconds: 15),
    this.kept = 24,
  }) : _now = now;

  final Duration window;

  /// How many packets are remembered at most.
  final int kept;

  final DateTime Function() _now;
  final List<_Heard> _heard = [];

  /// Takes a frame from the radio. True when it was a flooded text packet with a path.
  bool take(Uint8List frame) {
    final packet = HeardPacket.tryParse(frame);
    if (packet == null || !packet.isRelayed || packet.payload.length < 2) return false;
    final group = packet.payloadType == HeardPacket.payloadChannelText;
    if (!group && packet.payloadType != HeardPacket.payloadText) return false;
    _heard.add(
      _Heard(
        at: _now(),
        group: group,
        pathLength: packet.pathLength,
        path: packet.path,
        snr: packet.snr,
        rssi: packet.rssi,
        // A group packet starts with the group's hash; a private one with the receiver's first key
        // byte, then the sender's.
        mark: group ? packet.payload[0] : packet.payload[1],
      ),
    );
    if (_heard.length > kept) _heard.removeAt(0);
    return true;
  }

  /// The path of the packet that carried a message and how it was heard, or null when none fits. [mark] is the group's
  /// hash for a group message, else the first byte of the sender's key.
  HeardWay? claim({
    required bool group,
    required int pathLength,
    required int mark,
  }) {
    final since = _now().subtract(window);
    _heard.removeWhere((one) => one.at.isBefore(since));
    for (var i = 0; i < _heard.length; i++) {
      final one = _heard[i];
      if (one.group == group &&
          one.pathLength == pathLength &&
          one.mark == mark) {
        _heard.removeAt(i);
        return (path: one.path, snr: one.snr, rssi: one.rssi);
      }
    }
    return null;
  }
}

class _Heard {
  const _Heard({
    required this.at,
    required this.group,
    required this.pathLength,
    required this.path,
    required this.snr,
    required this.rssi,
    required this.mark,
  });
  final DateTime at;
  final bool group;
  final int pathLength;
  final Uint8List path;
  final double snr;
  final int rssi;
  final int mark;
}
