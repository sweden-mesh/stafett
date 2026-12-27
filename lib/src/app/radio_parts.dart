import 'dart:async';
import 'dart:typed_data';

import '../link/link.dart';
import '../radio/channel_list.dart';
import '../radio/contact_book.dart';
import '../radio/inbox.dart';
import '../radio/outbox.dart';
import '../radio/radio_session.dart';
import '../scope/scope_controller.dart';
import '../scope/scope_engine.dart';
import '../store/chat_store.dart';
import 'heard_ways.dart';

/// What belongs to one radio: its link, and everything that talks to the radio over it. Nothing here
/// is shared with another radio.
class RadioParts {
  RadioParts._(this.link, this.session, this.contacts, this.channels, this.inbox, this.outbox, this.scope, this.name, this.ways);

  /// Builds the parts on [link], which may be off. [name] is another one for each radio the app holds.
  /// The rest is as for `AppState.open`.
  factory RadioParts(
    Link link, {
    String name = '',
    required DateTime Function() now,
    required Timer Function(Duration, void Function()) newTimer,
    required Duration timeout,
    String? countryCode,
  }) {
    final session = RadioSession(link, now: now, timeout: timeout, newTimer: newTimer);
    final inbox = Inbox(session);
    final channels = ChannelList(session)..takeWaiting = inbox.drain;
    // A group's message says only its place on the radio: until the groups were read once, the radio keeps it.
    inbox.waitAtStart = () => channels.slots.isEmpty;
    final outbox = Outbox(session)..atSlot = channels.atSlot;
    return RadioParts._(
      link,
      session,
      ContactBook(session),
      channels,
      inbox,
      outbox,
      ScopeController(session, outbox, engine: ScopeEngine(countryCode: countryCode)),
      name,
      HeardWays(now: now),
    );
  }

  final Link link;
  final RadioSession session;
  final ContactBook contacts;
  final ChannelList channels;
  final Inbox inbox;
  final Outbox outbox;
  final ScopeController scope;

  /// What the store calls this radio's [outbox]: every outbox counts its messages from 1.
  final String name;

  /// The paths of the text packets this radio heard lately, for the messages they carried.
  final HeardWays ways;

  /// The conversation, its title and what the message says it was sent from ([StoredMessage.sentFrom]), by the
  /// outbox's id, of every message sent through this radio, and
  /// the ids of those that are in the store.
  final Map<int, (ConversationId, String, String?)> sent = {};
  final Set<int> stored = {};

  /// The reading of the contacts and the groups at the last start. True when the contacts were read.
  Future<bool> lists = Future<bool>.value(false);

  /// The start under way, null when there is none.
  Future<bool>? starting;

  /// The giving of contacts to this radio, one pass at a time, and whether one is asked for that has not begun.
  Future<void> sharing = Future<void>.value();
  bool shareAsked = false;

  /// The putting of the phone's groups on this radio, as [sharing], for one that is not in use.
  Future<void> grouping = Future<void>.value();
  bool groupsAsked = false;

  /// The groups this radio had when they were last looked at: only others than those are news to share.
  Set<ConversationId> groupsSeen = const {};

  /// The phone's groups that found no free slot on this radio at the last copy, latest message first.
  List<String> withoutRoom = const [];

  /// This radio's work with the store, one piece at a time. A queue for each radio: one that does not
  /// answer holds up nothing that came through another.
  Future<void> work = Future<void>.value();

  /// The radio's public key as the store keeps it. Null while it is not started.
  String? get key => keyText(session.selfInfo?.publicKey);

  /// Its key and name as the phone has noted them, for a radio that has not been there since the app's start.
  ({String key, String name})? noted;

  /// Its key and name as they were last known, to speak of it while it is away.
  ({String key, String name})? get lastKnown => switch (session.lastSelfInfo) {
    final self? => (key: keyText(self.publicKey)!, name: self.name.trim()),
    null => noted,
  };

  static String? keyText(Uint8List? key) => key == null ? null : ConversationId.contactKey(key).value.substring(2);

  /// The session last, as the others use it. The link is not closed: it is whoever gave it that does.
  Future<void> dispose() async {
    await scope.dispose();
    await outbox.dispose();
    await inbox.dispose();
    await channels.dispose();
    await contacts.dispose();
    await session.dispose();
  }
}
