import 'dart:convert';
import 'dart:typed_data';

import 'radio_exception.dart';

/// Who the radio is and how it is set: the answer to app start (response 5).
///
/// The layout is the companion firmware's (MyMesh.cpp, CMD_APP_START):
/// ```
///  0       5
///  1       advert type (1 = chat)
///  2       tx power, dBm, signed
///  3       max tx power, dBm
///  4..35   public key
/// 36..39   latitude, millionths of a degree, signed, little endian
/// 40..43   longitude, the same
/// 44       multi acks
/// 45       advert location policy
/// 46       telemetry modes: env << 4 | loc << 2 | base
/// 47       manual add contacts
/// 48..51   frequency in kHz, little endian
/// 52..55   bandwidth in Hz, little endian
/// 56       spreading factor
/// 57       coding rate
/// 58..     name, to the end of the frame, no zero at the end
/// ```
/// Upstream's client calls bytes 48..51 Hz. The firmware sends its MHz setting times 1000, which is
/// kHz; the firmware wins. A frame shorter than 58 bytes is refused. The name is the last field, so
/// a newer firmware cannot add fields after it; a zero byte ends the name if one ever does.
class SelfInfo {
  SelfInfo({
    required this.advertType,
    required this.txPower,
    required this.maxTxPower,
    required Uint8List publicKey,
    required this.latitude,
    required this.longitude,
    required this.multiAcks,
    required this.advertLocationPolicy,
    required this.telemetryModes,
    required this.manualAddContacts,
    required this.frequencyKhz,
    required this.bandwidthHz,
    required this.spreadingFactor,
    required this.codingRate,
    required this.name,
  }) : publicKey = Uint8List.fromList(publicKey).asUnmodifiableView();

  /// The shortest frame: every field, and a name of no letters.
  static const int minLength = 58;

  final int advertType;

  /// dBm.
  final int txPower;

  /// The most the board can send with, dBm.
  final int maxTxPower;

  /// 32 bytes. Cannot be changed.
  final Uint8List publicKey;

  /// Degrees. 0 when the radio has no position.
  final double latitude;
  final double longitude;

  /// The four flag bytes, as the firmware keeps them.
  final int multiAcks;
  final int advertLocationPolicy;
  final int telemetryModes;
  final int manualAddContacts;

  final int frequencyKhz;
  final int bandwidthHz;
  final int spreadingFactor;
  final int codingRate;

  final String name;

  /// Throws [RadioBadFrame] when [frame] is too short.
  static SelfInfo parse(Uint8List frame) {
    if (frame.length < minLength) throw RadioBadFrame('self info', frame.length, minLength);
    final data = ByteData.sublistView(frame);
    final tail = frame.sublist(58);
    final end = tail.indexOf(0);
    return SelfInfo(
      advertType: frame[1],
      txPower: data.getInt8(2),
      maxTxPower: data.getInt8(3),
      publicKey: frame.sublist(4, 36),
      latitude: data.getInt32(36, Endian.little) / 1000000.0,
      longitude: data.getInt32(40, Endian.little) / 1000000.0,
      multiAcks: frame[44],
      advertLocationPolicy: frame[45],
      telemetryModes: frame[46],
      manualAddContacts: frame[47],
      frequencyKhz: data.getUint32(48, Endian.little),
      bandwidthHz: data.getUint32(52, Endian.little),
      spreadingFactor: frame[56],
      codingRate: frame[57],
      name: utf8.decode(end < 0 ? tail : tail.sublist(0, end), allowMalformed: true),
    );
  }

  /// The same radio under another name.
  SelfInfo withName(String name) => SelfInfo(
    advertType: advertType,
    txPower: txPower,
    maxTxPower: maxTxPower,
    publicKey: publicKey,
    latitude: latitude,
    longitude: longitude,
    multiAcks: multiAcks,
    advertLocationPolicy: advertLocationPolicy,
    telemetryModes: telemetryModes,
    manualAddContacts: manualAddContacts,
    frequencyKhz: frequencyKhz,
    bandwidthHz: bandwidthHz,
    spreadingFactor: spreadingFactor,
    codingRate: codingRate,
    name: name,
  );

  /// The same radio with other radio settings.
  SelfInfo withRadio({
    required int frequencyKhz,
    required int bandwidthHz,
    required int spreadingFactor,
    required int codingRate,
  }) => SelfInfo(
    advertType: advertType,
    txPower: txPower,
    maxTxPower: maxTxPower,
    publicKey: publicKey,
    latitude: latitude,
    longitude: longitude,
    multiAcks: multiAcks,
    advertLocationPolicy: advertLocationPolicy,
    telemetryModes: telemetryModes,
    manualAddContacts: manualAddContacts,
    frequencyKhz: frequencyKhz,
    bandwidthHz: bandwidthHz,
    spreadingFactor: spreadingFactor,
    codingRate: codingRate,
    name: name,
  );

  @override
  String toString() => 'SelfInfo($name, $frequencyKhz kHz, SF$spreadingFactor)';
}
