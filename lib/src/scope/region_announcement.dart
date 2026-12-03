import 'dart:typed_data';

/// A repeater's region announcement, as a companion radio passes it to the app.
///
/// The radio pushes every control packet it hears: `0x8E, SNR*4 (int8), RSSI (int8), path length,
/// payload`. An announcement's payload is `0xD0, tag (4), the repeater's key prefix (4), the region's
/// fingerprint (2), name length (1), name`. Seen on the air 2026-12-03:
/// `d0 00000000 f415473d 9cd8 04 'test'`.
class RegionAnnouncement {
  const RegionAnnouncement({required this.repeater, required this.region, required this.snr});

  /// The repeater's key prefix, 8 hex digits, lower case. One repeater has one vote.
  final String repeater;

  /// The region's name: lower case, without `#`.
  final String region;

  /// Signal-to-noise ratio of the announcement, in dB.
  final double snr;

  static const int pushCodeControlData = 0x8E;
  static const int typeRegionAnswer = 0xD0;
  static const int maxNameLength = 30;
  static final RegExp _name = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

  /// Whether [name] is a region's name as it is written here: lower case letters, digits and single
  /// hyphens, no `#`, at most [maxNameLength] long.
  static bool isRegionName(String name) => name.length <= maxNameLength && _name.hasMatch(name);

  /// Reads a frame from the radio. Null for every frame that is not a well-formed announcement.
  static RegionAnnouncement? fromPushFrame(Uint8List frame) {
    if (frame.length < 4 + 12 || frame[0] != pushCodeControlData) return null;
    final payload = Uint8List.sublistView(frame, 4);
    if (payload[0] != typeRegionAnswer) return null;
    final length = payload[11];
    if (length == 0 || length > maxNameLength || payload.length < 12 + length) return null;
    final name = String.fromCharCodes(payload, 12, 12 + length);
    if (!_name.hasMatch(name)) return null;
    final prefix = payload.sublist(5, 9).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return RegionAnnouncement(repeater: prefix, region: name, snr: frame[1].toSigned(8) / 4);
  }
}
