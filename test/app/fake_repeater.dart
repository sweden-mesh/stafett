import 'dart:convert';
import 'dart:typed_data';

import '../radio/support.dart';

/// A repeater out on the mesh, as the companion radio relays it (examples/companion_radio/MyMesh.cpp):
/// the radio answers "sent" (response 6) at once, and the repeater's answer comes as a push.
class FakeRepeater {
  FakeRepeater(this.publicKey, {this.password = 'hemligt', this.guestPassword});

  final List<int> publicKey;
  String password;
  String? guestPassword;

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
      if (tried == password) return [_sent, [0x85, 1, ...prefix, 0, 0, 0, 0, 3, 1]];
      if (tried == guestPassword) return [_sent, [0x85, 0, ...prefix, 0, 0, 0, 0, 0, 1]];
      return [_sent, [0x86, 0, ...prefix]];
    }
    return null;
  }
}
