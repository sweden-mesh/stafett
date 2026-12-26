import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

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

  /// A channel message: no repeater was heard, but somebody in direct reach wrote in the channel
  /// right after it. It shows that radios close by hear this one, not that they got this message.
  heardNearby,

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
    this.byRadio = false,
  });

  /// Counts up from 1 in one [Outbox].
  final int id;

  /// The channel slot, or null for a direct message.
  final int? channelIndex;
  final String text;

  /// Seconds since the epoch, from the session's clock, when the message was given to the outbox.
  final int senderTime;
  final DeliveryState state;

  /// The times the radio sent it: 0, 1, or 2 after the one retry; more on a radio that tries again
  /// by itself, which says so for each attempt.
  final int attempts;

  /// The radio tries it again by itself (a lou radio with `resend` set): its later attempts give
  /// no [FloodOutcome] here, only this message's state.
  final bool byRadio;

  bool get isChannel => channelIndex != null;

  @override
  String toString() => 'OutgoingMessage($id, ${state.name}, $attempts sent)';
}

/// What became of one flood send, said when its repeat window closed.
class FloodOutcome {
  const FloodOutcome({required this.messageId, required this.attempt, required this.repeated, this.ownScope = false, this.nearby = false});

  final int messageId;

  /// 1 for the first send of the message, 2 for its retry.
  final int attempt;

  /// A repeater was heard sending the packet on, or the receiver confirmed the message.
  final bool repeated;

  /// The message went out with a group's own scope, not the radio's default.
  final bool ownScope;

  /// Somebody in direct reach wrote right after the message ([DeliveryState.heardNearby]): that
  /// answer can have covered the repeats, so that none was heard proves nothing.
  final bool nearby;

  @override
  String toString() => 'FloodOutcome(message $messageId, attempt $attempt, repeated $repeated)';
}

/// The flood scope one channel message carries in the place of the radio's default: a region, or
/// none at all.
class SendScope {
  const SendScope.region(String this.name);
  const SendScope.none() : name = null;

  /// The region's name, without `#`; null for none.
  final String? name;

  @override
  bool operator ==(Object other) => other is SendScope && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'SendScope(${name ?? 'none'})';
}

class _Sending {
  _Sending(this.id, this.text, this.time, this.channel, this.to, this.packetLength, this.radio);

  final int id;
  final String text;
  final int time;
  final ChannelSlot? channel;
  final Contact? to;

  /// The slot the latest send went to. Null when the radio did not have the channel.
  int? slot;

  /// The payload length a repeat of this message has on the air.
  final int packetLength;

  /// The public key of the radio the message was written for. Null when none was started.
  final Uint8List? radio;
  DeliveryState state = DeliveryState.sending;
  int attempts = 0;
  bool flooded = false;

  /// Somebody in direct reach wrote in the channel while a window of this one was open.
  bool nearby = false;
  Timer? waitForAck;

  /// The radio tries this one again by itself (a lou radio with `resend` set): no retry from here.
  bool byRadio = false;

  /// The latest send carried a group's own scope ([Outbox.channelScope]).
  bool ownScope = false;

  /// The confirmation code the radio gave for the first send: its later news come under it.
  int? firstCode;

  /// The time the radio gave to wait for the confirmation of the latest send.
  Duration wait = Duration.zero;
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
///   A message from somebody else that comes in the channel with no hops while a window is open
///   ([heardNearby]) makes it `heardNearby` instead. The answer of a radio close by covers the
///   repeats, and the retry cannot bring them back: it is the same packet, which a repeater that
///   has it does not send on again (Mesh::hasSeen);
/// - never more than one retry, and a message that was given up is not sent again;
/// - a message goes out only through the radio it was written for. When another one has taken over
///   before a send, that send is not made: a slot can be another group there, and a direct message
///   would come from another sender;
/// - with [radioResends] (a lou radio whose `resend` this app has set) a direct message is sent
///   ONCE from here, and the radio tries it again by itself. The radio says so for each attempt
///   (push 0xC8, kind 1, with the new time to wait), says when it gives up (kind 2), and says when
///   it did not take the message (kind 3): only then is the one retry made from here. The
///   confirmation comes under the first code, whichever attempt was confirmed. A radio that says
///   nothing for [radioGrace] after the time it gave is taken to have given up;
/// - the radio remembers only its last 8 confirmation codes (EXPECTED_ACK_TABLE_SIZE), so only
///   those are kept here. A late confirmation still makes a given-up message `delivered`;
/// - every flood send, first or retry, direct or channel, gives one [FloodOutcome] when its window
///   closes, unless its radio is gone by then: that no repeat was heard proves nothing then;
/// - a channel message for which [channelScope] gives a [SendScope] goes out with that scope, on its
///   retry too: the scope is set for the next sends just before (command 54, kept in the radio's
///   memory only, so its default and its own learning stay as they are), and the default is back
///   right after (command 54 with no key). A radio that refuses the scope gets the message all the
///   same, with its default scope, and nothing more is said. Sends go to the radio one at a time,
///   with their scope commands, so no other message goes out under a group's scope. A scope that
///   could not be taken back is taken back before the next send through the same radio.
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

  /// The lou radio's news of a message it tries again: [0xC8][kind][first code, 4][attempt][wait ms, 4].
  static const int pushRadioResend = 0xC8;
  static const int resendAgain = 1;
  static const int resendGaveUp = 2;
  static const int resendNotTaken = 3;

  /// How long past the radio's own time its silence is waited out, when the radio does the retries.
  static const Duration radioGrace = Duration(seconds: 10);

  /// True while the connected radio tries direct messages again by itself, and this outbox does
  /// not. Set by whoever switched the radio's `resend` on; false for every stock radio.
  bool radioResends = false;

  /// News that came before the answer to the send was read: code -> the frame.
  final Map<int, Uint8List> _earlyNews = {};

  /// The radio's table of confirmation codes holds this many (MyMesh.h).
  static const int confirmationsKept = 8;

  final RadioSession session;

  /// How long after a flood send a repeat of it counts.
  final Duration repeatWindow;

  /// The scope a channel's messages carry when it is not the radio's default; null, or a function
  /// that gives null, leaves the default. Asked at every send of a channel message.
  SendScope? Function(ChannelSlot channel)? channelScope;

  /// How a channel message gets its slot, at every send ([ChannelList.atSlot]): between a send and its retry
  /// the person can leave the group, and another can take its slot. Not set: the slot it was in when it was
  /// written.
  Future<void> Function(ChannelSlot channel, Future<void> Function(int? slot) send) atSlot = (channel, send) => send(channel.index);

  /// Sees to it that the radio holds a direct message's receiver, before every send ([ContactBook.give]). Not
  /// set: it does. When it fails the message is not sent.
  Future<void> Function(Contact to) holds = (_) async {};

  /// Sends and their scope commands, one after the other.
  Future<void> _turn = Future<void>.value();

  /// The public keys of the radios that did not take back a scope set for a send yet.
  final Set<String> _scopeLeftOn = {};

  /// The radio that is started now, as [_scopeLeftOn] has it.
  String get _radio => '${session.selfInfo?.publicKey}';

  bool get _scopeLeft => _scopeLeftOn.contains(_radio);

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
    final message = _Sending(++_lastId, text, _seconds(), channel, null, 3 + _blocks(5 + utf8.encode(name).length + 2 + length), session.selfInfo?.publicKey);
    _tell(message);
    _sendChannel(message);
    return message.id;
  }

  /// Sends [text] to one contact and gives the message's id. Follow it on [updates]. Throws
  /// [ArgumentError] for an empty text or one longer than the firmware takes.
  int sendDirect(Contact to, String text) {
    final length = _checked(text, mostDirectBytes);
    // On the air: the two hash bytes, 2 bytes of MAC, then time, type and text in blocks of 16.
    final message = _Sending(++_lastId, text, _seconds(), null, to, 4 + _blocks(5 + length), session.selfInfo?.publicKey);
    message.byRadio = radioResends;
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

  /// Runs [work] after every send asked for before it.
  Future<void> _inTurn(Future<void> Function() work) {
    final done = _turn.then((_) => work());
    _turn = done.catchError((Object _) {});
    return done;
  }

  /// Sets [scope] for the next sends. False when the radio does not take it.
  Future<bool> _setScope(SendScope scope) async {
    final name = scope.name;
    final radio = _radio;
    try {
      await session.request(name == null ? buildSetFloodScopeUnscopedFrame() : buildSetFloodScopeFrame(name), expect: const {respCodeOk});
      _scopeLeftOn.add(radio);
      return true;
    } on RadioException {
      return false;
    }
  }

  /// Gives the radio its default scope back after a send with another.
  Future<void> _scopeBack() async {
    final radio = _radio;
    try {
      await session.request(buildSetFloodScopeFrame(''), expect: const {respCodeOk});
      _scopeLeftOn.remove(radio);
    } on RadioException {
      // Tried again before the next send.
    }
  }

  /// Whether the radio that is started now is the one [message] was written for.
  bool _sameRadio(_Sending message) {
    final now = session.selfInfo?.publicKey, then = message.radio;
    return now != null && then != null && listEquals(now, then);
  }

  Future<void> _sendChannel(_Sending message) => _inTurn(() async {
    if (!_sameRadio(message)) return _notSent(message);
    message.slot = null;
    try {
      // The scope is set when the slot is known: finding it can take a reading of every slot, and nothing else
      // is to go out under a group's scope meanwhile.
      await atSlot(message.channel!, (slot) async {
        // Its turn can have come after another radio did.
        if (slot == null || !_sameRadio(message)) return;
        final scope = channelScope?.call(message.channel!);
        if (scope != null) await _setScope(scope);
        if (scope == null && _scopeLeft) await _scopeBack();
        message.ownScope = scope != null;
        try {
          await session.request(buildSendChannelTextMsgFrame(slot, message.text, timestamp: message.time), expect: const {respCodeOk});
          message.slot = slot;
        } finally {
          if (_scopeLeft) await _scopeBack();
        }
      });
    } on RadioException {
      _notSent(message);
      return;
    }
    if (message.slot == null) return _notSent(message);
    message.attempts++;
    if (!message.nearby) _set(message, DeliveryState.sent);
    _openWindow(message);
  });

  Future<void> _sendDirect(_Sending message) => _inTurn(() => _sendDirectNow(message));

  Future<void> _sendDirectNow(_Sending message) async {
    if (!_sameRadio(message)) return _notSent(message);
    if (_scopeLeft) await _scopeBack();
    final key = message.to!.publicKey;
    final Uint8List answer;
    try {
      await holds(message.to!);
      // That can have taken until another radio was there.
      if (!_sameRadio(message)) return _notSent(message);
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
    final span = wait > 0 ? Duration(milliseconds: wait) : repeatWindow;
    message.wait = span;
    if (message.byRadio && code != 0) {
      message.firstCode ??= code;
      message.waitForAck = _after(span + radioGrace, () => _notConfirmed(message));
      final early = _earlyNews.remove(code);
      if (early != null) _onRadioResend(early);
      return;
    }
    message.byRadio = false; // no code to hear news under: the one retry is made from here
    message.waitForAck = _after(span, () => _notConfirmed(message));
  }

  /// The radio refused, did not answer or no longer has the group: nothing went out this time.
  void _notSent(_Sending message) {
    if (message.state == DeliveryState.delivered) return;
    if (message.attempts > 0 && message.nearby) return;
    _set(message, message.attempts == 0 ? DeliveryState.failed : DeliveryState.notConfirmed);
  }

  /// The wait for a confirmation or a repeat is up.
  void _notConfirmed(_Sending message) {
    if (message.state != DeliveryState.sent && message.state != DeliveryState.heardNearby) return;
    if (message.byRadio || message.attempts >= 2) {
      if (!message.nearby) _set(message, DeliveryState.notConfirmed);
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
      if (_sameRadio(message)) {
        _outcomes.add(FloodOutcome(messageId: message.id, attempt: window.attempt, repeated: window.repeated || confirmed, ownScope: message.ownScope, nearby: message.nearby));
      }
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
    if (frame[0] == pushRadioResend) {
      _onRadioResend(frame);
      return;
    }
    final heard = HeardPacket.tryParse(frame);
    if (heard == null || !heard.isRelayed) return;
    _relays.add(heard);
    for (final window in _windows) {
      final message = window.message;
      if (window.repeated || !_isRepeatOf(message, heard)) continue;
      window.repeated = true;
      if (message.channel != null && (message.state == DeliveryState.sent || message.state == DeliveryState.heardNearby)) {
        _set(message, DeliveryState.repeated);
      }
    }
  }

  /// Somebody else's message came in channel [index] with no hops: what was just sent there was
  /// said within earshot.
  void heardNearby(int index) {
    for (final window in _windows) {
      final message = window.message;
      if (message.channel == null || message.slot != index || message.state != DeliveryState.sent || !_sameRadio(message)) continue;
      message.nearby = true;
      _set(message, DeliveryState.heardNearby);
    }
  }

  /// The radio's news of a message it tries again.
  void _onRadioResend(Uint8List frame) {
    if (frame.length < 11) return;
    final data = ByteData.sublistView(frame);
    final code = data.getUint32(2, Endian.little);
    final message = _awaited[code];
    if (message == null) {
      // The news can overtake the answer to the send; it is kept for the moment the code is known.
      if (frame[1] == resendNotTaken) {
        _earlyNews[code] = frame;
        if (_earlyNews.length > confirmationsKept) _earlyNews.remove(_earlyNews.keys.first);
      }
      return;
    }
    if (!message.byRadio || message.firstCode != code || message.state != DeliveryState.sent) return;
    message.waitForAck?.cancel();
    _timers.remove(message.waitForAck);
    switch (frame[1]) {
      case resendAgain:
        message.attempts = frame[6] + 1;
        final wait = data.getUint32(7, Endian.little);
        message.waitForAck = _after(
          (wait > 0 ? Duration(milliseconds: wait) : repeatWindow) + radioGrace,
          () => _notConfirmed(message),
        );
        _tell(message);
      case resendGaveUp:
        _set(message, DeliveryState.notConfirmed);
      case resendNotTaken:
        // Sent once and not tried again by the radio: the one retry is made from here, when the
        // time the radio gave for the send is up, as with a stock radio.
        message.byRadio = false;
        message.waitForAck = _after(message.wait, () => _notConfirmed(message));
      default:
        message.waitForAck = _after(radioGrace, () => _notConfirmed(message));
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
        byRadio: message.byRadio,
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
