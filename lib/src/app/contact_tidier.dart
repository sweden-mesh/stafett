import 'dart:async';

import '../radio/contact.dart';
import '../radio/contact_book.dart';
import '../radio/contact_tidy.dart';
import '../radio/radio_exception.dart';
import '../store/chat_store.dart';

/// Keeps the radio's contact list from filling up: takes away the contacts that
/// [contactsToRemove] names, with the store saying who the owner has a conversation with.
///
/// The rules:
/// - one pass at a time; who asks while one runs gets that one's end;
/// - a contact is protected when the store holds its conversation, or one known only by the first
///   bytes of its key (an unknown sender that this contact may be);
/// - one command at a time, each waited for. Before each one the store is asked again, so a
///   conversation that began during the pass still protects its contact;
/// - a radio that refuses, or does not answer, ends the pass: nothing more is sent until the next.
class ContactTidier {
  ContactTidier(this.contacts, this.store, {this.most = tidyMostPerPass});

  final ContactBook contacts;
  final ChatStore store;

  /// The most contacts taken away in one pass.
  final int most;

  Future<int>? _running;

  /// Takes away what is over the share, at most [most]. Gives the number taken away.
  Future<int> pass() => _running ??= _pass().whenComplete(() => _running = null);

  Future<int> _pass() async {
    var kept = await _conversations();
    bool chattedWith(Contact contact) =>
        kept.any((id) => id == ConversationId.contact(contact) || id.isPrefixOf(contact.publicKey));
    final going = contactsToRemove(
      contacts.contacts,
      room: contacts.session.deviceInfo?.maxContacts ?? 0,
      chattedWith: chattedWith,
      most: most,
    );
    var removed = 0;
    for (final contact in going) {
      kept = await _conversations();
      if (chattedWith(contact)) continue;
      try {
        await contacts.remove(contact);
      } on RadioException {
        break;
      }
      removed++;
    }
    return removed;
  }

  Future<List<ConversationId>> _conversations() async =>
      [for (final conversation in await store.conversations()) conversation.id];
}
