import '../radio/outbox.dart';

/// Every sentence the screens show, in one place. English for now; the translation mechanism
/// replaces this class and keeps the names.
///
/// The rules they are written by: plain words, a number where there is one, no exclamation marks,
/// a button says what it does, and a fault is two sentences: what happened, then what to do.
abstract final class Strings {
  static const appName = 'Stafett';

  // The status line.
  static const statusNoRadio = 'No radio yet.';
  static const statusTapToPair = 'Tap to pair one.';
  static const statusConnecting = 'Connecting…';
  static String statusConnectingTo(String radio) => 'Connecting to $radio…';
  static String statusConnected(int repeaters) => switch (repeaters) {
    0 => 'Connected. No repeaters heard yet.',
    1 => 'Connected. 1 repeater heard.',
    _ => 'Connected. $repeaters repeaters heard.',
  };
  static const statusNotConnected = 'Not connected.';
  static const statusOutOfReach = 'Radio out of reach. Trying again.';
  static const statusBluetoothOff = 'Bluetooth is off.';
  static const statusPairingLost = 'Pairing was lost.';
  static const statusNotAllowed = 'Stafett may not use Bluetooth.';
  static const statusTapToFix = 'Tap to fix.';

  // The conversations list.
  static const newChat = 'New chat';
  static const pairRadio = 'Pair a radio';
  static const emptyNoRadio = 'Stafett sends messages through a MeshCore radio. Switch yours on and keep it close to the phone.';
  static const emptyNoChats = 'No chats yet. Write to someone your radio has heard, or on a channel.';
  static const noMessagesYet = 'No messages yet';
  static String unread(int count) => count == 1 ? '1 unread message' : '$count unread messages';
  static String fromSender(String name, String text) => '$name: $text';

  /// What a message of yours that did not get through starts with in the list.
  static String problemPrefix(DeliveryState state) => state == DeliveryState.failed ? 'Not sent.' : 'Not confirmed.';

  // New chat.
  static const channels = 'Channels';
  static const people = 'People';
  static const channelNameLabel = 'Channel name';
  static const channelNameHint = '#name of a channel';
  static const join = 'Join';
  static const searchPeople = 'Search by name';
  static const nobodyHeard = 'Nobody heard yet. A person shows here when your radio has heard theirs.';
  static const nobodyByThatName = 'Nobody by that name.';
  static const notConnectedNoLists = 'The radio is not connected. People and channels show here when it is.';
  static const channelNameBad = 'That is not a channel name. Use letters a to z, digits and hyphens, at most 30.';
  static const channelsFull = 'The radio has no room for another channel. One has to be removed before a new one fits.';
  static const radioNoAnswer = 'The radio did not answer. Check that it is connected, then try again.';

  // The chat.
  static const messageHint = 'Message';
  static const send = 'Send';
  static const sendAgain = 'Send again';
  static const today = 'Today';
  static const yesterday = 'Yesterday';

  /// What is left of a message's length, said from 20 down.
  static String roomLeft(int left) => left == 0 ? 'No room for more.' : 'Room for $left more.';
  static String tooLongBy(int over) => 'Too long by $over.';

  static const notSentNoRadio =
      'The radio is not connected, so the message was not sent. Switch the radio on and hold it close to the phone, then send again.';
  static const notSentPersonGone =
      'The radio no longer has this person in its list, so the message was not sent. They are back when the radio hears theirs again.';
  static const notSentChannelGone =
      'This channel is not on the radio any more, so the message was not sent. Join it again under New chat.';
  static const notSentTooLong = 'The message is too long for the radio, so it was not sent. Write a shorter one.';

  /// What stands under the newest of your messages when it did not get through: what happened, and
  /// what may be the reason. [attempts] is the times the radio sent it.
  static String problemWords(DeliveryState state, {required bool channel, required int attempts}) {
    if (state == DeliveryState.failed) return 'The radio did not take the message. Check that it is connected.';
    final twice = attempts >= 2;
    if (channel) {
      return '${twice ? 'The message went out twice and no repeater was heard passing it on.' : 'No repeater was heard passing the message on.'} '
          'There may be no repeater in reach.';
    }
    return '${twice ? 'The message went out twice and no answer came back.' : 'No answer came back to the message.'} '
        'The other radio may be off or out of reach.';
  }

  // "Message this person", from a name in a channel.
  static const messageThisPerson = 'Message this person';
  static String messagePerson(String name) => 'Message $name';
  static String nobodyNamed(String name) =>
      'Nobody named $name is in the radio\'s list of people. A direct chat can start when the radio has heard theirs.';
  static String severalNamed(int count, String name) =>
      'The radio has heard $count people named $name. Stafett cannot tell which of them wrote this.';

  static const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  static const _longMonths = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  /// The day a run of messages came, as it stands between two days in a chat: "Today", "Yesterday",
  /// else the weekday and the date, with the year when it is not this one.
  static String chatDay(DateTime at, DateTime now) {
    bool sameDay(DateTime other) => at.year == other.year && at.month == other.month && at.day == other.day;
    if (sameDay(now)) return today;
    if (sameDay(DateTime(now.year, now.month, now.day - 1))) return yesterday;
    final day = '${_days[at.weekday - 1]} ${at.day} ${_longMonths[at.month - 1]}';
    return at.year == now.year ? day : '$day ${at.year}';
  }

  /// The time of day, by the phone's 24-hour setting.
  static String clock(DateTime at, {required bool use24Hour}) {
    final minute = at.minute.toString().padLeft(2, '0');
    if (use24Hour) return '${at.hour.toString().padLeft(2, '0')}:$minute';
    final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
    return '$hour:$minute ${at.hour < 12 ? 'am' : 'pm'}';
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// When a conversation's latest message came, as short as it can be said: the time for today, the
  /// day for this year, the day and the year before that.
  static String listTime(DateTime at, DateTime now, {required bool use24Hour}) {
    if (at.year == now.year && at.month == now.month && at.day == now.day) {
      return clock(at, use24Hour: use24Hour);
    }
    final day = '${at.day} ${_months[at.month - 1]}';
    return at.year == now.year ? day : '$day ${at.year}';
  }
}
