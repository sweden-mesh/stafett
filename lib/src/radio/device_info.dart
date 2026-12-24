import 'dart:convert';
import 'dart:typed_data';

import 'radio_exception.dart';

/// Text in a field of fixed size: up to the first zero byte, or the whole field.
String fixedText(Uint8List frame, int start, int size) {
  final field = frame.sublist(start, start + size);
  final end = field.indexOf(0);
  return utf8.decode(end < 0 ? field : field.sublist(0, end), allowMalformed: true);
}

/// [name] without what is left of a last emoji that did not fit: a radio keeps 31 bytes of a name.
/// A name of nothing else stays as it is.
String wholeName(String name) {
  final whole = name.replaceFirst(RegExp('\\s*[\uFFFD\u200D]+\$'), '');
  return whole.isEmpty ? name : whole;
}

/// What the radio is: the answer to the device query (response 13).
///
/// The layout is the companion firmware's (MyMesh.cpp, CMD_DEVICE_QUERY):
/// ```
///  0      13
///  1      firmware version code
///  2      max contacts, halved
///  3      max channels
///  4..7   Bluetooth PIN (not kept here)
///  8..19  build date, text, zero padded
/// 20..59  model, text, zero ended
/// 60..79  version, text, zero ended
/// 80      1 when the radio also repeats        (version code 9 and later)
/// 81      path hash mode                       (version code 10 and later)
/// ```
/// A frame shorter than 80 bytes is refused. Bytes after those known here are ignored.
class DeviceInfo {
  const DeviceInfo({
    required this.firmwareVersionCode,
    required this.maxContacts,
    required this.maxChannels,
    required this.buildDate,
    required this.model,
    required this.version,
    this.repeats,
    this.pathHashMode,
  });

  /// The shortest frame that holds every field up to the version text.
  static const int minLength = 80;

  final int firmwareVersionCode;

  /// The number of contacts the radio can hold. The frame carries half of it.
  final int maxContacts;
  final int maxChannels;

  /// As the firmware was built with it, for example "14 Aug 2026".
  final String buildDate;

  /// The board's name.
  final String model;

  /// For example "v1.17.1".
  final String version;

  /// Whether the radio also repeats. Null when the firmware is too old to say.
  final bool? repeats;

  /// Null when the firmware is too old to say.
  final int? pathHashMode;

  /// Throws [RadioBadFrame] when [frame] is too short.
  static DeviceInfo parse(Uint8List frame) {
    if (frame.length < minLength) throw RadioBadFrame('device info', frame.length, minLength);
    return DeviceInfo(
      firmwareVersionCode: frame[1],
      maxContacts: frame[2] * 2,
      maxChannels: frame[3],
      buildDate: fixedText(frame, 8, 12),
      model: fixedText(frame, 20, 40),
      version: fixedText(frame, 60, 20),
      repeats: frame.length > 80 ? frame[80] != 0 : null,
      pathHashMode: frame.length > 81 ? frame[81] : null,
    );
  }

  @override
  String toString() => 'DeviceInfo($model, $version, code $firmwareVersionCode)';
}
