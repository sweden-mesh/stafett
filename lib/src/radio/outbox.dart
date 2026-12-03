import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import 'channel_list.dart';
import 'contact.dart';
import 'heard_packet.dart';
import 'radio_exception.dart';
import 'radio_session.dart';

/// How far a sent message has come.
enum DeliveryState {
  /// Given to the radio, no answer yet.
  sending,

  /// The radio took it and sent it.
  sent,

  /// A direct message: the receiver's radio confirmed it.
  delivered,

  /// A channel message: a repeater was heard sending it on.
  repeated,

  /// Sent, and sent once more, and nothing confirmed it. It is not sent again.
  notConfirmed,

  /// The radio did not take it. Nothing went out.
  failed,
}

/// A message on its way out, as it is at one moment.
class OutgoingMessage {
  const OutgoingMessage({
    required this.id,
    required this.channelIndex,
    required this.text,
    required this.senderTime,
    required this.state,
    required this.attempts,
  });

  /// Counts up from 1 in one [Outbox].
  final int id;

  /// The channel slot, or null for a direct message.
  final int? channelIndex;
  final String text;

  /// Seconds since the epoch, from the session's clock, when the message was given to the outbox.
  final int senderTime;
  final DeliveryState state;

  /// The times the radio sent it: 0, 1, or 2 after the one retry.
  final int attempts;

  bool get isChannel => channelIndex != null;

  @override
  String toString() => 'OutgoingMessage($id, ${state.name}, $attempts sent)';
}

/// What became of one flood send, said when its repeat window closed.
class FloodOutcome {
  const FloodOutcome({required this.messageId, required this.attempt, required this.repeated});

  final int messageId;

  /// 1 for the first send of the message, 2 for its retry.
  final int attempt;

  /// A repeater was heard sending the packet on, or the receiver confirmed the message.
  final bool repeated;

  @override
  String toString() => 'FloodOutcome(message $messageId, attempt $attempt, repeated $repeated)';
}

class _Sending {
  _Sending(this.id, this.text, this.time, this.channel, this.to, this.packetLength);

  final int id;
  final String text;
  final int time;
  final ChannelSlot? channel;
  final Contact? to;

  /// The payload length a repeat of this message has on the air.
  final int packetLength;
  DeliveryState state = DeliveryState.sending;
  int attempts = 0;
  bool flooded = false;
  Timer? waitForAck;
}

class _Window {
  _Window(this.message, this.attempt);

  final _Sending message;
  final int attempt;
  bool repeated = false;
  Timer? timer;
}

/// Sends messages and follows each one until it is confirmed or given up.
///
/// The rules:
/// - a message is `sending` until the radio answers, then `sent`, or `failed` when the radio
///   refuses it or does not answer;
/// - a direct message is `delivered` when the radio pushes the confirmation (0x82) with the code the
///   radio gave when it sent the message. The radio also gives the time to wait for it; when that
///   time is up the path to the contact is forgotten (command 13), so that the radio floods, and the
///   message is sent ONCE more. When that wait is up too it is `notConfirmed`;
/// - a channel message is always a flood and nobody confirms it. It is `repeated` when a repeater is
///   heard sending it on within [repeatWindow]. If none is, it is sent ONCE more, and after one more
///   window it is `notConfirmed`;
/// - never more than one retry, and a message that was given up is not sent again;
/// - the radio remembers only its last 8 confirmation codes (EXPECTED_ACK_TABLE_SIZE), so only
///   those are kept here. A late confirmation still makes a given-up message `delivered`;
/// - every flood send, first or retry, direct or channel, gives one [FloodOutcome] when its window
///   closes.
///
/// The firmware does not say "this is a repeat of your message": the app sees every packet the radio
/// hears (push 0x88) and has to know its own. Without the keys the packet cannot be read, so it is
/// known by what shows: a flood with at least one hop, the payload type, the length the message has
/// when encrypted, and the channel's hash byte, or for a direct message the first key bytes of the
/// receiver and of this radio. Another message of the same length on the same channel within the
/// window is taken for a repeat too.
class Outbox {
  Outbox(this.session, {this.repeatWindow = const Duration(seconds: 15)}) {
    _pushes = session.pushes.listen(_onPush);
  }

  /// The radio's table of confirmation codes holds this many (MyMesh.h).
  static const int confirmationsKept = 8;

  final RadioSession session;

  /// How long after a flood send a repeat of it counts.
  final Duration repeatWindow;

  final StreamController<OutgoingMessage> _updates = StreamController<OutgoingMessage>.broadcast();
  final StreamController<FloodOutcome> _outcomes = StreamController<FloodOutcome>.broadcast();
  final StreamController<HeardPacket> _relays = StreamController<HeardPacket>.broadcast();
  late final StreamSubscription<Uint8List> _pushes;
  final Map<int, _Sending> _awaited = {};
  final List<_Window> _windows = [];
  final Set<Timer> _timers = {};
  int _lastId = 0;

  /// Every change of every message, the first `sending` too.
  Stream<OutgoingMessage> get updates => _updates.stream;

  /// One event per flood send, [repeatWindow] after the radio took it.
  Stream<FloodOutcome> get floodOutcomes => _outcomes.stream;

  /// Every flooded packet heard that a repeater had sent on, whoever it was from.
  Stream<HeardPacket> get relaysHeard => _relays.stream;

  /// The most bytes of UTF-8 a channel message may be. The radio's name goes out before the text,
  /// so a longer name leaves less.
  int get mostChannelBytes => maxChannelMessageBytes(session.selfInfo?.name ?? '');

  /// The most bytes of UTF-8 a direct message may be.
  static int get mostDirectBytes => maxContactMessageBytes();

  /// Sends [text] on a channel and gives the message's id. Follow it on [updates]. Throws
  /// [ArgumentError] for an empty text or one longer than the firmware sends whole.
  int sendChannel(ChannelSlot channel, String text) {
    final name = session.selfInfo?.name ?? '';
    final length = _checked(text, mostChannelBytes);
    // On the air: the channel's hash, 2 bytes of MAC, then time, type and "name: text" in blocks of 16.
    final message = _Sending(++_lastId, text, _seconds(), channel, null, 3 + _blocks(5 + utf8.encode(name).length + 2 + length));
    _tell(message);
    _sendChannel(message);
    return message.id;
  }

  /// Sends [text] to one contact and gives the message's id. Follow it on [updates]. Throws
  /// [ArgumentError] for an empty text or one longer than the firmware takes.
  int sendDirect(Contact to, String text) {
    final length = _checked(text, mostDirectBytes);
    // On the air: the two hash bytes, 2 bytes of MAC, then time, type and text in blocks of 16.
    final message = _Sending(++_lastId, text, _seconds(), null, to, 4 + _blocks(5 + length));
    _tell(message);
    _sendDirect(message);
    return message.id;
  }

  /// Stops every timer and stops listening to the session. Messages on their way stay as they are.
  Future<void> dispose() async {
    for (final timer in _timers.toList()) {
      timer.cancel();
    }
    _timers.clear();
    await _pushes.cancel();
    await _updates.close();
    await _outcomes.close();
    await _relays.close();
  }

  int _seconds() => session.now().millisecondsSinceEpoch ~/ 1000;

  static int _blocks(int bytes) => (bytes + 15) ~/ 16 * 16;

  static int _checked(String text, int most) {
    final length = utf8.encode(text).length;
    if (length == 0) throw ArgumentError.value(text, 'text', 'a message needs a text');
    if (length > most) throw ArgumentError.value(length, 'text', 'longer than $most bytes');
    return length;
  }

  Future<void> _sendChannel(_Sending message) async {
    try {
      await session.request(
        buildSendChannelTextMsgFrame(message.channel!.index, message.text, timestamp: message.time),
        expect: const {respCodeOk},
      );
    } on RadioException {
      _notSent(message);
      return;
    }
    message.attempts++;
    _set(message, DeliveryState.sent);
    _openWindow(message);
  }

  Future<void> _sendDirect(_Sending message) async {
    final key = message.to!.publicKey;
    final Uint8List answer;
    try {
      // A retry is a flood: the radio floods to a contact it knows no path to.
      if (message.attempts > 0 && !message.flooded) {
        await session.request(buildResetPathFrame(key), expect: const {respCodeOk});
      }
      answer = await session.request(
        buildSendTextMsgFrame(key, message.text, attempt: message.attempts, timestampSeconds: message.time),
        expect: const {respCodeSent},
      );
      if (answer.length < 10) throw RadioBadFrame('sent', answer.length, 10);
    } on RadioException {
      _notSent(message);
      return;
    }
    final data = ByteData.sublistView(answer);
    final code = data.getUint32(2, Endian.little);
    final wait = data.getUint32(6, Endian.little);
    message.attempts++;
    message.flooded = answer[1] == 1;
    if (code != 0) {
      _awaited[code] = message;
      if (_awaited.length > confirmationsKept) _awaited.remove(_awaited.keys.first);
    }
    if (message.flooded) _openWindow(message);
    if (message.state == DeliveryState.delivered) return;
    _set(message, DeliveryState.sent);
    message.waitForAck = _after(wait > 0 ? Duration(milliseconds: wait) : repeatWindow, () => _notConfirmed(message));
  }

  /// The radio refused or did not answer: nothing went out this time.
  void _notSent(_Sending message) {
    if (message.state == DeliveryState.delivered) return;
    _set(message, message.attempts == 0 ? DeliveryState.failed : DeliveryState.notConfirmed);
  }

  /// The wait for a confirmation or a repeat is up.
  void _notConfirmed(_Sending message) {
    if (message.state != DeliveryState.sent) return;
    if (message.attempts >= 2) {
      _set(message, DeliveryState.notConfirmed);
    } else if (message.channel != null) {
      _sendChannel(message);
    } else {
      _sendDirect(message);
    }
  }

  void _openWindow(_Sending message) {
    final window = _Window(message, message.attempts);
    _windows.add(window);
    window.timer = _after(repeatWindow, () {
      _windows.remove(window);
      final confirmed = message.state == DeliveryState.delivered;
      _outcomes.add(FloodOutcome(messageId: message.id, attempt: window.attempt, repeated: window.repeated || confirmed));
      if (message.channel != null) _notConfirmed(message);
    });
  }

  void _onPush(Uint8List frame) {
    if (frame[0] == pushCodeSendConfirmed) {
      if (frame.length < 5) return;
      final message = _awaited.remove(ByteData.sublistView(frame).getUint32(1, Endian.little));
      if (message == null || message.state == DeliveryState.delivered) return;
      message.waitForAck?.cancel();
      _timers.remove(message.waitForAck);
      _set(message, DeliveryState.delivered);
      return;
    }
    final heard = HeardPacket.tryParse(frame);
    if (heard == null || !heard.isRelayed) return;
    _relays.add(heard);
    for (final window in _windows) {
      final message = window.message;
      if (window.repeated || !_isRepeatOf(message, heard)) continue;
      window.repeated = true;
      if (message.channel != null && message.state == DeliveryState.sent) _set(message, DeliveryState.repeated);
    }
  }

  bool _isRepeatOf(_Sending message, HeardPacket heard) {
    final payload = heard.payload;
    if (payload.length != message.packetLength) return false;
    final channel = message.channel;
    if (channel != null) return heard.payloadType == HeardPacket.payloadChannelText && payload[0] == channel.hash;
    final self = session.selfInfo?.publicKey;
    return heard.payloadType == HeardPacket.payloadText &&
        self != null &&
        payload[0] == message.to!.publicKey[0] &&
        payload[1] == self[0];
  }

  void _set(_Sending message, DeliveryState state) {
    message.state = state;
    _tell(message);
  }

  void _tell(_Sending message) {
    if (_updates.isClosed) return;
    _updates.add(
      OutgoingMessage(
        id: message.id,
        channelIndex: message.channel?.index,
        text: message.text,
        senderTime: message.time,
        state: message.state,
        attempts: message.attempts,
      ),
    );
  }

  Timer _after(Duration wait, void Function() then) {
    late final Timer timer;
    timer = session.newTimer(wait, () {
      _timers.remove(timer);
      then();
    });
    _timers.add(timer);
    return timer;
  }
}
