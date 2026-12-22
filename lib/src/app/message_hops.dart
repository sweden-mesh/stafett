import 'dart:math' as math;
import 'dart:typed_data';

import '../radio/contact.dart';

/// A radio that a hop's bytes fit, with where it says it is.
class WayRadio {
  const WayRadio(this.name, {this.latitude, this.longitude, this.kmFromBefore});

  final String name;

  /// Degrees, as the radio's own advert gave them. Null when it gave no position.
  final double? latitude;
  final double? longitude;

  /// How far it is from the stop before, when that stop is one known radio with a position. It is
  /// what tells two radios with the same bytes apart: the one 20 km away, not the one 180 km away.
  final double? kmFromBefore;

  bool get hasPosition => latitude != null && longitude != null;
}

/// One radio a message passed, as far as it can be named.
class WayHop {
  const WayHop(this.id, this.radios);

  /// The bytes of its key the path carried, in hex: all that is certain.
  final String id;

  /// The radios this one's list knows whose key starts with those bytes. One when it is known,
  /// several when the bytes fit more than one, none when the radio knows nobody by them.
  final List<WayRadio> radios;

  List<String> get names => [for (final radio in radios) radio.name];
  bool get isKnown => radios.length == 1;
  bool get isUnsure => radios.length > 1;
}

/// The radios in [hops], in the order the message passed them. A hop is [bytesPerHop] bytes of a
/// key; only radios that pass messages on (repeaters and rooms) are looked among.
List<WayHop> hopsOf(Uint8List hops, int bytesPerHop, Iterable<Contact> contacts) {
  if (bytesPerHop < 1 || hops.length % bytesPerHop != 0) return const [];
  final passers = [
    for (final contact in contacts)
      if (contact.type == ContactType.repeater || contact.type == ContactType.room) contact,
  ];
  final found = <WayHop>[];
  // The stop before, when it is one radio that says where it is.
  Contact? before;
  for (var at = 0; at < hops.length; at += bytesPerHop) {
    final bytes = hops.sublist(at, at + bytesPerHop);
    final fits = [
      for (final contact in passers)
        if (_startsWith(contact.publicKey, bytes)) contact,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final from = before;
    found.add(
      WayHop([for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join().toUpperCase(), [
        for (final contact in fits)
          WayRadio(
            contact.name,
            latitude: _hasPosition(contact) ? contact.latitude : null,
            longitude: _hasPosition(contact) ? contact.longitude : null,
            kmFromBefore: from != null && _hasPosition(contact)
                ? kmBetween(from.latitude, from.longitude, contact.latitude, contact.longitude)
                : null,
          ),
      ]),
    );
    before = fits.length == 1 && _hasPosition(fits.single) ? fits.single : null;
  }
  return found;
}

/// The relays of [steps] that can stand on a map, in the order the message passed them (backlog
/// NEWCOMER-APP-53): each hop that is one known radio with a position. A hop whose bytes fit several
/// radios is left out, never guessed, as is one the radio knows nobody by or one with no position;
/// [leftOut] counts them.
({List<WayRadio> radios, int leftOut}) wayOnMap(List<WayHop> steps) {
  final radios = [
    for (final hop in steps)
      if (hop.isKnown && hop.radios.single.hasPosition) hop.radios.single,
  ];
  return (radios: radios, leftOut: steps.length - radios.length);
}

/// Which stop of the way a pin on its map stands for (backlog NEWCOMER-APP-57).
enum WayStop { sender, relay, phone }

/// The whole way a message travelled on a map (backlog NEWCOMER-APP-57), in travel order: [sender]
/// where their advert says they are, the relays as [wayOnMap] gives them, then [phone] where the
/// phone is. Each of the three is left out when its position is unknown, and said to be: [leftOut]
/// counts the relays, [senderLeftOut] and [phoneLeftOut] the two ends.
({List<(WayStop, double, double)> stops, int leftOut, bool senderLeftOut, bool phoneLeftOut}) wayMapOf(
  List<WayHop> steps, {
  (double, double)? sender,
  (double, double)? phone,
}) {
  final relays = wayOnMap(steps);
  return (
    stops: [
      if (sender != null) (WayStop.sender, sender.$1, sender.$2),
      for (final radio in relays.radios) (WayStop.relay, radio.latitude!, radio.longitude!),
      if (phone != null) (WayStop.phone, phone.$1, phone.$2),
    ],
    leftOut: relays.leftOut,
    senderLeftOut: sender == null,
    phoneLeftOut: phone == null,
  );
}

/// Where [contact]'s advert says it is, or null when it gave no position.
(double, double)? placeOfContact(Contact? contact) =>
    contact == null || !_hasPosition(contact) ? null : (contact.latitude, contact.longitude);

/// A radio with no position sends 0, 0: a point in the sea that no radio is at.
bool _hasPosition(Contact contact) => contact.latitude != 0 || contact.longitude != 0;

/// The distance over the ground between two points, in kilometres.
double kmBetween(double lat1, double lon1, double lat2, double lon2) {
  const earthKm = 6371.0;
  double rad(double degrees) => degrees * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return earthKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

bool _startsWith(Uint8List key, Uint8List bytes) {
  if (key.length < bytes.length) return false;
  for (var i = 0; i < bytes.length; i++) {
    if (key[i] != bytes[i]) return false;
  }
  return true;
}
