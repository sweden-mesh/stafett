import 'dart:async';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import 'incoming_message.dart';
import 'radio_exception.dart';
import 'radio_session.dart';

/// Fetches the messages the radio holds for the app.
///
/// The radio keeps received messages in a queue and says "messages waiting" (push 0x83) for each
/// one. The app takes them one at a time with "next message" (command 10) until the radio answers
/// "no more messages" (response 10). The rules:
/// - a drain runs once after every start of the session and at every push 0x83;
/// - one drain at a time: a push that comes during a drain makes the drain ask once more after its
///   "no more messages", so nothing is left behind and no two drains run side by side;
/// - each request goes through the session's one-at-a-time core, so a drain never takes another
///   command's answer;
/// - while [waitAtStart] says so at a start, neither the start nor a push drains, until [release]: the radio
///   keeps its messages for as long as what they are about is not known;
/// - only plain text goes out on [messages]. A direct message of the CLI data type is a repeater's
///   answer to a command sent to it, and goes out on [cliReplies] instead. Other text types (signed,
///   CLI command) are counted in [dropped]; frames too short to read are counted in [malformed].
///   All are gone from the radio's queue all the same.
class Inbox {
  Inbox(this.session) {
    _pushes = session.pushes.listen((frame) {
      if (frame[0] == pushCodeMsgWaiting && !_held) _quietly();
    });
    _starts = session.starts.listen((_) {
      _ending = false;
      _held = waitAtStart();
      if (!_held) _quietly();
    });
  }

  static const Set<int> _answers = {
    respCodeContactMsgRecv,
    respCodeContactMsgRecvV3,
    respCodeChannelMsgRecv,
    respCodeChannelMsgRecvV3,
    respCodeNoMoreMessages,
  };

  final RadioSession session;

  /// Asked at every start of the session.
  bool Function() waitAtStart = () => false;
  bool _held = false;

  /// Whether the messages stay in the radio until [release].
  bool get isHeld => _held;

  /// Ends the wait of [waitAtStart], and takes what came meanwhile.
  void release() {
    if (!_held) return;
    _held = false;
    _quietly();
  }

  final StreamController<IncomingMessage> _messages = StreamController<IncomingMessage>.broadcast();
  final StreamController<DirectMessage> _cliReplies = StreamController<DirectMessage>.broadcast();
  late final StreamSubscription<Uint8List> _pushes;
  late final StreamSubscription<void> _starts;
  Future<void>? _draining;
  bool _again = false;
  bool _ending = false;
  int _dropped = 0;
  int _malformed = 0;

  /// Plain text messages, direct and channel, in the order the radio gave them.
  Stream<IncomingMessage> get messages => _messages.stream;

  /// A repeater's answers to commands sent to it (direct messages of the CLI data type).
  Stream<DirectMessage> get cliReplies => _cliReplies.stream;

  /// Messages taken from the radio and not passed on because they were not plain text.
  int get dropped => _dropped;

  /// Message frames taken from the radio that were too short to read.
  int get malformed => _malformed;

  /// Takes messages from the radio until it has no more. When a drain is already running, that one
  /// asks once more at its end and this call ends with it. Throws a [RadioException] when the
  /// radio fails; the messages taken before that have gone out.
  Future<void> drain() {
    final running = _draining;
    if (running != null) {
      _again = true;
      return running;
    }
    return _draining = _drain().whenComplete(() => _draining = null);
  }

  /// Before the link is closed: takes no more from the radio, and ends when the answer to what is asked already is
  /// handed on. A message the radio has let go of is then not lost with the link. The rest stay in the radio
  /// until the session's next start. The wait is one question's time at most, also when other commands are ahead.
  Future<void> finish() async {
    _ending = true;
    final draining = _draining;
    if (draining == null) return;
    final enough = Completer<void>();
    final timer = session.newTimer(session.timeout, enough.complete);
    try {
      await Future.any([draining, enough.future]);
    } on RadioException {
      // It has nothing more to say.
    } finally {
      timer.cancel();
    }
  }

  /// Stops listening to the session.
  Future<void> dispose() async {
    await _pushes.cancel();
    await _starts.cancel();
    await _messages.close();
    await _cliReplies.close();
  }

  Future<void> _drain() async {
    do {
      _again = false;
      while (!_ending) {
        // Read before the answer: the link can be gone when that is handed on.
        final radio = session.selfInfo?.publicKey;
        final frame = await session.request(buildSyncNextMessageFrame(), expect: _answers);
        if (frame[0] == respCodeNoMoreMessages) break;
        final IncomingMessage message;
        try {
          message = IncomingMessage.parse(frame, radio: radio);
        } on RadioBadFrame {
          _malformed++;
          continue;
        }
        if (message is DirectMessage && message.textType == txtTypeCliData) {
          if (!_cliReplies.isClosed) _cliReplies.add(message);
        } else if (!message.isPlain) {
          _dropped++;
        } else if (!_messages.isClosed) {
          _messages.add(message);
        }
      }
    } while (_again && !_ending);
    // The radio may hold more: nobody who waited for an empty queue goes on as if it were.
    if (_ending) throw const RadioLinkLost();
  }

  /// A drain nobody waits for: a radio that fails is not an error here, the next push or start
  /// drains again.
  void _quietly() {
    drain().catchError((Object _) {}, test: (e) => e is RadioException);
  }
}
