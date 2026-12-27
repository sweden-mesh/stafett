import '../radio/contact.dart';
import '../store/chat_store.dart';

/// The contacts of every radio the app holds, kept on the phone so that a person one radio knows is there
/// also while another is in use, and after a restart. No Flutter in it.
///
/// The rules:
/// - [follow] takes a radio's whole list whenever it changes. Only what is new is written: a contact the
///   radio did not have, one it no longer has, and one it has heard since;
/// - when radios differ about a contact, the newest advert's words count, by the contact's own clock and
///   then by the radio's. About one that no radio held any more, the
///   next radio to hold it is right, also when the contact's clock was put back. Not known here: a radio
///   that dropped a contact and took it in again with such a clock while the app was away. Its old words
///   then stay until the contact's clock has passed the old time;
/// - what [held] gives has no path and no flags: those are one radio's own.
class KeptContacts {
  KeptContacts._(this._store, List<KeptContact> kept) {
    _take(kept);
  }

  static Future<KeptContacts> load(ChatStore store) async => KeptContacts._(store, await store.keptContacts());

  final ChatStore _store;
  final Map<String, KeptContact> _byKey = {};
  Future<void> _turn = Future<void>.value();

  void _take(List<KeptContact> kept) {
    _byKey
      ..clear()
      ..addAll({for (final contact in kept) contact.key: contact});
  }

  static String _hex(Contact contact) => ConversationId.contact(contact).value.substring(2);

  /// Makes [contacts] what the radio with the public key [radio] holds. True when that changed anything.
  /// One radio at a time.
  Future<bool> follow(String radio, List<Contact> contacts) {
    final done = _turn.then((_) => _follow(radio, contacts));
    _turn = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<bool> _follow(String radio, List<Contact> contacts) async {
    final put = <KeptContact>[];
    final now = <String>{};
    for (final contact in contacts) {
      final key = _hex(contact), had = _byKey[key];
      now.add(key);
      final said = KeptContact.of(contact, key: key, radios: {...?had?.radios, radio});
      if (had == null || _counts(said, had, radio)) {
        if (said != had) put.add(said);
      } else if (!had.radios.contains(radio)) {
        put.add(had.heldBy(said.radios));
      }
    }
    final gone = [
      for (final kept in _byKey.values)
        if (kept.radios.contains(radio) && !now.contains(kept.key)) kept.key,
    ];
    if (put.isEmpty && gone.isEmpty) return false;
    await _store.keepContacts(radio, put: put, gone: gone);
    if (gone.isEmpty) {
      _byKey.addAll({for (final contact in put) contact.key: contact});
    } else {
      // The store knows who is kept for a conversation's sake.
      _take(await _store.keptContacts());
    }
    return true;
  }

  static bool _counts(KeptContact said, KeptContact had, String radio) {
    if (had.radios.isEmpty) return true;
    final alone = had.radios.length == 1 && had.radios.single == radio;
    return said.isNewerThan(had) || alone && said.lastAdvert == had.lastAdvert;
  }

  /// The keys of those that no other radio than [radio] holds.
  Set<String> onlyOn(String radio) => {
    for (final kept in _byKey.values)
      if (kept.radios.length == 1 && kept.radios.single == radio) kept.key,
  };

  /// What is kept of [key]. Null for one that is not.
  Contact? of(String key) => _byKey[key]?.contact;

  /// [own], the contacts of the radio in use in its order, with the newest words about each, and then
  /// everyone another radio holds, by key.
  List<Contact> withThoseOf(List<Contact> own) {
    final mine = <String>{};
    final all = <Contact>[];
    for (final contact in own) {
      final key = _hex(contact), kept = _byKey[key];
      mine.add(key);
      final newer = kept != null && kept.isNewerThan(KeptContact.of(contact, key: key, radios: const {}));
      all.add(newer ? kept.on(contact) : contact);
    }
    final others = [
      for (final kept in _byKey.values)
        if (kept.radios.isNotEmpty && !mine.contains(kept.key)) kept,
    ]..sort((a, b) => a.key.compareTo(b.key));
    return List.unmodifiable([...all, for (final kept in others) kept.contact]);
  }
}
