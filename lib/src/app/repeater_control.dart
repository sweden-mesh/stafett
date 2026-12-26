import 'dart:async';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import '../link/link.dart';
import '../radio/contact.dart';
import '../radio/inbox.dart';
import '../radio/outbox.dart';
import '../radio/radio_exception.dart';
import '../radio/radio_session.dart';

/// How a login to a repeater ended.
enum LoginResult {
  /// The repeater took the admin password.
  owner,

  /// The repeater refused the password, or took it only as a guest's: Stafett has no guest
  /// functions (NEWCOMER-APP-27, answer 2), so that is no login here.
  refused,

  /// No answer came in time, or the radio refused to send the request.
  noAnswer,

  /// The phone's own radio could not be reached: no link, a link that went off during the wait, or
  /// a radio that did not take the request (NEWCOMER-APP-33). Not the repeater's fault.
  outOfReach,

  /// Only another of the owner's radios holds the repeater, and the one in use has no room for it.
  radioFull,
}

/// Remote control of a repeater over the mesh, through the companion radio, as upstream's companion
/// firmware offers it (examples/companion_radio/MyMesh.cpp) and meshcore-open uses it:
///
/// - login: command 26, the repeater's whole key and the password. The radio answers "sent"
///   (response 6: flood flag, tag, its estimate of the round trip in ms, 4 bytes little endian), and
///   later pushes 0x85 (login success: is-admin byte, the first 6 bytes of the repeater's key, ...)
///   or 0x86 (login failed: a reserved byte, the 6 bytes of the key);
/// - status: command 27 and the key; "sent"; push 0x87: a reserved byte, the 6 bytes of the key,
///   then the repeater's RepeaterStats as it keeps them (examples/simple_repeater/MyMesh.h);
/// - a command line: command 2 of the CLI data type to the first 6 bytes of the key; "sent"; the
///   answer is a direct message of the same type from the repeater, which the [Inbox] fetches;
/// - neighbours: the command line's `neighbors`, one `<key 8 hex>:<seconds ago>:<SNR x 4>` a line,
///   or `-none-` (examples/simple_repeater/MyMesh.cpp, formatNeighborsReply).
///
/// Each wait for a push lasts the radio's estimate and [slack] more, and ends with
/// [LoginResult.noAnswer]. A request made with no link fails at once, and one whose link goes off
/// during its wait ends then: both are [LoginResult.outOfReach], and [outOfReach] says so after a
/// status or a command line that gave null. Nothing here is retried: a person taps again.
class RepeaterControl {
  RepeaterControl(this.session, this.inbox, {Timer Function(Duration, void Function()) newTimer = Timer.new, this.slack = defaultSlack})
    : _newTimer = newTimer;

  /// Added to the radio's estimate of the round trip.
  static const Duration defaultSlack = Duration(seconds: 10);

  final RadioSession session;
  final Inbox inbox;
  final Duration slack;
  final Timer Function(Duration, void Function()) _newTimer;

  bool _unreachable = false;

  /// Sees to it that the phone's radio holds the repeater, before every request, as [Outbox.holds].
  Future<void> Function(Contact repeater) holds = (_) async {};

  Future<Uint8List> _ask(Contact repeater, Uint8List command) async {
    await holds(repeater);
    return session.request(command, expect: const {respCodeSent});
  }

  /// The time the repeater stamped its last answer to [command] with: its own clock, so it is known
  /// without asking (simple_repeater/MyMesh.cpp, onPeerDataRecv). Null before the first answer; read it only after an
  /// answer, since the next line in the queue may be on its way already.
  DateTime? get clock => _clock;
  DateTime? _clock;

  /// The last request ended because the phone's own radio could not be reached, or no radio is
  /// connected now. What a null from [status], [command] or [neighbours] means: true is "the radio is
  /// out of reach", false is "no answer from the repeater".
  bool get outOfReach => _unreachable || !session.isStarted;

  /// A request the radio did not take because it could not be reached, rather than one it refused.
  static bool _unreached(RadioException error) => error is RadioTimeout || error is RadioLinkLost || error is RadioNotStarted;

  /// Logs in to [repeater] with [password].
  Future<LoginResult> login(Contact repeater, String password) async {
    final prefix = repeater.publicKey.sublist(0, 6);
    final push = _awaitPush(
      (frame) => (frame[0] == pushCodeLoginSuccess || frame[0] == pushCodeLoginFail) && _hasPrefix(frame, 2, prefix),
    );
    try {
      final sent = await _ask(repeater, buildSendLoginFrame(Uint8List.fromList(repeater.publicKey), password));
      _unreachable = false;
      push.start(_estimate(sent) + slack);
    } on RadioException catch (error) {
      push.cancel();
      _unreachable = _unreached(error);
      if (error is RadioNoRoom) return LoginResult.radioFull;
      return _unreachable ? LoginResult.outOfReach : LoginResult.noAnswer;
    }
    final frame = await push.future;
    if (push.gone) _unreachable = true;
    if (frame == null) return push.gone ? LoginResult.outOfReach : LoginResult.noAnswer;
    if (frame[0] == pushCodeLoginSuccess && frame.length > 1 && frame[1] != 0) return LoginResult.owner;
    return LoginResult.refused;
  }

  /// Reads [repeater]'s status. Null when no answer came.
  Future<RepeaterStatus?> status(Contact repeater) async {
    final prefix = repeater.publicKey.sublist(0, 6);
    final push = _awaitPush((frame) => frame[0] == pushCodeStatusResponse && _hasPrefix(frame, 2, prefix));
    try {
      final sent = await _ask(repeater, buildSendStatusRequestFrame(Uint8List.fromList(repeater.publicKey)));
      _unreachable = false;
      push.start(_estimate(sent) + slack);
    } on RadioException catch (error) {
      push.cancel();
      _unreachable = _unreached(error);
      return null;
    }
    final frame = await push.future;
    if (push.gone) _unreachable = true;
    return frame == null ? null : RepeaterStatus.parse(frame.sublist(8));
  }

  /// The command lines in flight: one at a time, since an answer names only its sender, not the
  /// line it answers.
  Future<void> _lines = Future<void>.value();

  /// Sends one line to [repeater]'s command line and gives its answer. Null when none came. Lines
  /// go one at a time, each after the last one's answer or wait.
  Future<String?> command(Contact repeater, String line) {
    final result = _lines.then((_) => _command(repeater, line));
    _lines = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<String?> _command(Contact repeater, String line) async {
    final prefix = repeater.publicKey.sublist(0, 6);
    final done = Completer<String?>();
    Timer? timer;
    final replies = inbox.cliReplies.listen((message) {
      if (!done.isCompleted && _hasPrefix(Uint8List.fromList(message.senderKeyPrefix), 0, prefix)) {
        _clock = DateTime.fromMillisecondsSinceEpoch(message.senderTime * 1000);
        done.complete(message.text);
      }
    });
    var gone = false;
    final link = session.link.states.listen((state) {
      if (state == LinkState.connected || done.isCompleted) return;
      gone = true;
      done.complete(null);
    });
    try {
      final sent = await _ask(
        repeater,
        // The phone's clock, never 0: a time of 0 is the serial console's privilege on a repeater.
        // A newer companion radio puts its own clock there anyway.
        buildSendCliCommandFrame(Uint8List.fromList(repeater.publicKey), line),
      );
      _unreachable = false;
      if (!done.isCompleted) {
        timer = _newTimer(_estimate(sent) + slack, () {
          if (!done.isCompleted) done.complete(null);
        });
      }
    } on RadioException catch (error) {
      if (_unreached(error)) gone = true;
      if (!done.isCompleted) done.complete(null);
    }
    final answer = await done.future;
    timer?.cancel();
    await replies.cancel();
    await link.cancel();
    if (answer == null) _unreachable = gone;
    return answer;
  }

  /// The repeaters [repeater] hears directly. Null when no answer came.
  Future<List<Neighbour>?> neighbours(Contact repeater) async {
    final answer = await command(repeater, 'neighbors');
    return answer == null ? null : Neighbour.parseAll(answer);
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

  _PushWait _awaitPush(bool Function(Uint8List frame) wanted) => _PushWait(session.pushes, session.link.states, wanted, _newTimer);
}

/// One push that is waited for: listened for before the command goes out, so that a quick answer
/// is not missed, and given up at the end of its time, or at once when the link goes off.
class _PushWait {
  _PushWait(Stream<Uint8List> pushes, Stream<LinkState> states, bool Function(Uint8List) wanted, this._newTimer) {
    _subscription = pushes.listen((frame) {
      if (frame.isNotEmpty && wanted(frame)) _end(frame);
    });
    _states = states.listen((state) {
      if (state == LinkState.connected || _done.isCompleted) return;
      gone = true;
      _end(null);
    });
  }

  /// The wait ended because the link went off.
  bool gone = false;
  late final StreamSubscription<LinkState> _states;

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
    _states.cancel();
    _done.complete(frame);
  }
}

/// A repeater's status, as its RepeaterStats has it: all little endian.
/// ```
///  0  battery mV u16     2  queue u16          4  noise floor i16    6  last RSSI i16
///  8  packets heard u32 12  packets sent u32  16  airtime sent s u32 20  uptime s u32
/// 24  sent flood u32    28  sent direct u32   32  heard flood u32   36  heard direct u32
/// 40  errors u16        42  last SNR x4 i16   44  direct dups u16   46  flood dups u16
/// 48  airtime heard s u32                     52  receive errors u32
/// ```
/// An older repeater sends less: what is missing is null.
class RepeaterStatus {
  const RepeaterStatus({
    required this.batteryMv,
    required this.queue,
    required this.noiseFloor,
    required this.lastRssi,
    required this.packetsHeard,
    required this.packetsSent,
    required this.airtimeSent,
    required this.uptime,
    this.errors,
    this.lastSnr,
    this.airtimeHeard,
  });

  final int batteryMv;
  final int queue;
  final int noiseFloor;
  final int lastRssi;
  final int packetsHeard;
  final int packetsSent;
  final Duration airtimeSent;
  final Duration uptime;
  final int? errors;

  /// dB.
  final double? lastSnr;
  final Duration? airtimeHeard;

  /// Throws [RadioBadFrame] when [data] is shorter than the first 24 bytes.
  static RepeaterStatus parse(Uint8List data) {
    if (data.length < 24) throw RadioBadFrame('repeater status', data.length, 24);
    final d = ByteData.sublistView(data);
    return RepeaterStatus(
      batteryMv: d.getUint16(0, Endian.little),
      queue: d.getUint16(2, Endian.little),
      noiseFloor: d.getInt16(4, Endian.little),
      lastRssi: d.getInt16(6, Endian.little),
      packetsHeard: d.getUint32(8, Endian.little),
      packetsSent: d.getUint32(12, Endian.little),
      airtimeSent: Duration(seconds: d.getUint32(16, Endian.little)),
      uptime: Duration(seconds: d.getUint32(20, Endian.little)),
      errors: data.length >= 42 ? d.getUint16(40, Endian.little) : null,
      lastSnr: data.length >= 44 ? d.getInt16(42, Endian.little) / 4 : null,
      airtimeHeard: data.length >= 52 ? Duration(seconds: d.getUint32(48, Endian.little)) : null,
    );
  }
}

/// A repeater its repeater hears directly.
class Neighbour {
  const Neighbour(this.keyStart, this.heardAgo, this.snr);

  /// The first 4 bytes of its key, as 8 hex digits in lower case.
  final String keyStart;
  final Duration heardAgo;

  /// dB.
  final double snr;

  /// The lines of a `neighbors` answer, strongest first. A line that does not read is left out.
  static List<Neighbour> parseAll(String answer) {
    final all = <Neighbour>[];
    for (final line in answer.split('\n')) {
      final parts = line.trim().split(':');
      if (parts.length != 3) continue;
      final ago = int.tryParse(parts[1]);
      final snr = int.tryParse(parts[2]);
      if (ago == null || snr == null || !RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(parts[0])) continue;
      all.add(Neighbour(parts[0].toLowerCase(), Duration(seconds: ago), snr / 4));
    }
    all.sort((a, b) => b.snr.compareTo(a.snr));
    return all;
  }
}
