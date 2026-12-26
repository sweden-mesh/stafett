import 'dart:async';
import 'dart:convert';

import '../radio/channel_list.dart';
import '../radio/contact.dart';
import '../radio/outbox.dart';
import '../background/message_notices.dart';
import '../store/chat_store.dart';
import 'app_state.dart';
import 'person_names.dart';

/// Why a message was not given to the radio.
enum SendRefusal {
  /// Nothing but spaces.
  empty,

  /// More bytes than the radio sends whole.
  tooLong,

  /// The radio is not connected, or has not answered the start.
  noRadio,

  /// The conversation's person is among no radio's contacts.
  personGone,

  /// Only another radio holds the person, and the one in use has no room for one more.
  radioFull,

  /// The conversation's channel is in none of the radio's slots.
  channelGone,

  /// Which channels the radio has is not known yet: it was connected a moment ago.
  channelsUnread,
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
///   radio's contacts with that name, compared as [sameName] writes both: none, the one, or several;
///   with nobody by it now, those who had it earlier. Nothing here picks among several. With none, [personCloseTo] may suggest the one person whose
///   name is close (see `person_names.dart`), and nothing picks that one either;
/// - while the conversation is on the screen its unread count is kept at 0: at once, and again
///   after every message that comes in. It is on the screen between [open] and [close], while no
///   other screen covers it ([cover]) and the app is in front: [AppState.attention] holds that
///   rule. In the background, or under another screen, what comes in counts as unread;
/// - the first time it is on the screen, the conversation is marked as opened, which is what lets
///   a channel notify (see `notifiesFor`);
/// - [setMuted] and [delete] change only what this phone keeps. Neither says anything to the radio:
///   a muted chat's messages still come in, and a deleted group is still on the radio.
class Chat {
  Chat(this.app, this.id);

  /// How many bytes from the limit the count of what is left starts to show.
  static const int nearLimit = 20;

  final AppState app;
  final ConversationId id;
  StreamSubscription<void>? _changes;
  StreamSubscription<ConversationId?>? _attention;
  bool _shown = false;
  bool _covered = false;
  bool _marked = false;

  /// When Stafett last heard from a person: their newest message among [messages], or when the
  /// radio last heard [contact] ([Contact.lastHeard]), whichever is later. Null for a person never heard.
  static DateTime? lastHeard(List<StoredMessage> messages, Contact? contact, DateTime now) {
    DateTime? newest;
    for (final message in messages) {
      if (!message.outgoing && (newest == null || message.localTime.isAfter(newest))) newest = message.localTime;
    }
    final heard = contact?.lastHeard(now);
    return heard != null && (newest == null || heard.isAfter(newest)) ? heard : newest;
  }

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

  /// The contact this conversation is with, among those of all the owner's radios ([AppState.known]). Null
  /// for a channel, and when no radio holds the contact: one the radio dropped, or a sender known only by
  /// the start of a key.
  Contact? get person => _among(app.known);

  Contact? _among(List<Contact> contacts) {
    if (id.isChannel) return null;
    for (final contact in contacts) {
      if (ConversationId.contact(contact) == id) return contact;
    }
    return null;
  }

  /// Why [text] cannot be sent now. Null when it can.
  SendRefusal? refusal(String text) {
    if (text.trim().isEmpty) return SendRefusal.empty;
    if (!app.session.isStarted) return SendRefusal.noRadio;
    if (id.isChannel) {
      if (channel == null) return app.groupsKnown ? SendRefusal.channelGone : SendRefusal.channelsUnread;
    } else {
      if (person == null || app.isOwnRadio(id)) return SendRefusal.personGone;
      if (!app.contacts.hasRoom && _among(app.contacts.contacts) == null) return SendRefusal.radioFull;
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
      app.sendDirect(person!, text);
    }
    return null;
  }

  /// Sends a new message with the text of [old], which is left as it is.
  SendRefusal? sendAgain(StoredMessage old) => send(old.text);

  /// The people among the radios' contacts whose name is [name], compared as [sameName] writes
  /// them. Repeaters and rooms are not people. With nobody by that name now, the people who had it
  /// earlier ([AppState.names]): a message sent under an old name still finds its person. A name
  /// somebody holds now is theirs alone; who had it before is not asked.
  List<Contact> peopleNamed(String name) {
    final people = app.knownPeople;
    final now = [
      for (final person in people)
        if (sameName(person.name) == sameName(name)) person,
    ];
    if (now.isNotEmpty) return now;
    return [
      for (final person in people)
        if (app.names.hadName(person.publicKey, name)) person,
    ];
  }

  /// The one person whose name is close to [name] when nobody has it ([closeOneOf]); null when somebody
  /// has the name, nobody is close, or several are.
  Contact? personCloseTo(String name) {
    if (peopleNamed(name).isNotEmpty) return null;
    final people = app.knownPeople;
    final at = closeOneOf(name, [for (final person in people) person.name]);
    return at == null ? null : people[at];
  }

  /// No notifications for this conversation, or notifications again.
  Future<void> setMuted(bool muted) => app.store.setMuted(id, muted: muted);

  /// "Delete chat": the conversation and its messages go from this phone, and it is no longer the
  /// one on the screen. A group goes from the radios too ([AppState.forgetGroup]); for a person
  /// nothing is sent. False when it was gone already.
  Future<bool> delete() async {
    await close();
    final deleted = await app.store.deleteChat(id);
    unawaited(app.forgetGroup(id));
    return deleted;
  }

  /// The conversation's screen was opened. It is read at once when it is on the screen.
  Future<void> open() {
    _attention ??= app.attention.changes.listen((_) => _follow());
    _shown = true;
    return _place();
  }

  /// Another screen lies over the conversation's, or no longer does.
  Future<void> cover(bool covered) {
    _covered = covered;
    return _place();
  }

  /// The conversation's screen was closed: what comes in from now on counts as unread.
  Future<void> close() async {
    _shown = false;
    app.attention.leave(id);
    await _attention?.cancel();
    _attention = null;
    await _follow();
  }

  Future<void> _place() {
    if (_shown && !_covered) {
      app.attention.show(id);
    } else {
      app.attention.leave(id);
    }
    return _follow();
  }

  /// Reads the conversation, and keeps it read, for as long as it is the one on the screen.
  Future<void> _follow() async {
    if (app.attention.onScreen != id) {
      await _changes?.cancel();
      _changes = null;
      return;
    }
    _changes ??= app.store.changes.listen((_) => app.store.markRead(id));
    if (!_marked) {
      _marked = true;
      await app.store.markChatOpened(id);
    }
    await app.store.markRead(id);
  }
}
