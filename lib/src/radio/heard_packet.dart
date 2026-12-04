import 'dart:typed_data';

/// A packet the radio heard on the air, as it tells the app in push 0x88.
///
/// The layout is the companion firmware's (MyMesh.cpp, logRxRaw) around the packet as it is on the
/// air (Packet.cpp, writeTo):
/// ```
///  0       0x88
///  1       SNR x 4, signed
///  2       RSSI, dBm, signed
///  3       header: route type in bits 0-1, payload type in bits 2-5
/// (4..7    transport codes, only for route types 0 and 3)
///  n       path length: hops in the low 6 bits, bytes per hop less one in the high 2
///  n+1..   the path, hops x bytes-per-hop
///  ..      the payload, at least one byte
/// ```
/// The firmware has no push that says "your message was repeated". This is the only evidence there
/// is: a repeater's copy of a packet is heard like any other packet, with one hop or more in its
/// path.
class HeardPacket {
  HeardPacket({
    required this.snr,
    required this.rssi,
    required this.routeType,
    required this.payloadType,
    required this.pathLength,
    required Uint8List lastHop,
    Uint8List? path,
    required Uint8List payload,
  }) : lastHop = Uint8List.fromList(lastHop).asUnmodifiableView(),
       path = Uint8List.fromList(path ?? const []).asUnmodifiableView(),
       payload = Uint8List.fromList(payload).asUnmodifiableView();

  static const int code = 0x88;
  static const int payloadText = 2;
  static const int payloadAdvert = 4;
  static const int payloadChannelText = 5;

  /// dB.
  final double snr;

  /// dBm.
  final int rssi;

  /// 0 flood with transport codes, 1 flood, 2 direct, 3 direct with transport codes.
  final int routeType;
  final int payloadType;

  /// As the packet has it. See [hops].
  final int pathLength;

  /// The last entry of the path: the first bytes (1 to 3) of the key of the node that sent the
  /// packet on last. For a relayed flood that is the repeater this radio heard. Empty with no hops.
  final Uint8List lastHop;

  /// Every hop of the path, in the order the packet took them: [bytesPerHop] bytes of each
  /// repeater's key. For a direct packet it is where the packet is going, not where it has been.
  final Uint8List path;

  /// How many bytes of its key each hop is known by: 1 to 3.
  int get bytesPerHop => (pathLength >> 6) + 1;
  final Uint8List payload;

  bool get isFlood => routeType == 0 || routeType == 1;

  /// The number of repeaters the packet has passed.
  int get hops => pathLength & 63;

  /// A flooded packet that some repeater sent on: proof that a repeater is in range.
  bool get isRelayed => isFlood && hops > 0;

  /// Null when [frame] is not a heard packet or is too short to be a whole one.
  static HeardPacket? tryParse(Uint8List frame) {
    if (frame.length < 6 || frame[0] != code) return null;
    final route = frame[3] & 0x03;
    var at = route == 0 || route == 3 ? 8 : 4;
    if (frame.length <= at) return null;
    final pathLength = frame[at];
    final bytesPerHop = (pathLength >> 6) + 1;
    final pathBytes = (pathLength & 63) * bytesPerHop;
    if (bytesPerHop == 4 || pathBytes > 64) return null;
    at += 1 + pathBytes;
    if (frame.length <= at) return null;
    final lastHop = frame.sublist(pathBytes == 0 ? at : at - bytesPerHop, at);
    final data = ByteData.sublistView(frame);
    return HeardPacket(
      snr: data.getInt8(1) / 4.0,
      rssi: data.getInt8(2),
      routeType: route,
      payloadType: (frame[3] >> 2) & 0x0F,
      pathLength: pathLength,
      lastHop: lastHop,
      path: frame.sublist(at - pathBytes, at),
      payload: frame.sublist(at),
    );
  }

  @override
  String toString() => 'HeardPacket(type $payloadType, $hops hops, ${payload.length} bytes)';
}
