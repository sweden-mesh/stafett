import '../radio/contact.dart';
import '../radio/device_info.dart';
import '../store/chat_store.dart';
import 'person_names.dart';

/// The names each contact's key has had (backlog NEWCOMER-APP-24). A contact is its whole public
/// key; the name is only what the radio calls it now. No Flutter in it.
///
/// The rules:
/// - [follow] takes the radio's contacts whenever they change (the list read at a start, and every
///   advert that brings a contact in again). A name the key has not had before is kept with the
///   phone's time as its first seen; a name the key had earlier and has again only moves its last
///   seen. The name it replaced gets the same time as its last seen: the day it changed. Nothing is
///   said to the person about it;
/// - a key's name now is the radio's; when the radio is away it is the kept name with the latest
///   last seen. An empty name changes nothing;
/// - [hadName] compares names as [sameName] writes them, so a group message sent under an old name
///   still finds its person. Which person a name means now is the business of whoever asks
///   (`Chat.peopleNamed`): a name another key holds now belongs to that key;
/// - two people whose names are the same now ([namesakes], NEWCOMER-APP-25) are a clash. Which of
///   them had the name first is [isOriginal]: the earlier first seen of that name wins.
class NameHistory {
  NameHistory._(this._store, this._now, List<KeptName> kept) {
    for (final name in kept) {
      (_byKey[name.key] ??= []).add(name);
    }
  }

  /// The names kept in [store], read once; from then on this object keeps them in step.
  static Future<NameHistory> load(ChatStore store, {DateTime Function() now = DateTime.now}) async =>
      NameHistory._(store, now, await store.keptNames());

  final ChatStore _store;
  final DateTime Function() _now;

  /// By key in hex, the first seen first.
  final Map<String, List<KeptName>> _byKey = {};

  static String _hex(List<int> publicKey) => ConversationId.contactKey(publicKey).value.substring(2);

  /// Every name the key [publicKey] has had, the first seen first. Empty for a key never followed.
  List<KeptName> of(List<int> publicKey) => List.unmodifiable(_byKey[_hex(publicKey)] ?? const <KeptName>[]);

  /// The names of [publicKey] other than [current], the latest given up first. A name kept with a cut
  /// last emoji is left out when the same name is there without it.
  List<KeptName> earlier(List<int> publicKey, String current) {
    final names = of(publicKey);
    final all = {current, for (final name in names) name.name};
    return [
      for (final name in names)
        if (name.name != current && (wholeName(name.name) == name.name || !all.contains(wholeName(name.name)))) name,
    ]..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
  }

  /// Whether the key [publicKey] has ever had [name], compared as [sameName] writes both.
  bool hadName(List<int> publicKey, String name) {
    final wanted = sameName(name);
    return (_byKey[_hex(publicKey)] ?? const <KeptName>[]).any((kept) => sameName(kept.name) == wanted);
  }

  /// When this phone first saw [publicKey] with [name] (compared as [sameName] writes both). Null
  /// when it never did.
  DateTime? firstSeenAs(List<int> publicKey, String name) {
    final wanted = sameName(name);
    DateTime? first;
    for (final kept in _byKey[_hex(publicKey)] ?? const <KeptName>[]) {
      if (sameName(kept.name) == wanted && (first == null || kept.firstSeen.isBefore(first))) first = kept.firstSeen;
    }
    return first;
  }

  /// Whether [person] had its name now before every one of [others] had it, by first seen. Null
  /// when that cannot be told: one was first seen at the same moment, or was never followed.
  bool? isOriginal(Contact person, List<Contact> others) {
    final mine = firstSeenAs(person.publicKey, person.name);
    if (mine == null) return null;
    var told = true;
    for (final other in others) {
      final theirs = firstSeenAs(other.publicKey, person.name);
      if (theirs != null && theirs.isBefore(mine)) return false;
      if (theirs == null || theirs == mine) told = false;
    }
    return told ? true : null;
  }

  Future<void> _turn = Future<void>.value();

  /// Keeps the name of each of [contacts] that its key has not had until now (see the rules). One call at a
  /// time: with several radios two can come at once.
  Future<void> follow(Iterable<Contact> contacts) {
    final done = _turn.then((_) => _follow(contacts));
    _turn = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<void> _follow(Iterable<Contact> contacts) async {
    for (final contact in contacts) {
      final name = contact.name;
      if (name.isEmpty) continue;
      final key = _hex(contact.publicKey);
      final names = _byKey[key] ??= [];
      KeptName? latest;
      for (final kept in names) {
        if (latest == null || kept.lastSeen.isAfter(latest.lastSeen)) latest = kept;
      }
      final mine = names.where((kept) => kept.name == name).firstOrNull;
      // The key has this name now already: its last seen is the latest (a tie is a change made at
      // one moment, and the name it went to is this one).
      if (mine != null && !latest!.lastSeen.isAfter(mine.lastSeen)) continue;
      final at = _now();
      if (latest != null) {
        await _store.keepName(key, latest.name, at);
        _replace(names, latest, at);
      }
      await _store.keepName(key, name, at);
      if (mine != null) {
        _replace(names, mine, at);
      } else {
        names.add(KeptName(key: key, name: name, firstSeen: at, lastSeen: at));
      }
    }
  }

  static void _replace(List<KeptName> names, KeptName old, DateTime lastSeen) {
    names[names.indexOf(old)] = KeptName(key: old.key, name: old.name, firstSeen: old.firstSeen, lastSeen: lastSeen);
  }
}

/// The people among [people], other than [person], whose name now is [person]'s, compared as
/// [sameName] writes both. An empty name is nobody's namesake.
List<Contact> namesakes(Contact person, Iterable<Contact> people) {
  final name = sameName(person.name);
  if (name.isEmpty) return const [];
  final id = ConversationId.contact(person);
  return [
    for (final other in people)
      if (sameName(other.name) == name && ConversationId.contact(other) != id) other,
  ];
}
