import 'dart:convert';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import 'device_info.dart';
import 'radio_exception.dart';

/// A message the radio received and kept for the app: the answer to "next message" (command 10).
///
/// The layouts are the companion firmware's (MyMesh.cpp, queueMessage and onChannelMessageRecv).
/// The radio sends the forms with a signal reading (16 and 17) to an app that said, in its device
/// query, that it knows protocol version 3; the older forms (7 and 8) are the same without the
/// three bytes after the code.
/// ```
/// direct, response 16                      channel, response 17
///  0       16                               0       17
///  1       SNR x 4, signed                  1       SNR x 4, signed
///  2..3    reserved                         2..3    reserved
///  4..9    first 6 bytes of sender's key    4       channel slot index
/// 10       path length                      5       path length
/// 11       text type                        6       text type
/// 12..15   sender's time, seconds           7..10   sender's time, seconds
/// (16..19  signer's key prefix, type 2)    11..     text: "name: words"
/// 16..     text
/// ```
/// Path length is 0xFF for a message that came by a direct route, else the hops it was flooded
/// over in the low 6 bits. The text runs to the end of the frame.
///
/// Upstream's client also reads bit 0 of byte 2 of a channel message as "the path's bytes follow
/// the path length". Firmware 1.17.1 always sends 0 there; the bit is honoured here so that a newer
/// radio's messages do not come out with path bytes in front of the text.
sealed class IncomingMessage {
  const IncomingMessage({
    required this.pathLength,
    required this.textType,
    required this.senderTime,
    required this.text,
    required this.snr,
    this.radio,
  });

  /// The public key of the owner's radio that handed the message over. Null when it is not known.
  final Uint8List? radio;

  /// As the frame has it. See [hops].
  final int pathLength;

  /// 0 plain, 1 CLI data, 2 signed plain, 3 CLI command.
  final int textType;

  /// Seconds since the epoch, by the sender's clock.
  final int senderTime;
  final String text;

  /// dB. Null when the radio sent the form without it.
  final double? snr;

  bool get isPlain => textType == txtTypePlain;

  /// The number of repeaters the message was flooded over. Null when it came by a direct route.
  int? get hops => pathLength == 0xFF ? null : pathLength & 63;

  /// Reads a frame that [radio] handed over. Throws [RadioBadFrame] when [frame] is too short for its
  /// code, or is not a message.
  static IncomingMessage parse(Uint8List frame, {Uint8List? radio}) {
    final code = frame.isEmpty ? -1 : frame[0];
    final v3 = code == respCodeContactMsgRecvV3 || code == respCodeChannelMsgRecvV3;
    final at = v3 ? 4 : 1;
    final snr = v3 && frame.length > 1 ? ByteData.sublistView(frame).getInt8(1) / 4.0 : null;
    if (code == respCodeContactMsgRecv || code == respCodeContactMsgRecvV3) {
      final type = frame.length > at + 7 ? frame[at + 7] : txtTypePlain;
      final textAt = at + 12 + (type == txtTypeSigned ? 4 : 0);
      if (frame.length < textAt) throw RadioBadFrame('direct message', frame.length, textAt);
      return DirectMessage(
        radio: radio,
        senderKeyPrefix: frame.sublist(at, at + 6),
        pathLength: frame[at + 6],
        textType: type,
        senderTime: ByteData.sublistView(frame).getUint32(at + 8, Endian.little),
        // Upstream's parser finds the text; it gives null for a text of no letters.
        text: parseContactMessageText(frame)?.text ?? '',
        snr: snr,
      );
    }
    if (code == respCodeChannelMsgRecv || code == respCodeChannelMsgRecvV3) {
      final pathLength = frame.length > at + 1 ? frame[at + 1] : 0xFF;
      var skip = 0;
      if (v3 && pathLength != 0xFF && frame[2] & 0x01 != 0) skip = (pathLength & 63) * ((pathLength >> 6) + 1);
      if (frame.length < at + 7 + skip) throw RadioBadFrame('channel message', frame.length, at + 7 + skip);
      final tail = frame.sublist(at + 7 + skip);
      final end = tail.indexOf(0);
      final (name, words) = splitSender(utf8.decode(end < 0 ? tail : tail.sublist(0, end), allowMalformed: true));
      return ChannelMessage(
        radio: radio,
        channelIndex: frame[at],
        senderName: name,
        pathLength: pathLength,
        textType: frame[at + 2 + skip],
        senderTime: ByteData.sublistView(frame).getUint32(at + 3 + skip, Endian.little),
        text: words,
        snr: snr,
      );
    }
    throw RadioBadFrame('message', frame.length, 1);
  }

  /// A channel's text is "name: words": the sender's name is not in the frame by itself. The rule is
  /// upstream's: the name ends at the first colon, which is not the first letter, not the last, and
  /// before the 50th; a name holds no square bracket; one space after the colon is dropped. A text
  /// that does not fit the rule has no name and is kept whole.
  static (String?, String) splitSender(String text) {
    final colon = text.indexOf(':');
    if (colon <= 0 || colon >= text.length - 1 || colon >= 50) return (null, text);
    final name = text.substring(0, colon);
    if (name.contains('[') || name.contains(']')) return (null, text);
    return (wholeName(name), text.substring(text[colon + 1] == ' ' ? colon + 2 : colon + 1));
  }
}

/// A message from one contact to this radio.
class DirectMessage extends IncomingMessage {
  DirectMessage({
    required Uint8List senderKeyPrefix,
    required super.pathLength,
    required super.textType,
    required super.senderTime,
    required super.text,
    required super.snr,
    super.radio,
  }) : senderKeyPrefix = Uint8List.fromList(senderKeyPrefix).asUnmodifiableView();

  /// The first 6 bytes of the sender's public key.
  final Uint8List senderKeyPrefix;

  @override
  String toString() => 'DirectMessage(${text.length} letters)';
}

/// A message on one of the radio's channels.
class ChannelMessage extends IncomingMessage {
  const ChannelMessage({
    required this.channelIndex,
    required this.senderName,
    required super.pathLength,
    required super.textType,
    required super.senderTime,
    required super.text,
    required super.snr,
    super.radio,
  });

  final int channelIndex;

  /// Null when the text did not start with a name.
  final String? senderName;

  @override
  String toString() => 'ChannelMessage(channel $channelIndex, ${text.length} letters)';
}
