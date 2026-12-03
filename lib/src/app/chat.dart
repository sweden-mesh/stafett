import 'dart:async';
import 'dart:convert';

import '../radio/channel_list.dart';
import '../radio/contact.dart';
import '../radio/outbox.dart';
import '../store/chat_store.dart';
import 'app_state.dart';

/// Why a message was not given to the radio.
enum SendRefusal {
  /// Nothing but spaces.
  empty,

  /// More bytes than the radio sends whole.
  tooLong,

  /// The radio is not connected, or has not answered the start.
  noRadio,

  /// The conversation's person is not among the radio's contacts.
  personGone,

  /// The conversation's channel is in none of the radio's slots.
  channelGone,
}

/// One conversation while its screen is open: what may be sent in it, and who its senders are. No
/// Flutter in it.
///
/// The rules:
/// - a message's length is its bytes of UTF-8, not its letters: "å" is two. The most a message may
///   be is the outbox's own limit, [Outbox.mostDirectBytes] or [Outbox.mostChannelBytes];
/// - [send] gives the text to the radio through [AppState], or says why not. A refused message is
///   given to nobody and stored nowhere: nothing is queued for later;
/// - [sendAgain] sends a NEW message with an old one's text. The old one stays as it is;
/// - a channel message carries only its sender's name. [peopleNamed] gives every person among the
///   radio's contacts with exactly that name: none, the one, or several. Nothing here picks among
///   several;
/// - between [open] and [close] the conversation's unread count is kept at 0: at once, and again
///   after every message that comes in.
class Chat {
  Chat(this.app, this.id);

  /// How many bytes from the limit the count of what is left starts to show.
  static const int nearLimit = 20;

  final AppState app;
  final ConversationId id;
  StreamSubscription<void>? _changes;

  /// The length of [text] as the radio counts it.
  static int bytesOf(String text) => utf8.encode(text).length;

  /// The most bytes a message in this conversation may be.
  int get limit => id.isChannel ? app.outbox.mostChannelBytes : Outbox.mostDirectBytes;

  /// The bytes [text] leaves free. Below 0 when it is too long.
  int remaining(String text) => limit - bytesOf(text);

  /// [remaining] when it is worth showing: [nearLimit] or fewer. Null while there is plenty of room.
  int? remainingNearLimit(String text) {
    final left = remaining(text);
    return left <= nearLimit ? left : null;
  }

  /// The channel this conversation is, in the slot the radio has it in now. Null for a direct
  /// conversation and when the radio has it in no slot.
  ChannelSlot? get channel {
    if (!id.isChannel) return null;
    for (final slot in app.channels.inUse) {
      if (ConversationId.channel(slot) == id) return slot;
    }
    return null;
  }

  /// The contact this conversation is with. Null for a channel, and when the radio does not hold
  /// the contact: one the radio dropped, or a sender known only by the start of a key.
  Contact? get contact {
    if (id.isChannel) return null;
    for (final contact in app.contacts.contacts) {
      if (ConversationId.contact(contact) == id) return contact;
    }
    return null;
  }

  /// Why [text] cannot be sent now. Null when it can.
  SendRefusal? refusal(String text) {
    if (text.trim().isEmpty) return SendRefusal.empty;
    if (!app.session.isStarted) return SendRefusal.noRadio;
    if (id.isChannel ? channel == null : contact == null) {
      return id.isChannel ? SendRefusal.channelGone : SendRefusal.personGone;
    }
    if (remaining(text) < 0) return SendRefusal.tooLong;
    return null;
  }

  /// Sends [text] as it is, or gives the reason it was not sent.
  SendRefusal? send(String text) {
    final why = refusal(text);
    if (why != null) return why;
    if (id.isChannel) {
      app.sendChannel(channel!, text);
    } else {
      app.sendDirect(contact!, text);
    }
    return null;
  }

  /// Sends a new message with the text of [old], which is left as it is.
  SendRefusal? sendAgain(StoredMessage old) => send(old.text);

  /// The people among the radio's contacts whose name is exactly [name]. Repeaters and rooms are
  /// not people.
  List<Contact> peopleNamed(String name) => [
    for (final person in app.contacts.people)
      if (person.name == name) person,
  ];

  /// The conversation is on the screen: it is read, and stays read while messages come in.
  Future<void> open() {
    _changes ??= app.store.changes.listen((_) => app.store.markRead(id));
    return app.store.markRead(id);
  }

  /// The conversation left the screen: what comes in from now on counts as unread.
  Future<void> close() async {
    await _changes?.cancel();
    _changes = null;
  }
}
