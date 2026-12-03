import 'contact.dart';

/// The radio's contact list is kept at or under this share of its room, in percent.
const int tidyFillPercent = 80;

/// The most contacts taken away in one pass. Each is one command and one answer on a link that
/// carries one command at a time, so a pass holds up a message being sent by at most 20 short
/// exchanges (a few seconds over Bluetooth). It is also more than a mesh adds between two passes: a
/// radio that was full when the app first met it (70 over, with room for 350) is tidy after four.
const int tidyMostPerPass = 20;

/// Which contacts to take off the radio so that the list is at or under [tidyFillPercent] of
/// [room], the number of contacts the radio can hold. No I/O: the caller sends the commands.
///
/// The rules:
/// - nothing while the list is at or under the share, or [room] is not known (0);
/// - never a favourite (bit 0x01 of the contact's flags, ContactInfo::isFav in the firmware), and
///   never one the owner has a conversation with ([chattedWith]);
/// - repeaters first, then rooms, sensors and unknown types, then people;
/// - within each of those the one whose entry the radio changed longest ago first (last modified,
///   by the radio's clock: the firmware picks the contact it overwrites the same way), then the
///   older advert, then the earlier place in the list;
/// - only as many as are over the share, and at most [most].
List<Contact> contactsToRemove(
  List<Contact> contacts, {
  required int room,
  required bool Function(Contact contact) chattedWith,
  int most = tidyMostPerPass,
}) {
  if (room <= 0) return const [];
  final over = contacts.length - room * tidyFillPercent ~/ 100;
  if (over <= 0) return const [];
  final place = {for (var i = 0; i < contacts.length; i++) contacts[i]: i};
  final free = [
    for (final contact in contacts)
      if (!contact.isFavourite && !chattedWith(contact)) contact,
  ];
  int rank(Contact c) => switch (c.type) {
    ContactType.repeater => 0,
    ContactType.chat => 2,
    _ => 1,
  };
  free.sort((a, b) {
    var order = rank(a).compareTo(rank(b));
    if (order == 0) order = a.lastModified.compareTo(b.lastModified);
    if (order == 0) order = a.lastAdvert.compareTo(b.lastAdvert);
    return order != 0 ? order : place[a]!.compareTo(place[b]!);
  });
  final count = over < most ? over : most;
  return free.length > count ? free.sublist(0, count) : free;
}
