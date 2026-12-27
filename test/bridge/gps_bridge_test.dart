import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stafett/bridge/gps_bridge.dart';
import 'package:stafett/bridge/guarded_link.dart';
import 'package:stafett/bridge/phone.dart';
import 'package:stafett/bridge/sender.dart';
import 'package:stafett/bridge/server.dart';
import 'package:stafett/bridge/shelf.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';

import '../radio/support.dart';

const String here = '> t=1798372800 pos=57.000001,14.000001 alt=100.0 alt_age=0.0 kmh=0.0 course=- sats=9 hdop=1.0 fix=3D age=0.4';

class FakePhone implements Phone {
  int elapsed = 5000;
  Map<String, double>? fix;
  final calls = <String>[];

  @override
  Future<void> start() async => calls.add('start');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<Look> look() async => Look(elapsed, fix);
}

/// Stands in for the server at the socket's place: what it has, and how it answers now.
class FakeServer extends GpsServer {
  FakeServer() : super('https://gps.example', 'k', 'node');

  Taken taken = Taken.yes;

  /// Readings with this text in them are refused, with all they came with.
  String? bad;
  Completer<void>? held;
  int requests = 0;

  /// The connection is so slow that no more than this many come over in time.
  int? most;
  final has = <(String, Map<String, Object?>)>[];
  final answers = <int, String>{};
  List<Command>? queue = [];
  final afters = <int>[];

  @override
  Future<Taken> sendReadings(String run, List<String> readings) async {
    requests++;
    await held?.future;
    if (taken != Taken.yes || readings.length > (most ?? 60)) return Taken.later;
    if (bad != null && readings.any((reading) => reading.contains(bad!))) return Taken.never;
    has.addAll([for (final reading in readings) (run, jsonDecode(reading) as Map<String, Object?>)]);
    return Taken.yes;
  }

  @override
  Future<Taken> sendAnswer(int id, String answer) async {
    if (taken == Taken.yes) answers[id] = answer;
    return taken;
  }

  @override
  Future<List<Command>?> commands(int after, {int wait = GpsServer.wait}) async {
    afters.add(after);
    return queue?.where((one) => one.id > after).toList();
  }
}

/// The real shelf, on a phone whose disk can be full.
class FullShelf implements Shelf {
  FullShelf(this._real);
  final Shelf _real;
  bool full = false;
  void Function()? onTake;
  Shelf get _shelf => full ? throw FullDisk() : _real;

  @override
  Future<void> close() => _shelf.close();
  @override
  Future<int> lastCommand() async => _shelf.lastCommand();
  @override
  Future<String?> setting(String name) async => _shelf.setting(name);
  @override
  Future<void> set(String name, String value) async => _shelf.set(name, value);
  @override
  Future<String> ran() async => _shelf.ran();
  @override
  Future<void> keep(String run, int n, String body, {String ran = ''}) async => _shelf.keep(run, n, body, ran: ran);
  @override
  Future<Pile?> oldest(int most) async => _shelf.oldest(most);
  @override
  Future<void> forget(Pile sent) async => _shelf.forget(sent);
  @override
  Future<void> setAside(String run, int n) async => _shelf.setAside(run, n);
  @override
  Future<void> tryAgain() async => _shelf.tryAgain();
  @override
  Future<(int, int)> count() async => _shelf.count();
  @override
  Future<void> take(int id, {String? given}) async {
    await _shelf.take(id, given: given);
    onTake?.call();
  }
  @override
  Future<void> notGiven(String text) async => _shelf.notGiven(text);
  @override
  Future<void> keepAnswer(int id, String answer) async => _shelf.keepAnswer(id, answer);
  @override
  Future<({int id, String answer})?> oldestAnswer() async => _shelf.oldestAnswer();
  @override
  Future<void> forgetAnswer(int id) async => _shelf.forgetAnswer(id);
  @override
  Future<void> setAnswerAside(int id) async => _shelf.setAnswerAside(id);
}

class FullDisk implements Exception {}

/// A radio whose link stays up while the phone takes no write, as Android does when it is busy.
class BusyLink extends ScriptedLink {
  bool refuse = false;

  /// The write finds the link gone.
  bool goes = false;

  /// The next write takes its time: completed when it has begun, and it ends as [end] does.
  Completer<void>? onItsWay;
  final end = Completer<void>();

  @override
  Future<void> send(Uint8List frame) async {
    if (refuse) throw const LinkException(LinkFault.other, 'busy');
    if (goes) {
      drop();
      throw const LinkException(LinkFault.radioGone, 'gone');
    }
    if (onItsWay case final way?) {
      onItsWay = null;
      way.complete();
      return end.future;
    }
    await super.send(frame);
  }
}

class HandTimer implements Timer {
  HandTimer(this.time, this.run);
  final Duration time;
  final void Function() run;
  @override
  bool isActive = true;
  @override
  int tick = 0;
  @override
  void cancel() => isActive = false;
}

void main() {
  late Directory folder;
  late FullShelf shelf;
  late BusyLink radio;
  late FakePhone phone;
  late FakeServer server;
  late GpsBridge bridge;
  late List<HandTimer> timers;

  /// What the radio's console says; null: nothing.
  late String? Function(String line) console;
  final lines = <String>[];

  Iterable<List<int>> onSend(Uint8List frame) sync* {
    switch (frame[0]) {
      case 22:
        yield deviceInfoFrame();
      case 1:
        yield selfInfoFrame();
      case 6:
        yield [0];
      case 66:
        final line = utf8.decode(frame.sublist(1));
        lines.add(line);
        final said = console(line);
        if (said != null) yield [29, ...utf8.encode(said)];
    }
  }

  GpsBridge make({String run = 'run1'}) => GpsBridge(
    link: radio,
    sender: Sender(shelf, server),
    phone: phone,
    run: run,
    now: () => DateTime.fromMillisecondsSinceEpoch(1798372800400),
    newTimer: (time, run) {
      final timer = HandTimer(time, run);
      timers.add(timer);
      return timer;
    },
  );

  /// The database works outside the event queue, so what is waited for is asked about.
  Future<void> until(bool Function() done) async {
    for (var i = 0; !done(); i++) {
      if (i == 2000) fail('it did not happen');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> rest() => Future<void>.delayed(const Duration(milliseconds: 60));

  /// Runs the timers of [time] that wait now.
  void pass(Duration time) {
    for (final timer in timers.where((timer) => timer.isActive && timer.time == time).toList()) {
      timer.isActive = false;
      timer.run();
    }
  }

  /// Lets [time] pass again and again until it has done its work: on a busy machine what ran before may
  /// not have come to its next wait yet.
  Future<void> passUntil(Duration time, bool Function() done) => until(() {
    if (!done()) pass(time);
    return done();
  });

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('bridge');
    shelf = FullShelf(await Shelf.open(databaseFactoryFfi, '${folder.path}/bridge.db'));
    radio = BusyLink()..onSend = onSend;
    phone = FakePhone();
    server = FakeServer();
    timers = [];
    lines.clear();
    console = (line) => line == 'gps nav' ? here : '> ok';
    bridge = make();
  });
  tearDown(() async {
    await bridge.stop();
    server.taken = Taken.yes;
    await bridge.send(); // one that runs still reads the shelf
    await shelf.close();
    folder.deleteSync(recursive: true);
  });

  Future<void> started() async {
    await bridge.start();
    await until(() => bridge.session.isStarted);
    await rest();
  }

  Future<List<Map<String, Object?>>> kept() async =>
      [for (final reading in (await shelf.oldest(100))?.readings ?? const <({int n, String body})>[]) jsonDecode(reading.body) as Map<String, Object?>];

  group('a reading', () {
    test('holds the radio\'s words, the times and the phone\'s place', () async {
      await started();
      phone.elapsed = 17400;
      phone.fix = {'t': 1798372800.1234, 'lat': 57.123456789, 'lon': 14.987654321, 'acc': 4.1000001, 'kmh': 0};
      await bridge.takeReading();
      final reading = (await kept()).single;
      expect(reading.remove('took'), isA<double>());
      expect(reading, {
        'n': 1,
        'up': 12.4,
        't': 1798372800.4,
        'nav': here,
        'phone': {'t': 1798372800.123, 'lat': 57.1234568, 'lon': 14.9876543, 'acc': 4.1, 'kmh': 0.0},
      });
      expect((bridge.taken, bridge.waiting, bridge.hasPosition, bridge.phoneHasPosition), (1, 1, true, true));
    });

    test('without a place from the phone, and with none from the radio', () async {
      await started();
      console = (_) => '> No fix, gps off';
      await bridge.takeReading();
      final reading = (await kept()).single;
      expect(reading['nav'], '> No fix, gps off');
      expect(reading.containsKey('phone'), isFalse);
      expect((bridge.hasPosition, bridge.phoneHasPosition), (false, false));
      console = (_) => here.replaceFirst('57.000001,14.000001', '-');
      await bridge.takeReading();
      expect(bridge.hasPosition, isFalse);
    });

    test('says nothing of the radio when it does not answer', () async {
      await started();
      console = (_) => null;
      final reading = bridge.takeReading();
      await until(() => lines.isNotEmpty);
      pass(const Duration(seconds: 5));
      await reading;
      expect((await kept()).single['nav'], '');
    });

    test('says nothing of the radio when it refuses the question', () async {
      await started();
      radio.onSend = (frame) => [
        [1, 2],
      ];
      await bridge.takeReading();
      expect((await kept()).single['nav'], '');
    });

    test('south and west is a position too', () async {
      await started();
      console = (_) => here.replaceFirst('57.000001,14.000001', '-57.000001,-14.000001');
      await bridge.takeReading();
      expect(bridge.hasPosition, isTrue);
    });

    test('is not made while the radio is away, or goes away in the middle', () async {
      await bridge.takeReading();
      expect(await kept(), isEmpty);
      await started();
      console = (_) => null;
      final reading = bridge.takeReading();
      await until(() => lines.isNotEmpty);
      radio.drop();
      await reading;
      expect(await kept(), isEmpty);
      expect(bridge.taken, 0);
      console = (_) => here;
      await radio.open();
      await until(() => bridge.session.isStarted);
      await bridge.takeReading();
      expect((await kept()).single['n'], 1, reason: 'the numbers go up by one');
    });

    test('is one at a time', () async {
      await started();
      console = (_) => null;
      final first = bridge.takeReading();
      await until(() => lines.isNotEmpty);
      await bridge.takeReading();
      expect(lines, hasLength(1));
      radio.fromRadio([29, ...utf8.encode(here)]);
      await first;
      expect(await kept(), hasLength(1));
    });

    test('is made at the interval, which holds over a restart', () async {
      await started();
      await passUntil(const Duration(seconds: GpsBridge.firstInterval), () => bridge.taken >= 1);
      await passUntil(const Duration(seconds: GpsBridge.firstInterval), () => bridge.taken >= 2);
      server.queue = [(id: 1, text: 'interval 60')];
      await bridge.fetch();
      await rest();
      final before = bridge.taken;
      pass(const Duration(seconds: GpsBridge.firstInterval));
      await rest();
      expect(bridge.taken, before, reason: 'the old interval is over');
      await passUntil(const Duration(seconds: 60), () => bridge.taken > before);
      await until(() => server.answers.containsKey(1));
      await bridge.stop();
      bridge = make(run: 'run2');
      await started();
      expect(bridge.interval, 60);
    });
  });

  group('sending', () {
    test('forgets a reading only when the server has it', () async {
      await started();
      await bridge.takeReading();
      server.taken = Taken.later;
      expect(await bridge.send(), isFalse);
      expect(bridge.waiting, 1);
      server.taken = Taken.yes;
      expect(await bridge.send(), isTrue);
      expect((server.has.single.$1, server.has.single.$2['n'], bridge.waiting), ('run1', 1, 0));
    });

    test('of a pile goes in parts, the runs apart', () async {
      for (var n = 1; n <= 150; n++) {
        await shelf.keep('old', n, '{"n":$n}');
      }
      await shelf.keep('new', 1, '{"n":1}');
      expect(await bridge.send(), isTrue);
      expect(server.requests, 4);
      expect([for (final (run, reading) in server.has) (run, reading['n'])], [for (var n = 1; n <= 150; n++) ('old', n), ('new', 1)]);
    });

    test('goes in smaller parts over a slow connection, and in large ones again after it', () async {
      for (var n = 1; n <= 100; n++) {
        await shelf.keep('r', n, '{"n":$n}');
      }
      server.most = 10;
      expect([for (var i = 0; i < 3; i++) await bridge.send()], [false, false, false]);
      expect(server.has, isEmpty, reason: '60, 30 and 15 were too many');
      expect(await bridge.send(), isFalse);
      expect(server.has, hasLength(7));
      server.most = null;
      final before = server.requests;
      expect(await bridge.send(), isTrue);
      expect(server.has, hasLength(100));
      expect(server.requests - before, 4, reason: '7, 14, 28 and the 44 that are left');
      server.taken = Taken.later;
      await shelf.keep('r', 101, '{"n":101}');
      expect(await bridge.send(), isFalse);
      server.taken = Taken.yes;
      expect(await bridge.send(), isTrue, reason: 'one at least');
    });

    test('that is refused altogether stops after a few, and all of it is tried again at the next start', () async {
      for (var n = 1; n <= 200; n++) {
        await shelf.keep('r', n, '{"n":$n}');
      }
      server.bad = '{';
      expect(await bridge.send(), isFalse);
      expect((bridge.refused, bridge.waiting), (Sender.mostAside, 200 - Sender.mostAside));
      expect(server.requests, lessThan(12));
      server.bad = null;
      await started();
      await until(() => server.has.length == 200);
    });

    test('sets aside the one the server never takes, and only that', () async {
      for (var n = 1; n <= 100; n++) {
        await shelf.keep('r', n, n == 37 ? '{"n":37,"x":"bad"}' : '{"n":$n}');
      }
      server.bad = 'bad';
      expect(await bridge.send(), isTrue);
      expect([for (final (_, reading) in server.has) reading['n']], [for (var n = 1; n <= 100; n++) if (n != 37) n]);
      expect((bridge.waiting, bridge.refused), (0, 1));
      expect(server.requests, lessThan(25));
    });

    test('is one at a time', () async {
      await shelf.keep('r', 1, '{"n":1}');
      server.held = Completer();
      final first = bridge.send();
      await until(() => server.requests == 1);
      final second = bridge.send();
      await rest();
      server.held!.complete();
      expect((await first, await second, server.requests), (true, true, 1));
    });

    test('goes on by itself, slower after a failure', () async {
      server.taken = Taken.later;
      await shelf.keep('old', 1, '{"n":1}');
      await started();
      await until(() => server.requests == 1);
      await rest();
      pass(GpsBridge.sendEvery);
      await rest();
      expect(server.requests, 1);
      server.taken = Taken.yes;
      await passUntil(GpsBridge.afterFailure, () => server.has.length == 1);
      await rest();
      await shelf.keep('old', 2, '{"n":2}');
      await passUntil(GpsBridge.sendEvery, () => server.has.length == 2);
    });

    test('an answer the server never takes is not in the way', () async {
      await shelf.keepAnswer(1, 'x');
      server.taken = Taken.never;
      expect(await bridge.send(), isTrue);
      expect(await shelf.oldestAnswer(), isNull);
    });
  });

  group('a command', () {
    test('is given to the radio, answered, and told of in the next reading', () async {
      await started();
      server.queue = [(id: 11, text: 'gps off'), (id: 12, text: 'gps on')];
      expect(await bridge.fetch(), isTrue);
      await until(() => server.answers.length == 2);
      expect(server.answers, {11: '> ok', 12: '> ok'});
      expect(lines, ['gps off', 'gps on']);
      await bridge.takeReading();
      await bridge.takeReading();
      expect([for (final reading in await kept()) reading['ran']], ['gps off; gps on', null]);
      await bridge.fetch();
      expect(server.afters.last, 12);
      expect(lines.where((line) => line != 'gps nav'), hasLength(2), reason: 'not twice');
    });

    test('that is not on the list never reaches the radio', () async {
      await started();
      final sent = radio.sent.length;
      server.queue = [(id: 1, text: 'advert'), (id: 2, text: 'get wifi.pwd'), (id: 3, text: 'interval 0'), (id: 4, text: 'gps on\nadvert')];
      await bridge.fetch();
      await until(() => server.answers.length == 4);
      expect(server.answers.values.toSet().single, startsWith('Refused by the phone'));
      expect((radio.sent.length, await shelf.lastCommand(), await shelf.ran()), (sent, 4, ''));
    });

    test('is not run again when the answer or the app is lost', () async {
      await started();
      console = (_) => null;
      server.queue = [(id: 5, text: 'gps off')];
      final running = bridge.fetch();
      await until(() => lines.isNotEmpty);
      expect((await shelf.lastCommand(), await shelf.ran()), (5, 'gps off'), reason: 'noted before the radio answers');
      pass(const Duration(seconds: 5));
      await running;
      await until(() => server.answers.isNotEmpty);
      expect(server.answers, {5: 'The radio did not answer'});
    });

    test('whose radio goes away in the middle says so, and the next one waits for the radio', () async {
      await started();
      console = (_) => null;
      server.queue = [(id: 5, text: 'ver'), (id: 6, text: 'clock')];
      final running = bridge.fetch();
      await until(() => lines.isNotEmpty);
      radio.drop();
      expect(await running, isTrue);
      await until(() => server.answers.isNotEmpty);
      expect(server.answers, {5: 'No contact with the radio'});
      expect(await shelf.lastCommand(), 5);
      console = (_) => '> ok';
      await radio.open();
      await until(() => bridge.session.isStarted);
      await bridge.fetch();
      await until(() => server.answers.length == 2);
      expect(lines, ['ver', 'clock']);
    });

    test('that never left the phone is not told of as given', () async {
      await started();
      await shelf.take(1, given: 'gps on');
      radio.refuse = true;
      server.queue = [(id: 5, text: 'gps off')];
      await bridge.fetch();
      await until(() => server.answers.isNotEmpty);
      expect(server.answers, {5: 'No contact with the radio'});
      expect(await shelf.ran(), 'gps on');
      expect(await shelf.lastCommand(), 5);
    });

    test('that was on its way when the link went is told of as given', () async {
      await started();
      radio.onItsWay = Completer();
      server.queue = [(id: 5, text: 'gps off')];
      final running = bridge.fetch();
      await until(() => radio.onItsWay == null);
      radio.drop();
      await running;
      expect(await shelf.ran(), 'gps off');
    });

    test('is judged by its own write, not by an older one that fails late', () async {
      await started();
      console = (_) => null;
      radio.onItsWay = Completer();
      server.queue = [(id: 5, text: 'ver')];
      final first = bridge.fetch();
      await until(() => radio.onItsWay == null);
      server.queue = [(id: 5, text: 'ver'), (id: 6, text: 'gps off')];
      // No answer, no end of the write, the quiet after it, and a reading that wants its turn.
      Future<void>? second;
      for (var i = 0; !lines.contains('gps off'); i++) {
        expect(i, lessThan(20));
        pass(const Duration(seconds: 5));
        await rest();
        if (server.answers.containsKey(5)) second ??= bridge.fetch();
      }
      await first;
      radio.end.completeError(const LinkException(LinkFault.other, 'busy'));
      await rest();
      radio.drop();
      await second;
      expect(await shelf.ran(), endsWith('gps off'));
    });

    test('whose link went just before it is not told of as given', () async {
      await started();
      shelf.onTake = radio.drop;
      server.queue = [(id: 5, text: 'gps off')];
      await bridge.fetch();
      expect(lines, isEmpty);
      expect(await shelf.ran(), '');
    });

    test('that finds the link gone', () async {
      await started();
      radio.goes = true;
      server.queue = [(id: 5, text: 'gps off')];
      console = (_) => null;
      await bridge.fetch();
      expect(await shelf.ran(), 'gps off', reason: 'the write itself found it: nobody knows');
      radio.goes = false;
      final link = GuardedLink(radio);
      await expectLater(link.send(Uint8List.fromList([1])), throwsA(isA<LinkException>()));
      expect(link.last!.given, isFalse);
    });

    test('that the phone gives up while a reading waits is not in that reading', () async {
      await started();
      radio.onItsWay = Completer();
      server.queue = [(id: 5, text: 'gps off')];
      final running = bridge.fetch();
      await until(() => radio.onItsWay == null);
      final reading = bridge.takeReading();
      await rest();
      radio.end.completeError(const LinkException(LinkFault.other, 'busy'));
      await running;
      await reading;
      expect((await kept()).single.containsKey('ran'), isFalse);
      expect(await shelf.ran(), '');
    });

    test('and a reading take turns: the reading tells of what was given before it', () async {
      await started();
      console = (line) => line == 'gps nav' ? here : null;
      server.queue = [(id: 5, text: 'gps off')];
      final running = bridge.fetch();
      await until(() => lines.isNotEmpty);
      final reading = bridge.takeReading();
      await rest();
      expect(lines, ['gps off']);
      radio.fromRadio([29, ...utf8.encode('> off')]);
      await running;
      await reading;
      expect((await kept()).single['ran'], 'gps off');
    });

    test('a long row of them is told of in more than one reading', () async {
      await started();
      server.queue = [for (var id = 1; id <= 40; id++) (id: id, text: 'get adc.multiplier')];
      await bridge.fetch();
      await bridge.takeReading();
      final ran = [for (final reading in await kept()) reading['ran']! as String];
      expect(ran.length, greaterThan(1));
      expect(ran.expand((text) => text.split('; ')), hasLength(40));
      expect(ran.every((text) => text.length <= 350), isTrue);
    });

    test('is asked for only while the radio is there, never in a storm, and later after a failure', () async {
      radio.refuseOpen = LinkFault.outOfRange;
      await bridge.start();
      pass(const Duration(seconds: 1));
      await rest();
      expect(server.afters, isEmpty);
      radio.refuseOpen = null;
      await passUntil(GpsBridge.afterFailure, () => bridge.session.isStarted);
      await passUntil(const Duration(seconds: 1), () => server.afters.isNotEmpty);
      await rest();
      expect(server.afters, hasLength(1), reason: 'an answer without a wait');
      server.queue = null;
      await passUntil(const Duration(seconds: 1), () => server.afters.length >= 2);
      await rest();
      pass(const Duration(seconds: 1));
      await rest();
      expect(server.afters, hasLength(2));
      pass(GpsBridge.afterFailure);
      await rest();
      await passUntil(const Duration(seconds: 1), () => server.afters.length >= 3);
    });
  });

  test('a phone that is full ends no loop', () async {
    await started();
    shelf.full = true;
    await rest();
    void passAll() =>
        [GpsBridge.sendEvery, GpsBridge.afterFailure, const Duration(seconds: 1), const Duration(seconds: GpsBridge.firstInterval)].forEach(pass);
    passAll();
    await rest();
    expect(bridge.taken, 0);
    shelf.full = false;
    final asked = server.afters.length;
    await until(() {
      final done = bridge.taken > 0 && server.has.isNotEmpty && server.afters.length > asked;
      if (!done) passAll();
      return done;
    });
  });

  group('the radio', () {
    test('that refuses its PIN is not tried again by itself, but at the button', () async {
      radio.refuseOpen = LinkFault.pairingRefused;
      await bridge.start();
      await rest();
      radio.refuseOpen = null;
      pass(GpsBridge.afterFailure);
      await rest();
      expect(bridge.linkState, LinkState.off);
      bridge.connect();
      await until(() => bridge.session.isStarted);
      bridge.connect();
      expect(bridge.linkState, LinkState.connected);
    });

    test('that takes no write at the start is asked again on the same link', () async {
      radio.refuse = true;
      await bridge.start();
      int pauses() => timers.where((timer) => timer.isActive && timer.time == GpsBridge.beforeRetry).length;
      await until(() => pauses() == 1);
      expect((bridge.linkState, bridge.session.isStarted), (LinkState.connected, false));
      radio.drop();
      radio.refuse = false;
      await radio.open();
      await rest();
      expect(pauses(), 1, reason: 'one loop');
      pass(GpsBridge.beforeRetry); // also when a second loop has begun the session already
      await until(() => bridge.session.isStarted);
      await rest();
      expect([for (final frame in radio.sent) if (frame[0] != 66) frame[0]], [22, 1, 6], reason: 'one start');
    });

    test('that does not answer at the start is asked again', () async {
      radio.onSend = null;
      await bridge.start();
      await until(() => radio.sent.isNotEmpty);
      await passUntil(const Duration(seconds: 5), () => radio.sent.length > 1);
      radio.onSend = onSend;
      await passUntil(const Duration(seconds: 5), () => bridge.session.isStarted);
    });

    test('gets only what begins a session and what is on the list', () async {
      await started();
      server.queue = [(id: 1, text: 'gps on'), (id: 2, text: 'advert')];
      await bridge.fetch();
      await bridge.takeReading();
      expect({for (final frame in radio.sent) frame[0]}, {22, 1, 6, 66});
      expect(lines, ['gps on', 'gps nav']);
    });
  });

  test('stopped, it lets go of the radio and the phone, and nothing goes on', () async {
    await started();
    await bridge.stop();
    expect(radio.state, LinkState.off);
    expect(phone.calls, ['start', 'stop']);
    final requests = server.requests, sent = radio.sent.length;
    for (final timer in timers.where((timer) => timer.isActive)) {
      timer.run();
    }
    await rest();
    expect((server.requests, radio.sent.length), (requests, sent));
    bridge.connect();
    expect(radio.state, LinkState.off);
  });

  test('each start has a run of its own, in letters the server takes', () {
    final runs = {for (var i = 0; i < 50; i++) GpsBridge(link: ScriptedLink(), sender: Sender(shelf, server), phone: phone).run};
    expect(runs, hasLength(50));
    expect(runs.every(RegExp(r'^[0-9a-z]{16}$').hasMatch), isTrue);
  });
}
