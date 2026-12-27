import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stafett/bridge/gps_bridge.dart';
import 'package:stafett/bridge/phone.dart';
import 'package:stafett/bridge/sender.dart';
import 'package:stafett/bridge/server.dart';
import 'package:stafett/bridge/shelf.dart';
import 'package:stafett/src/link/scripted_link.dart';

import '../radio/support.dart';

/// A made-up drive through the real GPS service, over a connection that is cut in every way a
/// hotspot can cut it. Not one of the ordinary tests, since it needs the service's own code:
///
///     GPS_API=/path/to/scripts/gps-api.py PYTHON=/path/to/python flutter test test/bridge/outage_run.dart
enum Way {
  open,

  /// No contact: the connection is refused at once.
  gone,

  /// Out of reach: the connection is taken and nothing ever comes back.
  silent,

  /// The server gets the readings, and its answer is lost.
  answerLost,

  /// The connection ends in the middle of what the phone sends.
  halfSent,

  /// A login page in place of the server, which says 200 to everything.
  loginPage,
}

/// Stands between the phone and the service.
class Hotspot {
  Hotspot(this._server, this.to);

  static Future<Hotspot> open(int to) async {
    final spot = Hotspot(await ServerSocket.bind('127.0.0.1', 0), to);
    spot._server.listen((phone) => unawaited(spot._carry(phone)));
    return spot;
  }

  final ServerSocket _server;

  /// The service's port, a new one when it has started again.
  int to;
  Way way = Way.open;
  int bytes = 0;
  int get port => _server.port;

  Future<void> close() => _server.close();

  Future<void> _carry(Socket phone) async {
    final now = way;
    unawaited(phone.done.catchError((_) => null));
    if (now == Way.gone) return phone.destroy();
    if (now == Way.silent) {
      phone.listen((_) {}, onError: (_) {});
      return;
    }
    if (now == Way.loginPage) {
      phone.listen((_) => phone
        ..write('HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 18\r\nConnection: close\r\n\r\n<html>Log in</html')
        ..close().ignore(), onError: (_) {});
      return;
    }
    final service = await Socket.connect('127.0.0.1', to);
    unawaited(service.done.catchError((_) => null));
    var sent = 0;
    phone.listen((part) {
      sent += part.length;
      bytes += part.length;
      if (now == Way.halfSent && sent > 400) {
        service.add(part.sublist(0, part.length ~/ 2));
        unawaited(service.flush().whenComplete(service.destroy));
        phone.destroy();
        return;
      }
      service.add(part);
    }, onError: (_) => service.destroy(), onDone: () => service.destroy());
    service.listen((part) => now == Way.answerLost ? phone.destroy() : phone.add(part),
        onError: (_) => phone.destroy(), onDone: () => phone.destroy());
  }
}

class WalkingPhone implements Phone {
  int seconds = 0;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<Look> look() async => Look(seconds * 1000, {
    't': 1798372800.0 + seconds, 'lat': 10 + seconds / 1e5, 'lon': 20.0, 'acc': 4, 'alt_sea': 100, 'alt_acc': 3, 'kmh': 20, 'course': 1,
  });
}

class NoTimer implements Timer {
  @override
  bool isActive = true;
  @override
  int tick = 0;
  @override
  void cancel() => isActive = false;
}

void main() {
  test('every reading is there once and in order, however the hotspot goes', () async {
    sqfliteFfiInit();
    final folder = Directory.systemTemp.createTempSync('outage');
    final data = Directory('${folder.path}/data')..createSync();
    await Process.run('chmod', ['700', data.path]);
    File('${data.path}/NOT-COPIED').createSync();
    final script = Platform.environment['GPS_API']!, python = Platform.environment['PYTHON'] ?? 'python3';
    final key = 'k' * 40;
    final env = {'NODEMAP_API_KEY': key, 'NODEMAP_DEVICES': 'node'};
    final common = [script, '--dir', data.path, '--env', '/none'];
    late Process service;
    Future<int> serve() async {
      service = await Process.start(python, [...common, 'serve', '--port', '0'], environment: env);
      addTearDown(service.kill);
      final said = Completer<int>();
      service.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        final port = RegExp(r'listening on [^:]+:(\d+)').firstMatch(line);
        if (port != null) said.complete(int.parse(port[1]!));
      });
      return said.future.timeout(const Duration(seconds: 10));
    }

    final spot = await Hotspot.open(await serve());

    final shelf = await Shelf.open(databaseFactoryFfi, '${folder.path}/shelf.db');
    final phone = WalkingPhone();
    final given = <String>[];
    Iterable<List<int>> radio(Uint8List frame) sync* {
      switch (frame[0]) {
        case 22:
          yield deviceInfoFrame();
        case 1:
          yield selfInfoFrame();
        case 6:
          yield [0];
        case 66:
          final line = utf8.decode(frame.sublist(1));
          if (line != 'gps nav') given.add(line);
          yield [
            29,
            ...utf8.encode(line == 'gps nav'
                ? '> t=${1798372800 + phone.seconds} pos=${(10 + phone.seconds / 1e5).toStringAsFixed(6)},20.000000 alt=100.0 alt_age=0.0 kmh=20.0 course=1.0 sats=9 hdop=1.0 fix=3D age=0.4'
                : '> ok'),
          ];
      }
    }

    Future<GpsBridge> start(String run) async {
      final server = GpsServer('http://127.0.0.1:${spot.port}', key, 'node', timeout: const Duration(milliseconds: 1500));
      final bridge = GpsBridge(
        link: ScriptedLink()..onSend = radio,
        sender: Sender(shelf, server),
        phone: phone,
        run: run,
        newTimer: (_, _) => NoTimer(), // the drive below says when, so that an hour takes a minute
      );
      await bridge.start();
      while (!bridge.session.isStarted) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return bridge;
    }

    var bridge = await start('first');
    final taken = <String, int>{};
    var tries = 0;

    /// Readings every 2 s and a try to send every 30 s, as the app does after a failure.
    Future<void> drive(Way way, int seconds) async {
      spot.way = way;
      for (var s = 0; s < seconds; s += 2) {
        phone.seconds += 2;
        await bridge.takeReading();
        taken[bridge.run] = bridge.taken;
        if (s % 30 == 28) {
          tries++;
          await bridge.send();
        }
      }
    }

    for (var round = 0; round < 3; round++) {
      for (final way in Way.values) {
        await drive(way, way == Way.open ? 60 : 90);
        if (way == Way.answerLost) {
          // The machine at home starts again just when the phone does not know what arrived.
          service.kill(ProcessSignal.sigkill);
          await service.exitCode;
          spot.to = await serve();
        }
      }
    }
    final piled = bridge.waiting;
    expect(piled, greaterThan(0));

    // An hour without a network, and the app is closed and started again in the middle of it.
    final asked = await Process.run(python, [...common, 'queue', 'node', 'gps period 0'], environment: env);
    expect(asked.exitCode, 0, reason: '${asked.stderr}');
    await drive(Way.gone, 1800);
    await bridge.stop();
    bridge = await start('second');
    await drive(Way.gone, 1800);
    expect(await bridge.fetch(wait: 0), isFalse);
    final hour = bridge.waiting;

    spot
      ..way = Way.open
      ..bytes = 0;
    final watch = Stopwatch()..start();
    expect(await bridge.send(), isTrue);
    watch.stop();
    final bytes = spot.bytes;
    expect(bridge.waiting, 0);
    expect(bridge.refused, 0);
    expect(await bridge.fetch(wait: 0), isTrue);
    expect(await bridge.fetch(wait: 0), isTrue);
    expect(given, ['gps period 0'], reason: 'a command that waited is run once');
    await drive(Way.open, 30);

    final stored = <String, List<int>>{};
    for (final file in data.listSync().whereType<File>().where((file) => file.path.endsWith('-gps.jsonl'))) {
      for (final line in file.readAsLinesSync()) {
        final record = jsonDecode(line) as Map<String, Object?>;
        if (record['kind'] == 'reading') (stored['${record['run']}'] ??= []).add(record['n']! as int);
      }
    }
    for (final MapEntry(:key, :value) in taken.entries) {
      expect(stored[key], [for (var n = 1; n <= value; n++) n], reason: 'run $key');
    }
    expect(stored.keys, unorderedEquals(taken.keys));
    // ignore: avoid_print
    print('$taken readings, $tries tries on the way, $hour waiting after the hour: '
        '${watch.elapsedMilliseconds} ms and $bytes bytes to empty it (${(bytes / hour).round()} a reading)');
    await bridge.stop();
    await shelf.close();
    await spot.close();
    folder.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 9)));
}
