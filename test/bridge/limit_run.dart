import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stafett/bridge/gps_bridge.dart';
import 'package:stafett/bridge/sender.dart';
import 'package:stafett/bridge/server.dart';
import 'package:stafett/bridge/shelf.dart';

/// Hours of made-up readings through the real GPS service, behind a limit like the public address has:
/// 30 calls in 10 s, then 429 for 10 s. Not one of the ordinary tests, since it needs the service's own code:
///
///     GPS_API=/path/to/scripts/gps-api.py PYTHON=/path/to/python flutter test test/bridge/limit_run.dart
class Limit {
  Limit(this._server, this.to);

  static Future<Limit> open(int to) async {
    final limit = Limit(await ServerSocket.bind('127.0.0.1', 0), to);
    limit._server.listen((phone) => unawaited(limit._carry(phone)));
    return limit;
  }

  static const int most = 30;
  static const Duration within = Duration(seconds: 10), shut = Duration(seconds: 10);

  final ServerSocket _server;
  final int to;
  final Stopwatch _clock = Stopwatch()..start();
  final List<Duration> _calls = [];
  Duration _shutUntil = Duration.zero;
  int let = 0, refused = 0;
  int get port => _server.port;

  Future<void> close() => _server.close();

  /// One connection is one call: the app opens a new one each time.
  bool _full() {
    final now = _clock.elapsed;
    if (now < _shutUntil) return true;
    _calls
      ..removeWhere((at) => now - at >= within)
      ..add(now);
    if (_calls.length <= most) return false;
    _shutUntil = now + shut;
    _calls.clear();
    return true;
  }

  Future<void> _carry(Socket phone) async {
    unawaited(phone.done.catchError((_) => null));
    if (_full()) {
      refused++;
      phone.listen((_) {}, onError: (_) {});
      phone.write('HTTP/1.1 429 Too Many Requests\r\nContent-Type: text/html\r\nContent-Length: 17\r\nConnection: close\r\n\r\n<html>1015</html>');
      await phone.close().catchError((_) => null);
      return;
    }
    let++;
    final service = await Socket.connect('127.0.0.1', to);
    unawaited(service.done.catchError((_) => null));
    phone.listen(service.add, onError: (_) => service.destroy(), onDone: service.destroy);
    service.listen(phone.add, onError: (_) => phone.destroy(), onDone: phone.destroy);
  }
}

void main() {
  test('9,000 readings that waited all arrive once, in order, past the limit', () async {
    const pile = 9000;
    sqfliteFfiInit();
    final folder = Directory.systemTemp.createTempSync('limit');
    final data = Directory('${folder.path}/data')..createSync();
    await Process.run('chmod', ['700', data.path]);
    File('${data.path}/NOT-COPIED').createSync();
    final key = 'k' * 40;
    final service = await Process.start(
      Platform.environment['PYTHON'] ?? 'python3',
      [Platform.environment['GPS_API']!, '--dir', data.path, '--env', '/none', 'serve', '--port', '0'],
      environment: {'NODEMAP_API_KEY': key, 'NODEMAP_DEVICES': 'node'},
    );
    addTearDown(service.kill);
    final said = Completer<int>();
    service.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      final port = RegExp(r'listening on [^:]+:(\d+)').firstMatch(line);
      if (port != null) said.complete(int.parse(port[1]!));
    });
    final limit = await Limit.open(await said.future.timeout(const Duration(seconds: 10)));

    final shelf = await Shelf.open(databaseFactoryFfi, '${folder.path}/shelf.db');
    for (var n = 1; n <= pile; n++) {
      await shelf.keep('drive', n, jsonEncode({'n': n, 'phone': {'t': 1798372800 + n, 'lat': 10 + n / 1e5, 'lon': 20.0}}));
    }
    final server = GpsServer('http://127.0.0.1:${limit.port}', key, 'node');
    final sender = Sender(shelf, server);
    await sender.count();
    expect(sender.waiting, pile);

    // The app asks for commands all the while, and those calls count too.
    var asking = true, asked = 0, unanswered = 0;
    final commands = () async {
      while (asking) {
        asked++;
        final answer = await server.commands(0, wait: 1);
        if (answer == null) unanswered++;
        await Future<void>.delayed(answer == null ? GpsBridge.beforeRetry : Duration.zero);
      }
    }();
    final watch = Stopwatch()..start();
    var pauses = 0;
    while (!await sender.send()) {
      pauses++;
      // 150 posts of 60 readings, at most 30 calls a window with the questions for commands among them: about 6.
      expect(pauses, lessThan(10), reason: '${sender.waiting} still wait');
      await Future<void>.delayed(GpsBridge.afterFailure);
    }
    watch.stop();
    asking = false;
    await commands;
    expect(sender.waiting, 0);
    expect(sender.refused, 0, reason: 'a 429 says nothing about a reading');
    expect(limit.refused, greaterThan(0), reason: 'the limit was never met');

    final stored = [
      for (final file in data.listSync().whereType<File>().where((file) => file.path.endsWith('-gps.jsonl')))
        for (final line in file.readAsLinesSync())
          if (jsonDecode(line) case {'kind': 'reading', 'n': final int n}) n,
    ];
    expect(stored, [for (var n = 1; n <= pile; n++) n]);
    // ignore: avoid_print
    print('$pile readings in ${watch.elapsed.inSeconds} s with $pauses pauses; ${limit.let} calls let through and '
        '${limit.refused} answered 429; $asked questions for commands, $unanswered without an answer');
    await shelf.close();
    await limit.close();
    folder.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
