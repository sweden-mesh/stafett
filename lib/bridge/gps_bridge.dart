import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../src/link/link.dart';
import '../src/radio/lou_radio.dart';
import '../src/radio/radio_exception.dart';
import '../src/radio/radio_session.dart';
import 'command_list.dart';
import 'guarded_link.dart';
import 'phone.dart';
import 'server.dart';
import 'shelf.dart';

/// Asks the radio where its GPS says it is, puts the phone's own place beside it and hands both to
/// our server, and gives the radio the commands that wait there. What each reading holds is said in
/// the server's guide (gps-api.md).
class GpsBridge extends ChangeNotifier {
  GpsBridge({
    required Link link,
    required this.shelf,
    required this.server,
    required this.phone,
    this.now = DateTime.now,
    this.newTimer = Timer.new,
    String? run,
  }) : _link = GuardedLink(link),
       run = run ?? _newRun() {
    session = RadioSession(_link, now: now, newTimer: newTimer);
    _states = _link.states.listen((state) {
      if (state == LinkState.connected) unawaited(_begin());
      notifyListeners();
    });
  }

  static const Duration sendEvery = Duration(seconds: 10);
  static const Duration afterFailure = Duration(seconds: 30);
  static const Duration beforeRetry = Duration(seconds: 5);
  /// Seconds. The phone's position is compared for the radio's own second, between two readings that may be
  /// five seconds apart at most.
  static const int firstInterval = 2;

  /// So many readings are set aside before the server gets a rest.
  static const int mostAside = 3;

  /// So much of `ran` fits in a reading of 1,000 bytes beside everything else.
  static const int mostRan = 300;

  /// Faults that another try can mend. The others need the person at the phone.
  static const Set<LinkFault?> _tryAgain = {LinkFault.outOfRange, LinkFault.radioGone, LinkFault.other};

  static String _newRun() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(36).toRadixString(36)).join();
  }

  final GuardedLink _link;
  final Shelf shelf;
  final GpsServer server;
  final Phone phone;
  final DateTime Function() now;
  final Timer Function(Duration, void Function()) newTimer;

  /// New for each start of the bridge.
  final String run;

  late final RadioSession session;
  late final StreamSubscription<LinkState> _states;
  Timer? _next;
  int _began = 0;
  int _n = 0;
  bool _on = false;
  bool _asking = false;
  bool _beginning = false;
  Future<void> _turn = Future<void>.value();
  Future<bool>? _sending;

  /// Seconds between two readings.
  int interval = firstInterval;

  /// For the screen.
  LinkState get linkState => _link.state;
  LinkFault? get fault => _link.fault;
  int waiting = 0;
  int refused = 0;
  int get taken => _n;

  /// Whether the last answer from the radio held a position. Never which.
  bool? hasPosition;
  bool phoneHasPosition = false;

  Future<void> start() async {
    _on = true;
    interval = int.parse(await shelf.setting('interval') ?? '$firstInterval');
    await phone.start();
    _began = (await phone.look()).elapsed;
    await shelf.tryAgain();
    await _count();
    unawaited(_open());
    _schedule();
    unawaited(_sendLoop());
    unawaited(_commandLoop());
  }

  Future<void> stop() async {
    _on = false;
    _next?.cancel();
    await _states.cancel();
    await session.dispose();
    await _link.close();
    await phone.stop();
  }

  Future<void> _pause(Duration time) {
    final over = Completer<void>();
    newTimer(time, over.complete);
    return over.future;
  }

  /// The first connection. After a drop a Bluetooth link connects again by itself.
  Future<void> _open() async {
    while (_on) {
      try {
        return await _link.open();
      } on LinkException catch (error) {
        if (!_tryAgain.contains(error.fault)) return;
      }
      await _pause(afterFailure);
    }
  }

  /// The person's button, after a fault that only they can mend.
  void connect() {
    if (_link.state == LinkState.off) unawaited(_open());
  }

  /// Begins the session, for as long as the link is there: one write that the phone refuses ends the
  /// start and not the link. One such loop at a time, also when the link goes and comes back in a pause.
  Future<void> _begin() async {
    if (_beginning) return;
    _beginning = true;
    while (_on && _link.state == LinkState.connected) {
      try {
        await session.start();
        break;
      } on RadioException {
        await _pause(beforeRetry);
      }
    }
    _beginning = false;
    notifyListeners();
  }

  void _schedule() {
    _next?.cancel();
    if (!_on) return;
    // The next one is set before this one is taken, so that a slow answer does not move the rest.
    _next = newTimer(Duration(seconds: interval), () {
      _schedule();
      unawaited(_tried(takeReading));
    });
  }

  /// False when [work] said so, or failed: a full disk must not end a loop.
  Future<bool> _tried(Future<Object?> Function() work) async {
    try {
      return await work() != false;
    } on Exception catch (error) {
      debugPrint('GPS bridge: ${error.runtimeType}');
      return false;
    }
  }

  /// One thing at a time with the radio, so that a reading tells of a command that was given, and
  /// never of one that is still on its way.
  Future<T> _alone<T>(Future<T> Function() work) {
    final mine = _turn.then((_) => work());
    _turn = mine.then<void>((_) {}, onError: (_) {});
    return mine;
  }

  static double _round(double value, int decimals) => double.parse(value.toStringAsFixed(decimals));

  /// Asks the radio once and keeps what it said. Nothing is kept while it is not connected: then
  /// there is a hole in the readings, and the report counts holes.
  Future<void> takeReading() async {
    if (_asking) return;
    _asking = true;
    try {
      await _alone(_read);
    } on RadioException {
      return; // the link went, or is not started: no reading
    } finally {
      _asking = false;
    }
  }

  Future<void> _read() async {
    final ran = await shelf.ran();
    final took = Stopwatch()..start();
    String nav;
    try {
      nav = await runConsole(session, 'gps nav');
    } on RadioTimeout {
      nav = '';
    } on RadioRefused {
      nav = '';
    }
    took.stop();
    final look = await phone.look();
    final at = now().millisecondsSinceEpoch / 1000;
    final n = _n + 1;
    await shelf.keep(
      run,
      n,
      jsonEncode({
        'n': n,
        'up': (look.elapsed - _began) / 1000,
        't': at,
        'nav': nav,
        'took': took.elapsedMilliseconds / 1000,
        if (ran.isNotEmpty) 'ran': ran,
        if (look.fix case final fix?)
          'phone': {
            for (final MapEntry(:key, :value) in fix.entries)
              key: _round(value, switch (key) {
                'lat' || 'lon' => 7,
                't' => 3,
                _ => 1,
              }),
          },
      }),
      ran: ran,
    );
    _n = n;
    hasPosition = nav.contains(' pos=') && !nav.contains(' pos=- ');
    phoneHasPosition = look.fix != null;
    await _count();
  }

  Future<void> _count() async {
    final (left, aside) = await shelf.count();
    waiting = left;
    refused = aside;
    notifyListeners();
  }

  /// Hands over all that waits, answers first. False when the server could not take it now, or refused
  /// so many that more is wrong than a reading. A call
  /// while one is running gets that one's end.
  Future<bool> send() => _sending ??= _send().whenComplete(() => _sending = null);

  /// How many readings go in the next part.
  int _most = GpsServer.most;

  Future<bool> _send() async {
    while (true) {
      final answer = await shelf.oldestAnswer();
      if (answer == null) break;
      switch (await server.sendAnswer(answer.id, answer.answer)) {
        case Taken.yes:
          await shelf.forgetAnswer(answer.id);
        case Taken.never:
          await shelf.setAnswerAside(answer.id);
        case Taken.later:
          return false;
      }
    }
    // One reading that the server refuses makes it refuse all it came with: then half as many, down
    // to that one, which is set aside.
    var aside = 0;
    while (true) {
      final batch = await shelf.oldest(_most);
      if (batch == null) return true;
      switch (await server.sendReadings(batch.run, [for (final reading in batch.readings) reading.body])) {
        case Taken.yes:
          await shelf.forget(batch);
          _most = min(_most * 2, GpsServer.most);
        case Taken.never when batch.readings.length == 1:
          await shelf.setAside(batch.run, batch.readings.single.n);
          if (++aside == mostAside) {
            await _count();
            return false;
          }
        case Taken.never:
          _most = batch.readings.length ~/ 2;
        case Taken.later:
          // On a slow connection the server hangs up before a large part is over.
          _most = max(1, batch.readings.length ~/ 2);
          return false;
      }
      await _count();
    }
  }

  Future<void> _sendLoop() async {
    while (_on) {
      await _pause(await _tried(send) ? sendEvery : afterFailure);
      notifyListeners();
    }
  }

  /// Asks for commands and runs them. One that comes while the radio is away is left at the server,
  /// where it waits ten minutes at most. False when the server gave no usable answer.
  Future<bool> fetch({int wait = GpsServer.wait}) async {
    final commands = await server.commands(await shelf.lastCommand(), wait: wait);
    if (commands == null) return false;
    for (final command in commands) {
      if (!session.isStarted) break;
      await shelf.keepAnswer(command.id, await _run(command));
    }
    if (commands.isNotEmpty) unawaited(_tried(send));
    return true;
  }

  Future<String> _run(Command command) async {
    final seconds = intervalOf(command.text);
    if (seconds != null) {
      await shelf.take(command.id);
      await shelf.set('interval', '$seconds');
      interval = seconds;
      _schedule();
      return 'A reading every $seconds s';
    }
    if (!commandAllowed(command.text)) {
      await shelf.take(command.id);
      return 'Refused by the phone: not on its list';
    }
    if ((await shelf.ran()).length > mostRan) await takeReading();
    return _alone(() => _give(command));
  }

  Future<String> _give(Command command) async {
    final before = _link.last;
    await shelf.take(command.id, given: command.text);
    try {
      return await runConsole(session, command.text);
    } on RadioTimeout {
      return 'The radio did not answer';
    } on RadioException {
      final write = _link.last;
      if (identical(write, before) || !write!.given) await shelf.notGiven(command.text);
      return 'No contact with the radio';
    }
  }

  Future<void> _commandLoop() async {
    while (_on) {
      if (session.isStarted && !await _tried(fetch)) await _pause(afterFailure);
      // Never at once: an answer that comes without the wait would make this a storm.
      await _pause(const Duration(seconds: 1));
    }
  }
}
