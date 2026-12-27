import 'dart:typed_data';

import '../radio/channel_list.dart';
import '../radio/contact.dart';
import '../radio/incoming_message.dart';
import '../radio/outbox.dart';
import '../scope/region_announcement.dart';
import '../scope/scope_controller.dart';
import '../scope/scope_engine.dart';

/// Which conversation: one per channel and one per contact.
///
/// A channel is known by [ChannelSlot.id] and a contact by its public key, not by a slot index or a
/// name: those change, and the conversation has to stay the same one. Written `c:` and 16 hex digits
/// for a channel, `d:` and 64 hex digits for a contact.
///
/// A direct message carries only the first 6 bytes of its sender's key. When the radio's contacts do
/// not hold the sender (the radio dropped it before the message was fetched), the conversation is
/// known by those 6 bytes, written `p:` and 12 hex digits, until the contact is seen again and
/// [ChatStore.mergeConversation] moves it to the contact's own.
class ConversationId {
  const ConversationId._(this.value);

  /// Throws [ArgumentError] for an empty slot.
  factory ConversationId.channel(ChannelSlot slot) {
    if (slot.isEmpty) throw ArgumentError.value(slot, 'slot', 'an empty slot is no channel');
    return ConversationId.parse('c:${slot.id}');
  }

  factory ConversationId.contact(Contact contact) => ConversationId.contactKey(contact.publicKey);

  /// Throws [ArgumentError] when [publicKey] is not 32 bytes.
  factory ConversationId.contactKey(List<int> publicKey) {
    if (publicKey.length != 32) throw ArgumentError.value(publicKey.length, 'publicKey', 'a public key is 32 bytes');
    return ConversationId._('d:${publicKey.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}');
  }

  /// For a direct message whose sender is not among the contacts. Throws [ArgumentError] when
  /// [keyPrefix] is not 6 bytes.
  factory ConversationId.unknownSender(List<int> keyPrefix) {
    if (keyPrefix.length != 6) throw ArgumentError.value(keyPrefix.length, 'keyPrefix', 'a sender prefix is 6 bytes');
    return ConversationId._('p:${keyPrefix.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}');
  }

  /// Reads the written form. Throws [ArgumentError] for anything else.
  factory ConversationId.parse(String value) {
    if (!_form.hasMatch(value) && !_prefixForm.hasMatch(value)) throw ArgumentError.value(value, 'value', 'not a conversation id');
    return ConversationId._(value);
  }

  static final RegExp _form = RegExp(r'^(c:[0-9a-f]{16}|d:[0-9a-f]{64})$');

  static final RegExp _prefixForm = RegExp(r'^p:[0-9a-f]{12}$');

  final String value;

  bool get isChannel => value.startsWith('c:');

  /// A direct conversation known only by the first bytes of the sender's key.
  bool get isUnknownSender => value.startsWith('p:');

  /// Whether [publicKey] starts with the bytes this unknown sender is known by.
  bool isPrefixOf(List<int> publicKey) =>
      isUnknownSender && ConversationId.contactKey(publicKey).value.startsWith(value.substring(2), 2);

  @override
  bool operator ==(Object other) => other is ConversationId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// One line of the conversations list.
class Conversation {
  const Conversation({
    required this.id,
    required this.title,
    required this.lastMessageAt,
    required this.unread,
    this.muted = false,
    this.mutedUntil,
    this.archived = false,
  });

  final ConversationId id;

  /// The channel's or the contact's name, as it was when the store last heard of it.
  final String title;

  /// When the latest message was stored, by the phone's clock. Null while there is none.
  final DateTime? lastMessageAt;

  /// Incoming messages stored since the conversation was last opened.
  final int unread;

  /// The owner asked for no notifications from this conversation, and the mute has not ended. Its
  /// messages are kept and counted as any other's.
  final bool muted;

  /// When a [muted] conversation notifies again by itself. Null for a mute that lasts until it is
  /// lifted, and when not muted.
  final DateTime? mutedUntil;

  /// The owner put the conversation out of the list until its next incoming message. A later
  /// ticket also stops copying an archived group to radios (NEWCOMER-APP-55): this is the one flag.
  final bool archived;

  @override
  String toString() => 'Conversation($id, $unread unread${muted ? ', muted' : ''}${archived ? ', archived' : ''})';
}

/// One message as it is kept.
class StoredMessage {
  const StoredMessage({
    required this.id,
    required this.conversation,
    required this.outgoing,
    required this.text,
    required this.senderName,
    required this.senderTime,
    required this.localTime,
    required this.state,
    required this.attempts,
    this.pathLength,
    this.hops,
    this.snr,
    this.rssi,
    this.radio,
    this.sentFrom,
  });

  /// Counts up in the order the messages were stored.
  final int id;
  final ConversationId conversation;
  final bool outgoing;
  final String text;

  /// Who wrote an incoming channel message. Null when the text carried no name, for a direct
  /// message, and for an outgoing one.
  final String? senderName;

  /// Seconds since the epoch by the sender's clock: the other radio's for an incoming message, this
  /// one's for an outgoing.
  final int senderTime;

  /// When the message was stored, by the phone's clock.
  final DateTime localTime;

  /// How far an outgoing message has come. Null for an incoming message.
  final DeliveryState? state;

  /// The times the radio sent an outgoing message.
  final int attempts;

  /// How an incoming message came, as the radio gave it: see [route]. Null for an outgoing message
  /// and for one kept before this was kept.
  final int? pathLength;

  /// The radios an incoming message passed, in order, as the first bytes of each one's key
  /// ([bytesPerHop] of them each). Null when the radio did not report the packet that carried it.
  final Uint8List? hops;

  /// How far above the noise this radio heard the packet that carried an incoming message, in dB
  /// (below it when negative): from the packet that gave [hops], else from the message frame itself.
  /// Null when not known, and for an outgoing message.
  final double? snr;

  /// How strong that packet was at this radio, in dBm. Null when no packet was matched to it.
  final int? rssi;

  /// The public key, in 64 hex digits, of the owner's radio that an outgoing message was given to
  /// (also one it refused), or that handed an incoming one over first. Null when not known, and for one kept before this was kept.
  final String? radio;

  /// The name of the owner's radio that an outgoing message went through, as others then saw it, when it was
  /// not the first of the radios. Null for one sent through the first, or the only one.
  final String? sentFrom;

  /// How many bytes of its key each of [hops] is.
  int get bytesPerHop => ((pathLength ?? 0) >> 6) + 1;

  /// How an incoming message came: -1 along a route the radios had learned, else the number of
  /// radios that passed it on (0: straight from the sender's radio). Null when it is not known.
  int? get route => switch (pathLength) {
    null => null,
    0xFF => -1,
    final length => length & 63,
  };

  @override
  String toString() => 'StoredMessage($id, ${outgoing ? 'out, ${state?.name}' : 'in'})';
}

/// A name the radio gave a contact's key, and when this phone saw the key with it.
class KeptName {
  const KeptName({required this.key, required this.name, required this.firstSeen, required this.lastSeen});

  /// The contact's public key in 64 hex digits, as in a [ConversationId] of a contact.
  final String key;
  final String name;

  /// When this phone first saw the key with this name.
  final DateTime firstSeen;

  /// When the name last became the key's, or last gave way to another name.
  final DateTime lastSeen;

  @override
  bool operator ==(Object other) =>
      other is KeptName && other.key == key && other.name == name && other.firstSeen == firstSeen && other.lastSeen == lastSeen;

  @override
  int get hashCode => Object.hash(key, name, firstSeen, lastSeen);

  @override
  String toString() => 'KeptName(${key.substring(0, 8)}, $name, $firstSeen, $lastSeen)';
}

/// A contact as the owner's radios have it: what the contact's own adverts say, when it was last heard,
/// and which of the radios hold it. No path and no flags: those are one radio's own.
class KeptContact {
  const KeptContact({
    required this.key,
    required this.name,
    required this.typeCode,
    required this.latitude,
    required this.longitude,
    required this.lastAdvert,
    required this.lastModified,
    required this.radios,
  });

  KeptContact.of(Contact contact, {required String key, required Set<String> radios})
    : this(
        key: key,
        name: contact.name,
        typeCode: contact.typeCode,
        latitude: contact.latitude,
        longitude: contact.longitude,
        lastAdvert: contact.lastAdvert,
        lastModified: contact.lastModified,
        radios: radios,
      );

  /// The contact's public key in 64 hex digits, as in a [ConversationId] of a contact.
  final String key;

  /// The rest as in [Contact].
  final String name;
  final int typeCode;
  final double latitude;
  final double longitude;
  final int lastAdvert;
  final int lastModified;

  /// The public keys of the owner's radios that hold it, in 64 hex digits. Empty for one that is kept only
  /// because of its conversation.
  final Set<String> radios;

  KeptContact heldBy(Set<String> radios) => KeptContact(
    key: key,
    name: name,
    typeCode: typeCode,
    latitude: latitude,
    longitude: longitude,
    lastAdvert: lastAdvert,
    lastModified: lastModified,
    radios: radios,
  );

  /// Whether this is from a later advert than [other], or heard later when it is the same one.
  bool isNewerThan(KeptContact other) =>
      lastAdvert > other.lastAdvert || (lastAdvert == other.lastAdvert && lastModified > other.lastModified);

  /// As a contact without a path.
  Contact get contact => _contact(0, Contact.pathUnknown, Uint8List(0));

  /// These words, with the path and the flags of [own], which is a radio's contact with this key.
  Contact on(Contact own) => _contact(own.flags, own.outPathLength, own.outPath);

  Contact _contact(int flags, int pathLength, Uint8List path) => Contact(
    publicKey: Uint8List.fromList([for (var i = 0; i < 64; i += 2) int.parse(key.substring(i, i + 2), radix: 16)]),
    typeCode: typeCode,
    flags: flags,
    outPathLength: pathLength,
    outPath: path,
    name: name,
    lastAdvert: lastAdvert,
    latitude: latitude,
    longitude: longitude,
    lastModified: lastModified,
  );

  (String, String, int, double, double, int, int) get _said => (key, name, typeCode, latitude, longitude, lastAdvert, lastModified);

  @override
  bool operator ==(Object other) =>
      other is KeptContact && other._said == _said && other.radios.length == radios.length && other.radios.containsAll(radios);

  @override
  int get hashCode => Object.hash(_said, Object.hashAllUnordered(radios));

  @override
  String toString() => 'KeptContact(${key.substring(0, 8)}, $name, $lastAdvert, ${radios.length} radios)';
}

/// Throws [ArgumentError] when [key] is not a public key in 64 hex digits.
void checkNameKey(String key) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) throw ArgumentError.value(key, 'key', 'not a public key in hex');
}

/// The conversations, their messages and a few settings, kept across restarts.
///
/// The rules:
/// - a conversation appears with its first message, or when [keepConversation] is called. Every call
///   that names a conversation gives its title too, and the title kept is the latest given;
/// - an incoming message is stored ONCE. The radio can hand the same message over again (its queue
///   is read again after a lost answer or a restart), so a message with the same conversation,
///   sender name, sender time and text as one already kept is dropped. The cost: when one sender
///   writes the same words twice within the same second of its clock, the second is not kept;
/// - a stored incoming message adds one to its conversation's unread count; a dropped one and an
///   outgoing one do not. [markRead] sets the count to 0;
/// - a stored message, in or out, sets the conversation's latest time. A change of state does not;
/// - an outgoing message is known by the id its [Outbox] gave it, and each [OutgoingMessage] the
///   outbox reports for that id replaces the state and the attempts kept. An outbox counts from 1,
///   so its ids mean something only while it lives: [settleOutgoing] is called before a new one is
///   listened to. With several radios each has its outbox, and the caller's name for it (`outbox`)
///   goes with every call: the same id in two outboxes is two messages;
/// - a message keeps the radio it went through (`radio`, its public key). For one that two radios
///   heard, that is the first that handed it over; for an outgoing one, the first that was told;
/// - a channel conversation takes channel messages and a contact's takes direct messages; the other
///   kind is refused with [ArgumentError];
/// - [mergeConversation] moves one direct conversation into another: its messages keep their ids, so
///   the two read in the order they were stored; an incoming message the other already holds is
///   dropped, and the one that stays keeps its own radio; the unread counts are added and the later of the two latest times is kept; the result
///   is muted when either was;
/// - a conversation is not muted until [setMuted] says so, and stays as it was set through every
///   message, title and opening. A mute with an end is over by itself once the store's clock has
///   reached it: the conversation reads as not muted from then on. A merge is muted when either
///   was, until the later end, or with no end when either had none;
/// - a conversation is not archived until [setArchived] says so. A stored incoming message brings
///   it back; an outgoing one does not;
/// - [deleteConversation] takes a conversation and all its messages away, from this phone only:
///   nothing is said to the radio. What the radio hands over afterwards is new: a message makes the
///   conversation again, unmuted and with nothing unread but that message, and a message that was
///   kept before the delete is stored again if the radio hands it over again. A report of the
///   outbox for a deleted message stores nothing;
/// - [keepName] keeps each name a contact's key has had once, by key and name: the first call for a
///   pair sets its first and last seen, a later one only its last seen. A deleted conversation
///   leaves its names;
/// - [keepContacts] keeps the contacts of the owner's radios, and which radio holds which. One that no
///   radio holds any more is taken away, unless there is a conversation with it. It is not said in
///   [changes]: a radio hears its contacts all the time;
/// - no channel secret and no key but the public key of a contact or of an own radio is taken or kept.
abstract interface class ChatStore {
  /// One event after every call that changed what is kept.
  Stream<void> get changes;

  /// Makes the conversation when it is not there, and gives it [title].
  Future<void> keepConversation(ConversationId id, {required String title});

  /// The latest message first; conversations with no message last.
  Future<List<Conversation>> conversations();

  /// Null when there is no such conversation.
  Future<Conversation?> conversation(ConversationId id);

  /// The latest [limit] messages of a conversation, oldest first. With [before], the latest ones
  /// whose id is lower: the page above.
  Future<List<StoredMessage>> messages(ConversationId id, {int limit = 100, int? before});

  /// What was sent from here in a conversation with the time [senderTime], oldest first.
  Future<List<StoredMessage>> sentAt(ConversationId id, int senderTime);

  /// Stores a received message, with the path and the [snr] (dB) and [rssi] (dBm) of the packet
  /// that carried it when the radio reported that packet, and the [radio] that handed it over. False
  /// when it was kept already and so was dropped. Throws [ArgumentError] for a [radio] that is not 64
  /// hex digits, as the two below do.
  Future<bool> addIncoming(
    ConversationId id,
    IncomingMessage message, {
    required String title,
    Uint8List? hops,
    double? snr,
    int? rssi,
    String? radio,
  });

  /// Stores a message given to the outbox, with the state it has, and gives the stored message's id.
  /// A message of this outbox id that is kept already is left as it is.
  Future<int> addOutgoing(ConversationId id, OutgoingMessage message, {required String title, String outbox = '', String? radio, String? sentFrom});

  /// Takes a later report of the outbox for a message stored with [addOutgoing]. False when no
  /// message of that outbox id is kept: nothing is stored then. [radio] is kept when none was yet.
  Future<bool> updateOutgoing(OutgoingMessage message, {String outbox = '', String? radio});

  /// For when the outbox that sent the kept messages is gone: those it left `sending` or `sent`
  /// become `notConfirmed`, since nothing will confirm them now, and its ids are let go. Without
  /// [outbox], all of them, as at the app's start.
  /// Gives the number of messages whose state changed.
  Future<int> settleOutgoing({String? outbox});

  /// Moves everything of [from] into [into], gives [into] the [title], and takes [from] away. False
  /// when there is no [from]: nothing changes then. Throws [ArgumentError] when either is a channel
  /// or the two are the same.
  Future<bool> mergeConversation(ConversationId from, ConversationId into, {required String title});

  /// The conversation was opened: its unread count becomes 0.
  Future<void> markRead(ConversationId id);

  /// Mutes the conversation, until [until] when given, or lets it notify again. Nothing happens when
  /// there is no such conversation, or it is that way already.
  Future<void> setMuted(ConversationId id, {required bool muted, DateTime? until});

  /// Puts the conversation out of the list, or back. Nothing happens when there is no such
  /// conversation, or it is that way already.
  Future<void> setArchived(ConversationId id, {required bool archived});

  /// Takes the conversation and its messages away. False when there is no such conversation:
  /// nothing changes then.
  Future<bool> deleteConversation(ConversationId id);

  /// Every name kept for a contact's key: by key, then the first seen first.
  Future<List<KeptName>> keptNames();

  /// Keeps [name] for the contact whose public key is [key] (64 hex digits) as seen at [at]. A pair
  /// not kept yet gets [at] as its first and last seen; a kept one gets [at] as its last seen. True
  /// when the pair is new. Throws [ArgumentError] for a key that is not 64 hex digits.
  Future<bool> keepName(String key, String name, DateTime at);

  /// Every contact kept, by key.
  Future<List<KeptContact>> keptContacts();

  /// Keeps each of [put] as it is, held by the radio with the public key [radio], and lets that radio no
  /// longer hold those whose keys are in [gone]. The other radios' are left as they were. All of it or, when
  /// it fails, nothing. Throws [ArgumentError] for a key that is not 64 hex digits.
  Future<void> keepContacts(String radio, {required List<KeptContact> put, required List<String> gone});

  /// Null when [key] was never set.
  Future<String?> setting(String key);

  /// Null for [value] takes the setting away.
  Future<void> putSetting(String key, String? value);

  Future<void> close();
}

/// Throws [ArgumentError] when [radio] is given and is not a public key in 64 hex digits.
void checkRadio(String? radio) {
  if (radio != null && !RegExp(r'^[0-9a-f]{64}$').hasMatch(radio)) throw ArgumentError.value(radio, 'radio', 'not a public key in hex');
}

/// Throws [ArgumentError] when a message of this kind does not belong in the conversation.
void checkKind(ConversationId id, {required bool channelMessage}) {
  if (id.isChannel != channelMessage) {
    throw ArgumentError.value(id, 'id', channelMessage ? 'a channel message needs a channel' : 'a direct message needs a contact');
  }
}

/// Throws [ArgumentError] when [from] cannot be merged into [into].
void checkMerge(ConversationId from, ConversationId into) {
  if (from.isChannel || into.isChannel) throw ArgumentError.value(from, 'from', 'a channel is not merged');
  if (from == into) throw ArgumentError.value(from, 'from', 'a conversation is not merged into itself');
}

/// The name kept for an incoming message's sender: the channel message's, else none.
String? senderNameOf(IncomingMessage message) {
  final name = message is ChannelMessage ? message.senderName : null;
  return name == null || name.isEmpty ? null : name;
}

/// Whether a mute kept as [muted] and [until] (milliseconds, null for no end) still holds at [now].
bool muteHolds(bool muted, int? until, DateTime now) => muted && (until == null || until > now.millisecondsSinceEpoch);

/// The mute of two merged conversations, each kept as a flag and an end: muted when either holds,
/// until the later end, or with no end when either had none.
(bool, int?) mergedMute((bool, int?) a, (bool, int?) b, DateTime now) {
  final holding = [a, b].where((m) => muteHolds(m.$1, m.$2, now)).toList();
  if (holding.isEmpty) return (false, null);
  if (holding.any((m) => m.$2 == null)) return (true, null);
  return (true, holding.map((m) => m.$2!).reduce((x, y) => x > y ? x : y));
}

/// The states [ChatStore.settleOutgoing] ends: nothing more will be said about them.
const List<DeliveryState> unsettledStates = [DeliveryState.sending, DeliveryState.sent];

/// What the owner chose under "Advanced" for the scope: a region's name, no scope, automatic, or
/// that the radio decides by itself.
class OwnerScope {
  const OwnerScope.automatic() : name = null, noScope = false, radioDecides = false;
  const OwnerScope.noScope() : name = null, noScope = true, radioDecides = false;
  const OwnerScope.radioDecides() : name = null, noScope = false, radioDecides = true;

  /// Throws [ArgumentError] when [name] is not a region's name as [RegionAnnouncement] writes it.
  OwnerScope.named(String this.name) : noScope = false, radioDecides = false {
    if (!RegionAnnouncement.isRegionName(name!)) throw ArgumentError.value(name, 'name', 'not a region name');
  }

  /// What the owner chose, read from the scope in use: a choice from any other source is the app's
  /// own, so the owner's is "automatic".
  factory OwnerScope.of(ScopeChoice choice) {
    if (choice.source == ScopeSource.radio) return const OwnerScope.radioDecides();
    if (choice.source != ScopeSource.chosen) return const OwnerScope.automatic();
    final scope = choice.scope;
    return scope == null ? const OwnerScope.noScope() : OwnerScope.named(scope);
  }

  /// Reads what [written] gives. Anything else, and null, is automatic.
  factory OwnerScope.read(String? written) {
    if (written == 'none') return const OwnerScope.noScope();
    if (written == 'radio') return const OwnerScope.radioDecides();
    if (written != null && written.startsWith('scope:')) {
      final name = written.substring(6);
      if (RegionAnnouncement.isRegionName(name)) return OwnerScope.named(name);
    }
    return const OwnerScope.automatic();
  }

  /// The setting it is kept under.
  static const String settingKey = 'scope.owner';

  final String? name;
  final bool noScope;

  /// The radio learns the scope by itself, and the app sets none.
  final bool radioDecides;

  bool get isAutomatic => name == null && !noScope && !radioDecides;

  /// `automatic`, `none`, `radio`, or `scope:` and the name (a region may be called "none").
  String get written {
    if (radioDecides) return 'radio';
    return noScope ? 'none' : (name == null ? 'automatic' : 'scope:$name');
  }

  /// Makes [controller] hold this choice.
  void applyTo(ScopeController controller) {
    final name = this.name;
    if (radioDecides) {
      controller.letRadioDecide();
    } else if (noScope) {
      controller.chooseNoScope();
    } else if (name == null) {
      controller.chooseAutomatic();
    } else {
      controller.chooseScope(name);
    }
  }

  @override
  bool operator ==(Object other) => other is OwnerScope && other.name == name && other.noScope == noScope && other.radioDecides == radioDecides;

  @override
  int get hashCode => Object.hash(name, noScope, radioDecides);

  @override
  String toString() => 'OwnerScope($written)';
}

/// The owner's scope choice among the settings, so that it is the same after a restart.
extension OwnerScopeSetting on ChatStore {
  /// Automatic when nothing was saved.
  Future<OwnerScope> loadOwnerScope() async => OwnerScope.read(await setting(OwnerScope.settingKey));

  Future<void> saveOwnerScope(OwnerScope scope) => putSetting(OwnerScope.settingKey, scope.written);
}
