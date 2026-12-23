import 'dart:convert';
import 'dart:typed_data';

import 'radio_session.dart';

/// The console frame of the companion protocol (version 14 and later): a line of text to the
/// radio's console, and the console's answer as text.
const int cmdRunConsole = 66;
const int respConsoleReply = 29;

/// What a lou companion says of itself when asked `lou` (MeshCore-lou-core, docs/companion-lou.md):
/// one line of `key=value` words. A later firmware only adds keys and `has` words, so what is
/// not known here is kept and ignored.
class LouStatus {
  const LouStatus(this.words);

  /// Every `key=value` of the line.
  final Map<String, String> words;

  /// What this image has: `power`, `lowbatt`, `region`, `block`, `privacy`, `sos`, `quiet`,
  /// `resend`, `usb`, `wifi`, and whatever a later firmware adds.
  Set<String> get has => (words['has'] ?? '').split(',').where((w) => w.isNotEmpty).toSet();

  /// `esp32`, `nrf52` or `other`.
  String get chip => words['chip'] ?? 'other';

  /// `off`, `recommended`, `extreme` or `custom`.
  String get power => words['power'] ?? 'off';

  /// Why not everything switched on is in force: `wifi`, `usb`, `gps`, `repeat`. Empty when all is.
  Set<String> get held {
    final value = words['held'] ?? '-';
    return value == '-' ? const {} : value.split('+').where((w) => w.isNotEmpty).toSet();
  }

  /// The line of a lou companion, or null for anything else (`Unknown command` from a stock one).
  static LouStatus? tryParse(String line) {
    final words = <String, String>{};
    for (final word in line.trim().split(' ')) {
      final at = word.indexOf('=');
      if (at > 0) words[word.substring(0, at)] = word.substring(at + 1);
    }
    return words['lou'] == '1' ? LouStatus(words) : null;
  }

  @override
  String toString() => 'LouStatus(${words.entries.map((e) => '${e.key}=${e.value}').join(' ')})';
}

/// True for the version text of a lou companion (`v1.19.0-lou-22`). Only such a radio is asked
/// `lou`: a stock radio is never sent a console line it did not ask for.
bool isLouVersion(String version) => version.contains('-lou-');

/// Sends one line to the radio's console and gives the answer's text. Fails as
/// [RadioSession.request] does.
Future<String> runConsole(RadioSession session, String line) async {
  final answer = await session.request(
    Uint8List.fromList([cmdRunConsole, ...utf8.encode(line)]),
    expect: const {respConsoleReply},
  );
  return utf8.decode(answer.sublist(1), allowMalformed: true).trim();
}

/// The answer to a `set`, without the console's `> `. Null when the radio said `Error, ...` or
/// anything that is not an answer.
String? consoleValue(String answer) => answer.startsWith('> ') ? answer.substring(2).trim() : null;
