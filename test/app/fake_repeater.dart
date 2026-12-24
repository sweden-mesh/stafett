import 'dart:convert';
import 'dart:typed_data';

import '../radio/support.dart';

/// A repeater out on the mesh, as the companion radio relays it (examples/companion_radio/MyMesh.cpp):
/// the radio answers "sent" (response 6) at once, and the repeater's answer comes as a push.
class FakeRepeater {
  FakeRepeater(this.publicKey, {this.password = 'hemligt', this.guestPassword, List<List<int>>? waiting})
    : waiting = waiting ?? [];

  /// The companion radio's queue of messages for the app, where an answer on the command line goes.
  final List<List<int>> waiting;

  /// The time it stamps its answers with: its own clock.
  int stamp = 1700000000;

  /// The answers of the command line, by the line sent; "Unknown command" for any other.
  Map<String, String> console = {};

  /// Answers the lines [console] has none for, when set: a command line that keeps state.
  String Function(String line)? answerLine;

  /// Every line sent to the command line, oldest first.
  final List<String> lines = [];

  /// The status it gives: RepeaterStats' bytes.
  List<int> stats = statsBytes();

  final List<int> publicKey;
  String password;
  String? guestPassword;

  /// The phone's key is in its access list as an admin: a blank password logs in
  /// (examples/simple_repeater/MyMesh.cpp, handleLoginReq).
  bool knowsMe = false;

  /// Nothing comes back from the mesh: only the radio's "sent".
  bool silent = false;

  /// The radio's estimate of the round trip, in ms.
  int estimate = 3000;

  /// Every password tried, oldest first.
  final List<String> logins = [];

  List<int> get prefix => publicKey.sublist(0, 6);

  bool _forMe(Uint8List f, int at) {
    for (var i = 0; i < 6; i++) {
      if (f.length <= at + i || f[at + i] != publicKey[i]) return false;
    }
    return true;
  }

  List<int> get _sent => [6, 0, 1, 2, 3, 4, ...u32(estimate)];

  /// For the radio's `before`: an answer for a frame meant for this repeater, else null.
  Iterable<List<int>>? answer(Uint8List f) {
    if (f.isEmpty) return null;
    if (f[0] == 26 && _forMe(f, 1)) {
      final end = f.indexOf(0, 33);
      final tried = utf8.decode(f.sublist(33, end < 0 ? f.length : end));
      logins.add(tried);
      if (silent) return [_sent];
      if (tried == password || (tried.isEmpty && knowsMe)) return [_sent, [0x85, 1, ...prefix, 0, 0, 0, 0, 3, 1]];
      if (tried == guestPassword) return [_sent, [0x85, 0, ...prefix, 0, 0, 0, 0, 0, 1]];
      return [_sent, [0x86, 0, ...prefix]];
    }
    if (f[0] == 27 && _forMe(f, 1)) {
      if (silent) return [_sent];
      return [_sent, [0x87, 0, ...prefix, ...stats]];
    }
    if (f[0] == 2 && f.length > 13 && f[1] == 1 && _forMe(f, 7)) {
      final end = f.indexOf(0, 13);
      final line = utf8.decode(f.sublist(13, end < 0 ? f.length : end));
      lines.add(line);
      if (silent) return [_sent];
      waiting.add([16, 20, 0, 0, ...prefix, 0xFF, 1, ...u32(stamp), ...utf8.encode(console[line] ?? answerLine?.call(line) ?? 'Unknown command')]);
      return [_sent, [0x83]];
    }
    return null;
  }
}

/// RepeaterStats as a repeater sends them: 56 bytes.
List<int> statsBytes({
  int batteryMv = 4120,
  int queue = 0,
  int noise = -112,
  int rssi = -98,
  int heard = 18342,
  int sent = 4117,
  int airSent = 4320,
  int uptime = 529200,
  int errors = 2,
  int snrX4 = 25,
  int airHeard = 34800,
}) {
  final d = ByteData(56);
  d.setUint16(0, batteryMv, Endian.little);
  d.setUint16(2, queue, Endian.little);
  d.setInt16(4, noise, Endian.little);
  d.setInt16(6, rssi, Endian.little);
  d.setUint32(8, heard, Endian.little);
  d.setUint32(12, sent, Endian.little);
  d.setUint32(16, airSent, Endian.little);
  d.setUint32(20, uptime, Endian.little);
  d.setUint16(40, errors, Endian.little);
  d.setInt16(42, snrX4, Endian.little);
  d.setUint32(48, airHeard, Endian.little);
  return d.buffer.asUint8List();
}
