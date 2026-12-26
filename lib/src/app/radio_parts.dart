import 'dart:async';

import '../link/link.dart';
import '../radio/channel_list.dart';
import '../radio/contact_book.dart';
import '../radio/inbox.dart';
import '../radio/outbox.dart';
import '../radio/radio_session.dart';
import '../scope/scope_controller.dart';
import '../scope/scope_engine.dart';

/// What belongs to one radio: its link, and everything that talks to the radio over it. Nothing here
/// is shared with another radio.
class RadioParts {
  RadioParts._(this.link, this.session, this.contacts, this.channels, this.inbox, this.outbox, this.scope);

  /// Builds the parts on [link], which may be off. The rest is as for `AppState.open`.
  factory RadioParts(
    Link link, {
    required DateTime Function() now,
    required Timer Function(Duration, void Function()) newTimer,
    required Duration timeout,
    String? countryCode,
  }) {
    final session = RadioSession(link, now: now, timeout: timeout, newTimer: newTimer);
    final outbox = Outbox(session);
    return RadioParts._(
      link,
      session,
      ContactBook(session),
      ChannelList(session),
      Inbox(session),
      outbox,
      ScopeController(session, outbox, engine: ScopeEngine(countryCode: countryCode)),
    );
  }

  final Link link;
  final RadioSession session;
  final ContactBook contacts;
  final ChannelList channels;
  final Inbox inbox;
  final Outbox outbox;
  final ScopeController scope;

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
