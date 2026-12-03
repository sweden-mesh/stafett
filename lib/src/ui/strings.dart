import '../radio/outbox.dart';
import '../scope/scope_engine.dart';

/// Every sentence the screens show, in one place. English for now; the translation mechanism
/// replaces this class and keeps the names.
///
/// The rules they are written by: plain words, a number where there is one, no exclamation marks,
/// a button says what it does, and a fault is two sentences: what happened, then what to do.
abstract final class Strings {
  static const appName = 'Stafett';

  // The status line.
  static const statusNoRadio = 'No radio connected.';
  static const statusTapToPair = 'Tap to connect one.';
  static const statusConnecting = 'Connecting…';
  static String statusConnectingTo(String radio) => 'Connecting to $radio…';

  /// [radios] is the number of other radios heard passing messages on (repeaters, in radio words).
  static String statusConnected(int radios) => switch (radios) {
    0 => 'Connected. Waiting to hear other radios.',
    1 => 'Connected. 1 radio nearby passes messages on.',
    _ => 'Connected. $radios radios nearby pass messages on.',
  };
  static const statusNotConnected = 'Not connected.';
  static const statusOutOfReach = 'Radio out of reach. Trying again.';
  static const statusBluetoothOff = 'Bluetooth is off.';
  static const statusPairingLost = 'The radio must be connected again.';
  static const statusNotAllowed = 'Stafett cannot use Bluetooth.';
  static const statusTapToFix = 'Tap to fix.';

  // The conversations list.
  static const newChat = 'New chat';
  static const pairRadio = 'Connect your radio';
  static const emptyNoChats = 'No chats yet.\nTap the plus button to start one.';

  /// The empty list of a radio that has a group already, as a new radio has "Public".
  static String emptyWithGroup(String group) => 'No chats yet.\nSay hello in the group $group, or tap the plus to start a chat.';
  static String openGroup(String group) => 'Open $group';
  static const more = 'More';
  static const licences = 'Licences';
  static const noMessagesYet = 'No messages yet';
  static String unread(int count) => count == 1 ? '1 unread message' : '$count unread messages';
  static String fromSender(String name, String text) => '$name: $text';

  /// The unread count as the badge shows it.
  static String unreadBadge(int count) => count > 99 ? '99+' : '$count';

  // New chat. What the radio calls a channel is a "group" in every sentence a person reads.
  static const channels = 'Groups';
  static const people = 'People';
  static const joinGroup = 'Join a group by name';
  static const joinGroupWhat =
      'Everyone who types the same name lands in the same group. Anyone who knows the name can read what is written there.';
  static const channelNameLabel = 'Group name';
  static const channelNameHint = 'Group name';
  static const join = 'Join';
  static const searchPeople = 'Search by name';

  /// How a person gets into the list. No time is promised: it depends on when their radio next
  /// says its name within reach of this one.
  static const peopleHow = 'People show up here once your radio has heard theirs. That can take a while.';

  // New chat: the radio says its name to the radios in direct reach, at a tap.
  static const tellNearby = 'Tell people nearby I am here';
  static const tellNearbyDone =
      'Done. Your radio has said your name to the radios close by. Ask your friend to do the same, so that your radio hears theirs.';
  static const tellNearbyTooSoon = 'Your radio did that less than 10 minutes ago. Try again a little later.';
  static const nobodyByThatName = 'No person or group by that name.';
  static const notConnectedNoLists = 'The radio is not connected. People and groups show here when it is.';
  static const channelNameBad = 'That is not a group name. Use letters a to z, digits and hyphens, at most 30.';
  static const channelsFull = 'The radio has no room for another group. One has to be removed before a new one fits.';
  static const radioNoAnswer = 'The radio did not answer. Check that it is connected, then try again.';

  // The chat.
  static const messageHint = 'Message';
  static const send = 'Send';
  static const sendAgain = 'Send again';
  static const today = 'Today';
  static const yesterday = 'Yesterday';

  /// The line under a channel's name in the chat's top bar.
  static const group = 'Group';

  /// What is left of a message's length, said from 20 down.
  static String roomLeft(int left) => switch (left) {
    0 => 'No room for more.',
    1 => 'Room for about 1 more letter.',
    _ => 'Room for about $left more letters.',
  };
  static String tooLongBy(int over) => over == 1 ? 'Too long by 1 letter.' : 'Too long by $over letters.';

  static const notSentNoRadio =
      'The radio is not connected, so the message was not sent. Switch the radio on and hold it close to the phone, then send again.';
  static const notSentPersonGone =
      'The radio no longer has this person in its list, so the message was not sent. They are back when the radio hears theirs again.';
  static const notSentChannelGone =
      'This group is not on the radio any more, so the message was not sent. Join it again under New chat.';
  static const notSentTooLong = 'The message is too long for the radio, so it was not sent. Write a shorter one.';

  /// What stands under the newest of your messages when it did not get through: what happened, and
  /// what may be the reason. [attempts] is the times the radio sent it.
  static String problemWords(DeliveryState state, {required bool channel, required int attempts}) {
    if (state == DeliveryState.failed) return 'Your radio did not send the message. Check that it is connected.';
    final twice = attempts >= 2;
    if (channel) {
      return '${twice ? 'The message went out twice and no other radio was heard passing it on.' : 'No other radio was heard passing the message on.'} '
          'There may be none in reach.';
    }
    return '${twice ? 'The message went out twice and no answer came back.' : 'No answer came back to the message.'} '
        'The other radio may be off or out of reach.';
  }

  // "Message this person", from a name in a channel.
  static const messageThisPerson = 'Message this person';
  static String nobodyNamed(String name) =>
      'Nobody named $name is in the radio\'s list of people. A direct chat can start when the radio has heard theirs.';
  static String severalNamed(int count, String name) =>
      'The radio has heard $count people named $name. Stafett cannot tell which of them wrote this.';

  // The welcome: the first screen while there is no radio and no chat.
  static const welcome = 'Chat with people nearby through small radios, with no mobile coverage and no internet.';
  static const welcomeReady = 'Have your radio switched on and next to the phone.';

  // The first run. Its reader bought a radio because a friend said so, and knows no radio word.
  // A screen is one question or one thing to do: a title that is a plain sentence, at most two
  // short sentences under it, one main button.
  static const next = 'Continue';
  static const tryAgain = 'Try again';
  static const details = 'Details';
  static String setupProgress(int percent) => 'Setup, $percent percent done';

  // The first run: what the phone asks before it looks for the radio.
  static const findRadio = 'Let Stafett look for your radio';
  static const bluetoothWhy =
      'Your phone will now ask if Stafett may find nearby devices. Allow it, so the app can find your radio.';
  static const locationWhy =
      'Your phone will now ask about your location, because older phones need that to find a radio. '
      'Stafett does not read or keep your position.';
  static const bluetoothRefusedTitle = 'Stafett cannot look for your radio';
  static const bluetoothRefused = 'Without a yes to the phone\'s question, the app cannot find your radio. Ask again and allow it.';

  /// [location]: Android 11 and older, where the permission in the phone's settings is "Location".
  static String refusedForGood({required bool location}) =>
      'The phone no longer asks. Open the settings, tap Permissions, then allow ${location ? 'Location' : 'Nearby devices'}.';
  static const askAgain = 'Ask again';
  static const openSettings = 'Open settings';
  static const openBluetoothSettings = 'Open Bluetooth settings';
  static const locationOffTitle = 'Switch on Location on the phone';
  static const locationOff =
      'This phone finds a radio only while its Location is switched on, so switch it on and come back here. '
      'Stafett does not read or keep your position.';
  static const openLocationSettings = 'Open location settings';

  // The first run: the radios found.
  static const searchForRadios = 'Search for radios';
  static const searchAgain = 'Search again';
  static const searching = 'Searching';
  static const lookingForRadio = 'Looking for your radio';
  static const whichRadio = 'Which radio is yours?';
  static const holdClose = 'Switch the radio on and hold it close to the phone.';
  static const noRadioTitle = 'Your radio did not show up';
  static const noRadioFound = 'Check that it is switched on and close to the phone, then search again.';

  /// The number a radio without a screen has. It stands in bold wherever a sentence says it.
  static const pinWithoutScreen = '123456';
  static const pinWhere =
      'When the phone asks for a PIN, type the number on the radio\'s screen. '
      'If your radio has no screen, type $pinWithoutScreen.';

  /// Over the list of radios found: which one to pick, for somebody who knows none of the names.
  static const pickClosest = 'The radio that says “$signalStrong” is most likely yours.';
  static const radioWithoutName = 'Radio without a name';
  static const usbRadio = 'Radio on the USB cable';
  static String usbDetail(String model) => model.isEmpty ? 'Plugged into the phone' : '$model, plugged into the phone';
  static const usbHint = 'A USB cable works too. Plug the radio into the phone and it shows here.';
  static const signalStrong = 'Very close';
  static const signalGood = 'Close by';
  static const signalWeak = 'Further away';
  static String connectingTo(String radio) => 'Connecting to $radio…';

  // The first run: what went wrong. The title says what happened, the sentence what to do.
  static const faultAwayTitle = 'The radio did not answer';
  static const faultAway =
      'It may be switched off or too far away. Switch it on, hold it close to the phone, and try again.';
  static const faultPinTitle = 'The phone and the radio did not connect';
  static const faultPin =
      'The PIN may have been wrong, or the phone\'s question was closed. '
      'The PIN is the number on the radio\'s screen, or $pinWithoutScreen if your radio has no screen.';
  static const faultForgottenTitle = 'The radio no longer knows this phone';
  static const faultForgotten =
      'In the phone\'s Bluetooth settings, find the radio and choose Forget or Unpair. Then come back here and try again.';
  static const faultBluetoothOffTitle = 'Bluetooth is off';
  static const faultBluetoothOff = 'Stafett talks to your radio over Bluetooth. Switch Bluetooth on, then try again.';
  static const faultDroppedTitle = 'The connection was lost';
  static const faultDropped = 'Hold the radio close to the phone and try again.';
  static const faultOtherTitle = 'The radio could not be connected';
  static const faultSilentTitle = 'The radio connected but did not answer';
  static const faultRestart = 'Switch the radio off and on, then try again.';
  static const faultUsbTitle = 'The radio on the cable did not answer';
  static const faultUsb =
      'Unplug the cable and plug it in again. If the phone asks whether Stafett may use the radio, allow it.';

  // Said outside the first run: by "My radio" and by the notification while Stafett stays connected.
  static const doOutOfRange = 'Switch it on and hold it close to the phone.';
  static const doBluetoothOn = 'Switch Bluetooth on to reach your radio.';

  // The first run: notifications.
  static const notificationsTitle = 'Know when a message comes';
  static const notificationsWhy =
      'Your phone will now ask if Stafett may show notifications. '
      'There is one when a message comes, and a quiet one that shows Stafett is connected to your radio.';
  static const notNow = 'Not now';
  static const notificationsOffTitle = 'Notifications are off';
  static const notificationsOff =
      'You will see new messages only when you open Stafett. You can allow notifications later in the phone\'s settings.';

  // The first run: the name.
  static const nameTitle = 'What should people call you?';
  static String nameWhy(String factoryName) => factoryName.isEmpty
      ? 'Others see this name next to your messages.'
      : 'Others see this name next to your messages. Until you choose one, they see $factoryName.';
  static const yourName = 'Your name';
  static const skipForNow = 'Skip for now';

  // The first run: a radio that is set for another part of the world.
  static const areaTitle = 'Your radio is set for another area';
  static String areaWhy(String countryCode) {
    final country = countryName(countryCode);
    return 'People in $country will not hear you, and you will not hear them. Stafett can set the radio for $country now.';
  }

  /// What the button changes and what it leaves alone. Nothing here says that it can be undone:
  /// the app has no way back to the settings the radio had.
  static const areaSafe = 'Only how the radio listens and sends is changed. Your name and your chats stay as they are.';

  static String areaSwitch(String countryCode) => 'Set it for ${countryName(countryCode)}';
  static const areaKeep = 'Keep as it is';
  static const areaNow = 'Now';
  static String areaThen(String countryCode) => 'For ${countryName(countryCode)}';

  /// Frequency, bandwidth, spreading factor and coding rate, as radio people write them.
  static String radioSettings({
    required int frequencyKhz,
    required int bandwidthHz,
    required int spreadingFactor,
    required int codingRate,
  }) => '${frequencyKhz / 1000} MHz, ${bandwidthHz / 1000} kHz, SF$spreadingFactor, CR$codingRate';

  static const _countries = {
    'SE': 'Sweden',
    'FI': 'Finland',
    'DK': 'Denmark',
    'CH': 'Switzerland',
    'FR': 'France',
    'DE': 'Germany',
    'GB': 'the United Kingdom',
  };

  /// A country by its two-letter code. A code without a name here stands as it is.
  static String countryName(String countryCode) => _countries[countryCode.toUpperCase()] ?? countryCode.toUpperCase();

  // "What the ticks mean", behind the three dots. It took the place of the first run's three steps:
  // nothing has to be read before the first message.
  static const ticksTitle = 'What the ticks mean';
  static const ticksHow =
      'Your radio sends the message, and other radios nearby pass it on. No mobile coverage and no internet is used.';
  static const tickSending = 'Your radio has not sent it yet.';
  static const tickSent = 'Your radio has sent it. Nothing has come back yet.';
  static const tickDelivered = 'In a chat with one person: their radio has got your message.';
  static const tickPassedOn = 'In a group: it got out. Another radio passed it on. That does not say who has got it.';
  static const tickMaybe = 'No answer came back. It may still have arrived, and you can send it again.';
  static const tickFailed = 'Your radio did not send it. Check that the radio is connected, then send it again.';

  /// Under the marks: what no mark says.
  static const ticksNotRead = 'No mark says that somebody has read a message. Stafett cannot know that.';

  // My radio: the top, as a chat app's profile, and the rows under it in the order they are needed.
  static const myRadio = 'My radio';
  /// Two lines on purpose: beside the pencil, one line would break after "Tap to".
  static const changeName = 'The name others see.\nTap to change it.';
  static const saveName = 'Save the name';
  static const cancel = 'Cancel';
  static const connected = 'Connected.';

  /// [radios] is the number of other radios heard passing messages on in the last 30 minutes. With
  /// none, the status line's own words without "Connected.".
  static String radiosNearby(int radios) =>
      radios == 0 ? 'Waiting to hear other radios.' : 'Radios nearby that pass messages on: $radios';
  static const doPairAgain = 'Search for radios and connect it again.';
  static const doAllowAgain = 'Search for radios, and allow it when the phone asks.';
  static const useAnotherRadio = 'Use another radio';
  static const forgetWhy = 'Stafett then forgets this radio and looks for another. Your chats stay on the phone.';
  static const forgetRadio = 'Forget this radio';
  static const keepRadio = 'Keep this radio';

  // My radio: staying connected, and notifications.
  static const stayConnected = 'Keep connected in the background';
  static const stayConnectedOn =
      'Messages come in while the screen is off, and the phone shows one quiet notification for it.';
  static const stayConnectedOff = 'Messages come in only while Stafett is open.';
  static const notificationsRefused = 'Notifications are off, so you see a new message only when you open Stafett.';

  // My radio: About this radio, shown last and only when asked for. The one place that says "firmware" and "model".
  static const aboutRadio = 'About this radio';
  static const aboutModel = 'Model';
  static const aboutFirmware = 'Firmware';
  static const aboutLink = 'Connection';
  static const onBluetooth = 'Bluetooth';
  static const onUsb = 'USB cable';
  static const aboutSettings = 'Radio settings';

  // The notification while Stafett stays connected: one short line, and nothing that sounds like an alarm.
  static const serviceConnected = 'Connected to your radio.';
  static const serviceOpenToFix = 'Open Stafett to fix it.';
  static const serviceChannel = 'Staying connected to your radio';
  static const serviceChannelAbout = 'One quiet notification while Stafett stays connected to your radio.';

  // The notifications for messages.
  static const messagesChannel = 'New messages';
  static const messagesChannelAbout = 'New messages, and one notification when your radio has been out of reach for a while.';
  static String newMessages(int count) => '$count new messages';

  /// The first line of a notification for a message in a group: who wrote it, and where.
  static String senderInGroup(String name, String group) => '$name in $group';

  // The "radio disconnected" notification: what happened, then what to do.
  static const goneOutOfReach = 'Your radio is out of reach';
  static const goneOutOfReachDo = 'Switch it on and hold it close to the phone. Stafett then connects by itself.';
  static const goneBluetoothOff = 'Bluetooth is off';
  static const goneBluetoothOffDo = 'Stafett cannot reach your radio. Switch Bluetooth on.';
  static const gonePairingLost = 'Your radio must be connected again';
  static const gonePairingLostDo = 'Open Stafett to fix it.';
  static const goneNotAllowed = 'Stafett cannot use Bluetooth';
  static const goneNotAllowedDo = 'Open Stafett and allow it when the phone asks.';

  // My radio: the Advanced part. The one place that says "region".
  static const advanced = 'Advanced';
  static const advancedWhat = 'Nothing here is needed to chat.';
  static const show = 'Show';
  static const hide = 'Hide';
  static const region = 'Region';
  static const regionWhat =
      'In one area, the radios that pass messages on share a name, the region. A message marked with it stays in that area.';

  /// The region in use and why, in one or two sentences.
  static String regionInUse(ScopeChoice choice) {
    final region = choice.scope;
    return switch (choice.source) {
      ScopeSource.learned => 'In use: $region, heard from the radios nearby.',
      ScopeSource.country => 'In use: $region, the usual one in this country.',
      ScopeSource.none => 'In use: none. No radio nearby has said one.',
      ScopeSource.chosen => region == null ? 'In use: none, chosen by you.' : 'In use: $region, chosen by you.',
      ScopeSource.radio =>
        region == null
            ? 'The radio decides. It had none when Stafett last asked.'
            : 'The radio decides. It had $region when Stafett last asked.',
    };
  }

  static const chosen = 'Chosen';
  static const regionAutomatic = 'Decide for me';
  static const regionAutomaticWhat =
      'Stafett listens to the radios nearby and uses their region, or the usual one in this country when they say none.';
  static const regionNamed = 'A region you type';
  static const regionNamedWhat = 'Every message is marked with the name you type here.';
  static const regionNameHint = 'Region name';
  static const useRegion = 'Use this region';
  static const regionNameForm = 'A region name has letters a to z, digits and single hyphens, at most 30.';
  static const regionNameBad =
      'That is not a region name. Use letters a to z, digits and single hyphens, at most 30.';
  static const regionNone = 'No region';
  static const regionNoneWhat = 'Messages are not marked, and radios that ask for a region do not pass them on.';
  static const regionRadio = 'Let the radio decide';
  static const regionRadioWhat = 'The radio picks the region by itself, also while Stafett is closed.';
  static const regionRadioCannot = 'This radio cannot pick a region by itself.';
  static const publicKey = 'Your radio\'s public address';
  static const publicKeyWhat = 'Also called its public key. It is safe to share, and it is how other radios tell yours from the rest.';
  static const copyKey = 'Copy the address';
  static const keyCopied = 'Copied.';

  /// How full the radio's own list is. [room] is 0 when the radio did not say how many fit.
  static String contactsOnRadio(int count, int room) => room > 0
      ? 'People and radios your radio remembers: $count of $room'
      : 'People and radios your radio remembers: $count';
  static String contactsTidy(int percent) =>
      'When the list is $percent % full, Stafett removes the oldest ones you never wrote to. Radios that pass messages on go first.';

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

  /// When a conversation's latest message came, as chat apps say it: the time for today,
  /// "Yesterday", the weekday for the five days before that, then the day and the month, with the
  /// year when it is not this one. A time on a day after today (a clock that was wrong) is a date.
  static String listTime(DateTime at, DateTime now, {required bool use24Hour}) {
    // Counted in calendar days, in UTC so that a day with a changed clock is still one day.
    final daysAgo = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
    if (daysAgo == 0) return clock(at, use24Hour: use24Hour);
    if (daysAgo == 1) return yesterday;
    if (daysAgo > 1 && daysAgo < 7) return _days[at.weekday - 1];
    final day = '${at.day} ${_months[at.month - 1]}';
    return at.year == now.year ? day : '$day ${at.year}';
  }
}
