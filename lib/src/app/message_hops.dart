import 'dart:typed_data';

import '../radio/contact.dart';

/// One radio a message passed, as far as it can be named.
class WayHop {
  const WayHop(this.id, this.names);

  /// The bytes of its key the path carried, in hex: all that is certain.
  final String id;

  /// The radios this one's list knows whose key starts with those bytes. One name when it is
  /// known, several when the bytes fit more than one, none when the radio knows nobody by them.
  final List<String> names;

  bool get isKnown => names.length == 1;
  bool get isUnsure => names.length > 1;
}

/// The radios in [hops], in the order the message passed them. A hop is [bytesPerHop] bytes of a
/// key; only radios that pass messages on (repeaters and rooms) are looked among.
List<WayHop> hopsOf(
  Uint8List hops,
  int bytesPerHop,
  Iterable<Contact> contacts,
) {
  if (bytesPerHop < 1 || hops.length % bytesPerHop != 0) return const [];
  final passers = [
    for (final contact in contacts)
      if (contact.type == ContactType.repeater ||
          contact.type == ContactType.room)
        contact,
  ];
  final found = <WayHop>[];
  for (var at = 0; at < hops.length; at += bytesPerHop) {
    final bytes = hops.sublist(at, at + bytesPerHop);
    final names = [
      for (final contact in passers)
        if (_startsWith(contact.publicKey, bytes)) contact.name,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    found.add(
      WayHop(
        [
          for (final b in bytes) b.toRadixString(16).padLeft(2, '0'),
        ].join().toUpperCase(),
        names,
      ),
    );
  }
  return found;
}

bool _startsWith(Uint8List key, Uint8List bytes) {
  if (key.length < bytes.length) return false;
  for (var i = 0; i < bytes.length; i++) {
    if (key[i] != bytes[i]) return false;
  }
  return true;
}
