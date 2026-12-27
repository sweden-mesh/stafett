import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import '../link/link.dart';
import 'device_info.dart';
import 'preset.dart';
import 'radio_exception.dart';
import 'self_info.dart';

/// One request waiting for its answer.
class _Waiting {
  _Waiting(this.command, this.collect, this.end);

  final int command;

  /// Codes of the frames that belong to the answer and are not its last.
  final Set<int> collect;

  /// Codes of the frame that ends the answer.
  final Set<int> end;
  final List<Uint8List> frames = [];
  final Completer<List<Uint8List>> answer = Completer<List<Uint8List>>();
  Timer? timer;
}

/// The conversation with one radio over a [Link]: the start handshake, and one request at a time.
///
/// The rules:
/// - the radio answers commands in order and its answers carry no number, so only one request is on
///   the link at a time; a second one waits for the first to end;
/// - the answer to a request is the next frame whose first byte is one of the codes the request
///   expects. The error frame (response 1) fails the request, unless the request expects it;
/// - a frame whose first byte is 0x80 or more is a push: the radio sent it unasked. It is never an
///   answer and goes to [pushes];
/// - any other frame nobody waits for is dropped;
/// - an answer of several frames ([requestMany]) is every frame with a code the request collects, up
///   to and with the first frame that ends it;
/// - a request with no answer within [timeout] fails with [RadioTimeout]. In an answer of several
///   frames the time is counted from the last frame that came;
/// - the answers carry no number, so after a timeout a late answer could be taken for the answer to
///   the next request. So after a timeout the next command is held back until the radio has sent no
///   answer frame for [settle]; what comes in that time is dropped;
/// - when the link leaves "connected", the waiting request fails at once with [RadioLinkLost] and the
///   session is not started until [start] is called again.
/// No clock of its own: the caller passes [now].
class RadioSession {
  RadioSession(
    this.link, {
    required this.now,
    this.timeout = defaultTimeout,
    Duration? settle,
    this.appName = 'Stafett',
    this.newTimer = Timer.new,
  }) : settle = settle ?? timeout {
    _frames = link.frames.listen(_onFrame);
    _states = link.states.listen(_onState);
  }

  static const Duration defaultTimeout = Duration(seconds: 5);

  /// The first code of the frames the radio sends unasked.
  static const int firstPushCode = 0x80;

  /// The longest name the firmware keeps, in UTF-8 bytes: its `node_name[32]` less the zero at the
  /// end (NodePrefs.h). The firmware cuts a longer name at that byte, even inside a letter; the
  /// frame builder cuts at a whole letter instead.
  static const int maxNameBytes = maxNameSize - 1;

  final Link link;

  /// The phone's time. Read once per [start], for the radio's clock.
  final DateTime Function() now;

  /// How long a request waits for its answer.
  final Duration timeout;

  /// How long the radio must be quiet after a timeout before the next command goes out. The same as
  /// [timeout] when nothing else is said.
  final Duration settle;

  /// Makes every timer of the session and of what is built on it. A test passes its own, so that no
  /// test waits.
  final Timer Function(Duration, void Function()) newTimer;

  /// The name the app gives the radio at app start. The firmware only logs it.
  final String appName;

  final StreamController<Uint8List> _pushes = StreamController<Uint8List>.broadcast();
  final StreamController<void> _starts = StreamController<void>.broadcast();
  late final StreamSubscription<Uint8List> _frames;
  late final StreamSubscription<LinkState> _states;
  Future<void> _turn = Future<void>.value();
  _Waiting? _waiting;
  bool _unsettled = false;
  Timer? _quietTimer;
  Completer<void>? _quiet;
  bool _started = false;
  DeviceInfo? _deviceInfo;
  SelfInfo? _selfInfo;
  bool _clockSet = false;

  /// True from the end of a [start] that succeeded until the link goes off.
  bool get isStarted => _started && link.state == LinkState.connected;

  /// What the radio is. Null while not started.
  DeviceInfo? get deviceInfo => isStarted ? _deviceInfo : null;

  /// Who the radio is. Null while not started.
  SelfInfo? get selfInfo => isStarted ? _selfInfo : null;

  /// What the radio last said of itself, also while it is away. Null until it has been there.
  SelfInfo? get lastSelfInfo => _selfInfo;

  /// Whether the radio took the phone's time at the last [start]. The firmware refuses a time
  /// earlier than its own (MyMesh.cpp, CMD_SET_DEVICE_TIME), and that does not fail the start.
  bool get clockSet => isStarted && _clockSet;

  /// Whole frames the radio sent unasked (first byte 0x80 or more), as they came.
  Stream<Uint8List> get pushes => _pushes.stream;

  /// One event after each [start] that succeeded.
  Stream<void> get starts => _starts.stream;

  /// The start a companion radio expects, on a link that is already connected: device query, app
  /// start, then the radio's clock from [now]. Throws a [RadioException] and stays not started when
  /// any step fails, except a refused clock.
  Future<void> start() async {
    _started = false;
    _run++;
    final device = DeviceInfo.parse(await _exchange(buildDeviceQueryFrame(), const {respCodeDeviceInfo}));
    final self = SelfInfo.parse(await _exchange(buildAppStartFrame(appName: appName), const {respCodeSelfInfo}));
    final seconds = now().millisecondsSinceEpoch ~/ 1000;
    final clock = await _exchange(buildSetDeviceTimeFrame(seconds), const {respCodeOk, respCodeErr});
    _deviceInfo = device;
    _selfInfo = self;
    _clockSet = clock[0] == respCodeOk;
    _started = true;
    _startCount++;
    _starts.add(null);
  }

  /// Sends one command and gives the radio's answer: the next frame that starts with one of
  /// [expect]. Throws [RadioNotStarted] before [start], [RadioRefused] on the error frame,
  /// [RadioTimeout] and [RadioLinkLost].
  Future<Uint8List> request(Uint8List command, {required Set<int> expect}) {
    if (!isStarted) return Future<Uint8List>.error(const RadioNotStarted());
    return _exchange(command, expect);
  }

  /// Sends one command whose answer is several frames: every frame that starts with one of
  /// [collect], then one that starts with one of [end]. Gives them all, in order, the last one too.
  /// No other command goes out before the last frame came. Fails as [request] does.
  Future<List<Uint8List>> requestMany(Uint8List command, {required Set<int> collect, required Set<int> end}) {
    if (!isStarted) return Future<List<Uint8List>>.error(const RadioNotStarted());
    return _exchangeMany(command, collect, end);
  }

  /// Gives the radio a new name, and [selfInfo] has it once the radio says OK. Spaces around the name
  /// are dropped, an empty name is refused with [ArgumentError], and a name over [maxNameBytes] is
  /// cut at the last whole letter that fits.
  Future<void> setName(String name) async {
    final wanted = name.trim();
    if (wanted.isEmpty) throw ArgumentError.value(name, 'name', 'a radio needs a name');
    final command = buildSetAdvertNameFrame(wanted);
    await request(command, expect: const {respCodeOk});
    _selfInfo = _selfInfo?.withName(utf8.decode(command.sublist(1)));
  }

  /// Sets the radio's frequency, bandwidth, spreading factor and coding rate, and [selfInfo] has
  /// them once the radio says OK. The radio uses them at once and keeps them. Nothing else in the
  /// app sends this command: it is for the owner's press of a button.
  ///
  /// Command 11 is the code, the frequency in kHz and the bandwidth in Hz, each 4 bytes little
  /// endian, then the spreading factor and the coding rate, one byte each (MyMesh.cpp,
  /// CMD_SET_RADIO_PARAMS; upstream's builder names the frequency Hz, the firmware divides it by
  /// 1000 to get MHz). The optional byte after them, "repeat as a client", is not sent, which the
  /// firmware reads as off: it allows that mode only on three frequencies that are no country's
  /// preset. The firmware refuses values outside 150 to 2500 MHz, 7 to 500 kHz, SF 5 to 12 and CR 5
  /// to 8 ([RadioRefused]).
  ///
  /// [clientRepeat], when given, is sent as that byte: the radio check passes the value it just read
  /// ([readClientRepeat]), so that a Fix of the radio settings leaves it as the owner had it.
  Future<void> setRadioParameters(RadioParameters parameters, {bool? clientRepeat}) async {
    await request(
      buildSetRadioParamsFrame(
        parameters.frequencyKhz,
        parameters.bandwidthHz,
        parameters.spreadingFactor,
        parameters.codingRate,
        clientRepeat: clientRepeat,
      ),
      expect: const {respCodeOk},
    );
    _selfInfo = _selfInfo?.withRadio(
      frequencyKhz: parameters.frequencyKhz,
      bandwidthHz: parameters.bandwidthHz,
      spreadingFactor: parameters.spreadingFactor,
      codingRate: parameters.codingRate,
    );
  }

  /// Sets the radio's transmit power in dBm (command 12, MyMesh.cpp CMD_SET_RADIO_TX_POWER). The
  /// radio uses it at once; [selfInfo] has it after [reread]. Nothing in the app sends it but the
  /// owner's Fix in the radio check.
  Future<void> setTxPower(int dbm) => request(buildSetRadioTxPowerFrame(dbm), expect: const {respCodeOk});

  /// Asks the radio now whether it repeats as a client (device info, version code 9 and later);
  /// null for a firmware too old to say. Fails as [request] does.
  Future<bool?> readClientRepeat() async =>
      DeviceInfo.parse(await request(buildDeviceQueryFrame(), expect: const {respCodeDeviceInfo})).repeats;

  /// Asks the radio again who it is and how it is set (app start, as [start] does) and keeps the
  /// answer in [selfInfo]: the read-back after a change. Fails as [request] does.
  Future<SelfInfo> reread() async {
    final self = SelfInfo.parse(await request(buildAppStartFrame(appName: appName), expect: const {respCodeSelfInfo}));
    _selfInfo = self;
    return self;
  }

  /// Stops listening to the link. The link itself stays as it is.
  Future<void> dispose() async {
    _started = false;
    _fail(const RadioLinkLost());
    await _frames.cancel();
    await _states.cancel();
    await _pushes.close();
    await _starts.close();
  }

  Future<Uint8List> _exchange(Uint8List command, Set<int> expect) async =>
      (await _exchangeMany(command, const {}, expect)).last;

  /// How many times [start] succeeded: what was read in an earlier one may have changed since.
  int get startCount => _startCount;
  int _startCount = 0;

  /// Counts the starts: a command asked for in one is never sent in the next, where the radio may be
  /// another.
  int _run = 0;

  Future<List<Uint8List>> _exchangeMany(Uint8List command, Set<int> collect, Set<int> end) {
    final before = _turn, run = _run;
    final done = Completer<void>();
    _turn = done.future;
    return () async {
      await before;
      try {
        return await _one(command, collect, end, run);
      } finally {
        done.complete();
      }
    }();
  }

  Future<List<Uint8List>> _one(Uint8List command, Set<int> collect, Set<int> end, int run) async {
    if (_unsettled) await _untilQuiet();
    if (run != _run) throw const RadioLinkLost();
    final waiting = _Waiting(command[0], collect, end);
    final answer = waiting.answer.future..ignore();
    _waiting = waiting;
    _arm(waiting);
    try {
      // The write is waited for too, so that the next command never goes in the middle of it. One
      // that never ends is given up when the answer is: at its time limit, or when the link goes.
      final written = link.send(command);
      final frames = await Future.any([written.then((_) => answer), answer]);
      await _ended(written);
      return frames;
    } on LinkException {
      throw const RadioLinkLost();
    } finally {
      waiting.timer?.cancel();
      if (identical(_waiting, waiting)) _waiting = null;
    }
  }

  /// Ends with [write], or at the time limit when it hangs.
  Future<void> _ended(Future<void> write) async {
    final late = Completer<void>();
    final timer = newTimer(timeout, late.complete);
    try {
      await Future.any([write, late.future]);
    } finally {
      timer.cancel();
    }
  }

  /// Starts the wait for the next frame of [waiting] anew.
  void _arm(_Waiting waiting) {
    waiting.timer?.cancel();
    waiting.timer = newTimer(timeout, () {
      if (!identical(_waiting, waiting)) return;
      _unsettled = true;
      _fail(RadioTimeout(waiting.command, timeout));
    });
  }

  /// Ends when the radio has sent no answer frame for [settle].
  Future<void> _untilQuiet() {
    final quiet = _quiet = Completer<void>();
    _restartQuiet();
    return quiet.future;
  }

  void _restartQuiet() {
    _quietTimer?.cancel();
    _quietTimer = newTimer(settle, () {
      _unsettled = false;
      _quietTimer = null;
      _quiet?.complete();
      _quiet = null;
    });
  }

  void _onFrame(Uint8List frame) {
    if (frame.isEmpty) return;
    final code = frame[0];
    if (code >= firstPushCode) {
      if (!_pushes.isClosed) _pushes.add(frame);
      return;
    }
    if (_quietTimer != null) _restartQuiet();
    final waiting = _waiting;
    if (waiting == null) return;
    if (waiting.end.contains(code)) {
      _waiting = null;
      waiting.frames.add(frame);
      waiting.answer.complete(waiting.frames);
    } else if (waiting.collect.contains(code)) {
      waiting.frames.add(frame);
      _arm(waiting);
    } else if (code == respCodeErr) {
      _fail(RadioRefused(waiting.command, frame.length > 1 ? frame[1] : 0));
    }
  }

  void _onState(LinkState state) {
    if (state == LinkState.connected) return;
    _started = false;
    _fail(const RadioLinkLost());
  }

  void _fail(RadioException why) {
    final waiting = _waiting;
    if (waiting == null) return;
    _waiting = null;
    waiting.answer.completeError(why);
  }
}
