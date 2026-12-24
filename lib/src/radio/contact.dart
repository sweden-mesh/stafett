import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import 'device_info.dart';
import 'radio_exception.dart';

/// What a contact says it is in its advert (the firmware's ADV_TYPE).
enum ContactType { chat, repeater, room, sensor, other }

/// One contact as the radio keeps it.
///
/// The layout is the companion firmware's (MyMesh.cpp, writeContactRespFrame), the same for the
/// answer to "get contacts" (response 3) and the push of a node heard but not kept (0x8A):
/// ```
///   0        the code
///   1..32    public key
///  33        type: 1 chat, 2 repeater, 3 room, 4 sensor
///  34        flags: 0x01 favourite, 0x02 0x04 0x08 telemetry allowed, 0x10 remote CLI allowed
///  35        out path length: 0xFF when no path is known, else hops in the low 6 bits and
///            the bytes per hop, less one, in the high 2
///  36..99    out path, 64 bytes, only the first hops x bytes-per-hop mean anything
/// 100..131   name, text, zero ended
/// 132..135   time of the last advert, the sender's clock, seconds, little endian
/// 136..139   latitude, millionths of a degree, signed
/// 140..143   longitude, the same
/// 144..147   last modified, the radio's clock, seconds
/// ```
/// A frame shorter than 148 bytes is refused. Bytes after those are ignored.
class Contact {
  Contact({
    required Uint8List publicKey,
    required this.typeCode,
    required this.flags,
    required this.outPathLength,
    required Uint8List outPath,
    required this.name,
    required this.lastAdvert,
    required this.latitude,
    required this.longitude,
    required this.lastModified,
  }) : publicKey = Uint8List.fromList(publicKey).asUnmodifiableView(),
       outPath = Uint8List.fromList(outPath).asUnmodifiableView();

  static const int frameLength = contactFrameSize;

  /// The out path length that means "no path known": messages to the contact are flooded.
  static const int pathUnknown = 0xFF;

  /// 32 bytes.
  final Uint8List publicKey;

  /// The type as the frame has it.
  final int typeCode;
  final int flags;

  /// As the frame has it. See [hops] and [hasPath].
  final int outPathLength;

  /// The bytes of the path that mean something. Empty when no path is known or the contact is a
  /// neighbour.
  final Uint8List outPath;
  final String name;

  /// Seconds since the epoch, by the sender's clock.
  final int lastAdvert;

  /// Degrees. 0 when the contact gave no position.
  final double latitude;
  final double longitude;

  /// Seconds since the epoch, by the radio's clock.
  final int lastModified;

  /// A radio's clock before this has not been set: MeshCore starts it in May 2024.
  static final DateTime _clockSet = DateTime.utc(2025);

  /// When the radio last heard the contact. Null for one that never advertised, or when no time can be
  /// right. The radio's own time ([lastModified], moved by an advert, a text or a way back from the
  /// contact) counts when its clock was set: the contact's ([lastAdvert]) can be wrong in either
  /// direction, and one that runs ahead would make a silent contact look newly heard. Without the
  /// radio's, the later of the two counts, since a clock that was never set is behind. A time after
  /// [now] cannot be right.
  ///
  /// A radio with no clock of its own starts at its newest contact's time (MyMesh.cpp,
  /// bootstrapRTCfromContacts). After a long time off, what it hears before the app sets its clock
  /// looks old until it is heard again; the two times cannot tell that from a contact that runs ahead.
  DateTime? lastHeard(DateTime now) {
    if (lastAdvert == 0) return null;
    final latest = now.add(const Duration(minutes: 1));
    final byRadio = DateTime.fromMillisecondsSinceEpoch(lastModified * 1000);
    if (!byRadio.isBefore(_clockSet) && !byRadio.isAfter(latest)) return byRadio;
    DateTime? heard;
    for (final seconds in [lastAdvert, lastModified]) {
      if (seconds == 0) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      if (!at.isAfter(latest) && (heard == null || at.isAfter(heard))) heard = at;
    }
    return heard;
  }

  ContactType get type => switch (typeCode) {
    advTypeChat => ContactType.chat,
    advTypeRepeater => ContactType.repeater,
    advTypeRoom => ContactType.room,
    advTypeSensor => ContactType.sensor,
    _ => ContactType.other,
  };

  bool get hasPath => outPathLength != pathUnknown;

  /// The number of repeaters on the way. Null when no path is known.
  int? get hops => hasPath ? outPathLength & 63 : null;

  bool get isFavourite => flags & 0x01 != 0;

  bool hasKey(List<int> key) {
    if (key.length != publicKey.length) return false;
    for (var i = 0; i < key.length; i++) {
      if (key[i] != publicKey[i]) return false;
    }
    return true;
  }

  /// Throws [RadioBadFrame] when [frame] is too short.
  static Contact parse(Uint8List frame) {
    if (frame.length < frameLength) throw RadioBadFrame('contact', frame.length, frameLength);
    final data = ByteData.sublistView(frame);
    final pathLength = frame[contactPathLenOffset];
    var pathBytes = pathLength == pathUnknown ? 0 : (pathLength & 63) * ((pathLength >> 6) + 1);
    if (pathBytes > 64) pathBytes = 64;
    return Contact(
      publicKey: frame.sublist(contactPubKeyOffset, contactPubKeyOffset + 32),
      typeCode: frame[contactTypeOffset],
      flags: frame[contactFlagsOffset],
      outPathLength: pathLength,
      outPath: frame.sublist(contactPathOffset, contactPathOffset + pathBytes),
      name: wholeName(fixedText(frame, contactNameOffset, 32)),
      lastAdvert: data.getUint32(contactTimestampOffset, Endian.little),
      latitude: data.getInt32(contactLatOffset, Endian.little) / 1000000.0,
      longitude: data.getInt32(contactLonOffset, Endian.little) / 1000000.0,
      lastModified: data.getUint32(contactLastModOffset, Endian.little),
    );
  }

  @override
  String toString() => 'Contact($name, ${type.name})';
}
