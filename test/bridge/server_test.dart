import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/bridge/server.dart';

void main() {
  late HttpServer socket;
  late GpsServer server;
  late Future<void> Function(HttpRequest) answer;
  final asked = <({String method, Uri uri, String? key, Object? body})>[];

  Future<void> say(HttpRequest request, int status, [String body = '']) async {
    request.response.statusCode = status;
    request.response.write(body);
    await request.response.close();
  }

  setUp(() async {
    asked.clear();
    socket = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    socket.listen((request) async {
      final body = await utf8.decodeStream(request);
      asked.add((
        method: request.method,
        uri: request.uri,
        key: request.headers.value('X-API-Key'),
        body: body.isEmpty ? null : jsonDecode(body),
      ));
      await answer(request);
    });
    server = GpsServer('http://127.0.0.1:${socket.port}', 'the key', 'node', timeout: const Duration(milliseconds: 400));
  });
  tearDown(() => socket.close(force: true));

  test('readings go as the server wants them', () async {
    answer = (request) => say(request, 200, '{"new": 1}');
    expect(await server.sendReadings('r1', ['{"n":1,"nav":"> å"}']), Taken.yes);
    expect(asked.single.uri.path, '/gps/readings');
    expect((asked.single.method, asked.single.key), ('POST', 'the key'));
    expect(asked.single.body, {
      'device': 'node',
      'run': 'r1',
      'readings': [
        {'n': 1, 'nav': '> å'},
      ],
    });
    expect(server.status, 200);
  });

  test('only the service\'s own answer means that it has them', () async {
    for (final body in ['', 'Log in to the network', '[]', '{}', '{"new": "1"}']) {
      answer = (request) => say(request, 200, body);
      expect(await server.sendReadings('r1', ['{"n":1}']), Taken.later, reason: body);
    }
  });

  test('refused for good, or to be tried later', () async {
    for (final (status, taken) in [(400, Taken.never), (413, Taken.never), (401, Taken.later), (403, Taken.later), (404, Taken.later), (500, Taken.later), (503, Taken.later), (507, Taken.later)]) {
      answer = (request) => say(request, status, '{"new": 1}');
      expect(await server.sendReadings('r1', ['{"n":1}']), taken, reason: '$status');
      expect(await server.sendAnswer(1, 'x'), taken, reason: '$status');
      expect(server.status, status);
    }
  });

  test('no answer, a slow one and one that never ends are to be tried later', () async {
    answer = (request) => say(request, 200);
    await server.sendAnswer(1, 'x');
    expect(server.status, 200);
    answer = (request) => Completer<void>().future;
    expect(await server.sendAnswer(1, 'x'), Taken.later);
    expect(server.status, 0);
    answer = (request) async {
      request.response.bufferOutput = false;
      final timer = Timer.periodic(const Duration(milliseconds: 1), (_) => request.response.write('x' * 65536));
      await request.response.done.catchError((_) {}).whenComplete(timer.cancel);
    };
    expect(await server.commands(0, wait: 0), isNull);
    await socket.close(force: true);
    expect(await server.sendAnswer(1, 'x'), Taken.later);
  });

  test('the key does not follow a redirect', () async {
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var visits = 0;
    other.listen((request) {
      visits++;
      request.response.close();
    });
    answer = (request) async {
      request.response.headers.set('location', 'http://127.0.0.1:${other.port}/');
      await say(request, 302);
    };
    expect(await server.commands(0, wait: 0), isNull);
    expect(await server.sendAnswer(1, 'x'), Taken.later);
    expect(visits, 0);
    await other.close(force: true);
  });

  test('the key goes over https, or to the phone itself', () {
    for (final address in ['http://gps.example', 'http://127.0.0.1.example', 'http://localhost', 'gps.example', '', 'https://', 'ftp://127.0.0.1']) {
      expect(() => GpsServer(address, 'k', 'd'), throwsArgumentError, reason: address);
    }
    for (final device in ['', 'a b', 'a.b', 'å', 'x' * 33, 'a\n']) {
      expect(() => GpsServer('https://gps.example', 'k', device), throwsArgumentError, reason: device);
    }
    GpsServer('https://gps.example', 'k', 'a-B_9' * 6);
    GpsServer('http://127.0.0.1:8788', 'k', 'd');
  });

  test('the answer to a command', () async {
    answer = (request) => say(request, 200);
    expect(await server.sendAnswer(12, '> on'), Taken.yes);
    expect(asked.single.uri.path, '/gps/answers');
    expect(asked.single.body, {'device': 'node', 'id': 12, 'answer': '> on'});
  });

  test('commands: what is after the last one, in order, and nothing that is not one', () async {
    answer = (request) => say(
      request,
      200,
      '{"commands": [{"id": 9, "text": "gps on"}, {"id": 5, "text": "old"}, {"id": 7, "text": "ver"}, {"id": "8", "text": "x"}, {"id": 8}, 3, {"id": ${DateTime.now().millisecondsSinceEpoch + 90000000}, "text": "gps"}]}',
    );
    expect(await server.commands(5), [(id: 7, text: 'ver'), (id: 9, text: 'gps on')]);
    expect(asked.single.uri.path, '/gps/commands');
    expect(asked.single.uri.queryParameters, {'device': 'node', 'after': '5', 'wait': '25'});
    for (final body in ['{"commands": 3}', '[]', '', '{']) {
      answer = (request) => say(request, 200, body);
      expect(await server.commands(5), isNull, reason: body);
    }
    answer = (request) => say(request, 200, '{"commands": [], "x": "${'x' * (1 << 20)}"}');
    expect(await server.commands(5), isNull, reason: 'over 1 MB');
    answer = (request) => say(request, 401);
    expect(await server.commands(5), isNull);
  });

  test('a question that waits for a command may take the wait longer', () async {
    answer = (request) async {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await say(request, 200, '{"commands": []}');
    };
    expect(await server.commands(0, wait: 1), isEmpty);
  });

  test('an address with a path keeps it', () async {
    answer = (request) => say(request, 200);
    for (final end in ['', '/']) {
      await GpsServer('http://127.0.0.1:${socket.port}/a$end', 'k', 'd').sendAnswer(1, 'x');
    }
    expect(asked.map((one) => one.uri.path), ['/a/gps/answers', '/a/gps/answers']);
  });
}
