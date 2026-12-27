import 'dart:convert';
import 'dart:io';

/// How the server took something: it has it, it will never take it, or it is to be tried later.
enum Taken { yes, never, later }

typedef Command = ({int id, String text});

/// Our own GPS service (planning: gps-api.md). The key goes to this one address only: over https,
/// or to the phone itself, which is a cable on the bench, and never on to where a redirect points.
class GpsServer {
  GpsServer(String address, this.key, this.device, {this.timeout = const Duration(seconds: 20)})
    : _address = Uri.parse(address) {
    final local = _address.scheme == 'http' && _address.host == '127.0.0.1';
    if (!RegExp(r'^[A-Za-z0-9_-]{1,32}$').hasMatch(device)) {
      throw ArgumentError('The device\'s name takes 1 to 32 letters, digits, - and _');
    }
    if (!local && (_address.scheme != 'https' || _address.host.isEmpty)) {
      throw ArgumentError('The server\'s address has to begin with https://');
    }
  }

  final Uri _address;
  final String key;
  final String device;
  final Duration timeout;

  /// The most readings in one request: 1,000 bytes each and 64 KB in all.
  static const int most = 60;

  /// The server's longest wait for a command, in seconds.
  static const int wait = 25;

  static const int _mostBytes = 1 << 20;

  /// The last status, for the screen. 0: no answer.
  int status = 0;

  /// The answer's text when the status is 200, else null.
  Future<String?> _ask(String method, String path, {Object? body, Map<String, String>? question, Duration? limit}) async {
    final client = HttpClient()..connectionTimeout = timeout;
    Future<String?> run() async {
      final uri = _address.replace(path: '${_address.path.replaceFirst(RegExp(r'/$'), '')}$path', queryParameters: question);
      final request = await client.openUrl(method, uri);
      request.followRedirects = false;
      request.headers.set('X-API-Key', key);
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final answer = await request.close();
      final bytes = <int>[];
      await for (final part in answer) {
        bytes.addAll(part);
        if (bytes.length > _mostBytes) throw const FormatException('too long');
      }
      status = answer.statusCode;
      return status == HttpStatus.ok ? utf8.decode(bytes) : null;
    }

    try {
      return await run().timeout(limit ?? timeout);
    } on Exception {
      status = 0;
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Taken _taken(bool yes) => yes
      ? Taken.yes
      : status == HttpStatus.badRequest || status == HttpStatus.requestEntityTooLarge
      ? Taken.never
      : Taken.later;

  /// [readings] are JSON objects as they were kept.
  Future<Taken> sendReadings(String run, List<String> readings) async {
    final said = await _ask('POST', '/gps/readings', body: {
      'device': device,
      'run': run,
      'readings': [for (final reading in readings) jsonDecode(reading)],
    });
    // Only the service itself says how many were new. Anything else that says 200 has not got them.
    return _taken(_object(said)?['new'] is int);
  }

  Future<Taken> sendAnswer(int id, String answer) async =>
      _taken(await _ask('POST', '/gps/answers', body: {'device': device, 'id': id, 'answer': answer}) != null);

  /// What came after command number [after], in order. Null: no usable answer.
  Future<List<Command>?> commands(int after, {int wait = wait}) async {
    final said = await _ask(
      'GET',
      '/gps/commands',
      question: {'device': device, 'after': '$after', 'wait': '$wait'},
      limit: timeout + Duration(seconds: wait),
    );
    final list = _object(said)?['commands'];
    if (list is! List) return null;
    // The numbers are the server's time in milliseconds. One far ahead of it would hide all that come after.
    final most = DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch;
    return [
      for (final one in list)
        if (one case {'id': final int id, 'text': final String text} when id > after && id <= most) (id: id, text: text),
    ]..sort((a, b) => a.id.compareTo(b.id));
  }

  static Map<String, Object?>? _object(String? text) {
    if (text == null) return null;
    try {
      final found = jsonDecode(text);
      return found is Map<String, Object?> ? found : null;
    } on FormatException {
      return null;
    }
  }
}
