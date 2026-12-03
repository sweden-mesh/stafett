import '../store/chat_store.dart';

/// The words of one notification: a first line, and a second where there is more to say.
class NoticeWords {
  const NoticeWords(this.title, [this.text]);

  final String title;
  final String? text;

  @override
  bool operator ==(Object other) => other is NoticeWords && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(title, text);

  @override
  String toString() => text == null ? 'NoticeWords($title)' : 'NoticeWords($title | $text)';
}

/// The one notification of a conversation with messages the person has not seen.
class MessageNotice {
  const MessageNotice({
    required this.conversation,
    required this.title,
    required this.text,
    required this.count,
    required this.countWords,
    required this.quiet,
  });

  final ConversationId conversation;

  /// The conversation's name.
  final String title;

  /// The newest message.
  final String text;

  /// The messages that came since the conversation was last on the screen.
  final int count;

  /// [count] in words. Null for one message.
  final String? countWords;

  /// The phone made its sound for this conversation a moment ago: this one changes the words only.
  final bool quiet;

  @override
  String toString() => 'MessageNotice($conversation, $title | $text, $count${quiet ? ', quiet' : ''})';
}

/// What the app asks of the phone's notifications, and nothing more. The phone's own is
/// `PhoneNotifier`, which decides nothing; the tests have a fake.
abstract interface class Notifier {
  /// Starts the foreground service that keeps the app alive with the screen off, or changes the
  /// words of its notification. True when the service was running already; false when it was asked
  /// to start, which Android may refuse.
  Future<bool> keepAlive(NoticeWords words);

  /// Stops the service and takes its notification away.
  Future<void> letGo();

  /// Shows the notification of [notice]'s conversation, in place of the one it had.
  Future<void> showMessage(MessageNotice notice);

  /// Takes the notification of that conversation away.
  Future<void> clearMessage(ConversationId conversation);

  /// Shows the one "radio disconnected" notification.
  Future<void> showRadioGone(NoticeWords words);

  Future<void> clearRadioGone();

  /// The conversation of each message notification the person tapped.
  Stream<ConversationId> get opened;
}
