import '../store/chat_store.dart';

/// The words of one notification: a first line, and a second where there is more to say. The
/// service's can have a button, which disconnects the radio.
class NoticeWords {
  const NoticeWords(this.title, [this.text, this.button]);

  final String title;
  final String? text;
  final String? button;

  @override
  bool operator ==(Object other) =>
      other is NoticeWords && other.title == title && other.text == text && other.button == button;

  @override
  int get hashCode => Object.hash(title, text, button);

  @override
  String toString() => 'NoticeWords(${[title, ?text, ?button].join(' | ')})';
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
    this.alarm = false,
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

  /// An alarm: it pops up, and it has a notification of its own beside the conversation's, so that
  /// no later message takes its place.
  final bool alarm;

  @override
  String toString() => 'MessageNotice($conversation, $title | $text, $count${quiet ? ', quiet' : ''}${alarm ? ', alarm' : ''})';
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

  /// Shows the notification of [notice]'s conversation, in place of the one it had. An alarm takes
  /// the place of the conversation's last alarm only.
  Future<void> showMessage(MessageNotice notice);

  /// Takes the notification of that conversation away, and its alarm's.
  Future<void> clearMessage(ConversationId conversation);

  /// Shows the one "radio disconnected" notification.
  Future<void> showRadioGone(NoticeWords words);

  Future<void> clearRadioGone();

  /// Shows the one notification that the person's own alarm was given up.
  Future<void> showAlarmGivenUp(NoticeWords words);

  Future<void> clearAlarmGivenUp();

  /// One event each time the person taps that one.
  Stream<void> get alarmOpened;

  /// The conversation of each message notification the person tapped.
  Stream<ConversationId> get opened;

  /// One event each time the person taps the button in the service's notification.
  Stream<void> get disconnects;
}
