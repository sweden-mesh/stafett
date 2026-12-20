import 'dart:async';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import '../radio/contact.dart';
import '../radio/radio_exception.dart';
import '../radio/radio_session.dart';

/// How a login to a repeater ended.
enum LoginResult {
  /// The repeater took the admin password.
  owner,

  /// The repeater refused the password, or took it only as a guest's: Stafett has no guest
  /// functions (NEWCOMER-APP-27, answer 2), so that is no login here.
  refused,

  /// No answer came in time, or the radio could not send the request.
  noAnswer,
}

/// Remote control of a repeater over the mesh, through the companion radio, as upstream's companion
/// firmware offers it (examples/companion_radio/MyMesh.cpp) and meshcore-open uses it:
///
/// - login: command 26, the repeater's whole key and the password. The radio answers "sent"
///   (response 6: flood flag, tag, its estimate of the round trip in ms, 4 bytes little endian), and
///   later pushes 0x85 (login success: is-admin byte, the first 6 bytes of the repeater's key, ...)
///   or 0x86 (login failed: a reserved byte, the 6 bytes of the key);
///
/// Each wait for a push lasts the radio's estimate and [slack] more, and ends with
/// [LoginResult.noAnswer]. Nothing here is retried: a person taps again.
class RepeaterControl {
  RepeaterControl(this.session, {Timer Function(Duration, void Function()) newTimer = Timer.new, this.slack = defaultSlack})
    : _newTimer = newTimer;

  /// Added to the radio's estimate of the round trip.
  static const Duration defaultSlack = Duration(seconds: 10);

  final RadioSession session;
  final Duration slack;
  final Timer Function(Duration, void Function()) _newTimer;

  /// Logs in to [repeater] with [password].
  Future<LoginResult> login(Contact repeater, String password) async {
    final prefix = repeater.publicKey.sublist(0, 6);
    final push = _awaitPush(
      (frame) => (frame[0] == pushCodeLoginSuccess || frame[0] == pushCodeLoginFail) && _hasPrefix(frame, 2, prefix),
    );
    try {
      final sent = await session.request(buildSendLoginFrame(Uint8List.fromList(repeater.publicKey), password), expect: {respCodeSent});
      push.start(_estimate(sent) + slack);
    } on RadioException {
      push.cancel();
      return LoginResult.noAnswer;
    }
    final frame = await push.future;
    if (frame == null) return LoginResult.noAnswer;
    if (frame[0] == pushCodeLoginSuccess && frame.length > 1 && frame[1] != 0) return LoginResult.owner;
    return LoginResult.refused;
  }

  static Duration _estimate(Uint8List sent) =>
      sent.length >= 10 ? Duration(milliseconds: ByteData.sublistView(sent).getUint32(6, Endian.little)) : Duration.zero;

  static bool _hasPrefix(Uint8List frame, int at, List<int> prefix) {
    if (frame.length < at + prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (frame[at + i] != prefix[i]) return false;
    }
    return true;
  }

  _PushWait _awaitPush(bool Function(Uint8List frame) wanted) => _PushWait(session.pushes, wanted, _newTimer);
}

/// One push that is waited for: listened for before the command goes out, so that a quick answer
/// is not missed, and given up at the end of its time.
class _PushWait {
  _PushWait(Stream<Uint8List> pushes, bool Function(Uint8List) wanted, this._newTimer) {
    _subscription = pushes.listen((frame) {
      if (frame.isNotEmpty && wanted(frame)) _end(frame);
    });
  }

  final Timer Function(Duration, void Function()) _newTimer;
  final Completer<Uint8List?> _done = Completer<Uint8List?>();
  late final StreamSubscription<Uint8List> _subscription;
  Timer? _timer;

  Future<Uint8List?> get future => _done.future;

  void start(Duration wait) {
    if (_done.isCompleted) return;
    _timer = _newTimer(wait, () => _end(null));
  }

  void cancel() => _end(null);

  void _end(Uint8List? frame) {
    if (_done.isCompleted) return;
    _timer?.cancel();
    _subscription.cancel();
    _done.complete(frame);
  }
}
