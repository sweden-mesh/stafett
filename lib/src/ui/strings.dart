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
  static const statusNoRadio = 'No radio yet.';
  static const statusTapToPair = 'Tap to pair one.';
  static const statusConnecting = 'Connecting…';
  static String statusConnectingTo(String radio) => 'Connecting to $radio…';

  /// [radios] is the number of other radios heard passing messages on (repeaters, in radio words).
  static String statusConnected(int radios) => switch (radios) {
    0 => 'Connected. No other radios heard yet.',
    1 => 'Connected. 1 radio nearby passes messages on.',
    _ => 'Connected. $radios radios nearby pass messages on.',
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
  static const emptyNoChats = 'No chats yet.\nTap the plus button to start one.';
  static const more = 'More';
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
  static const nobodyHeard = 'Nobody heard yet. A person shows here when your radio has heard theirs.';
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
  static String roomLeft(int left) => left == 0 ? 'No room for more.' : 'Room for $left more.';
  static String tooLongBy(int over) => 'Too long by $over.';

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
    if (state == DeliveryState.failed) return 'The radio did not take the message. Check that it is connected.';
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
  static String messagePerson(String name) => 'Message $name';
  static String nobodyNamed(String name) =>
      'Nobody named $name is in the radio\'s list of people. A direct chat can start when the radio has heard theirs.';
  static String severalNamed(int count, String name) =>
      'The radio has heard $count people named $name. Stafett cannot tell which of them wrote this.';

  // The first run: finding the radio.
  static const findRadio = 'Find your radio';
  static const bluetoothWhy =
      'Stafett reaches your radio over Bluetooth, so Android asks next if it may find and connect to radios nearby.';
  static const locationWhy =
      'Old Android versions tie the search for Bluetooth radios to the location permission, so Android asks for it next, but Stafett does not read or keep your position.';
  static const searchForRadios = 'Search for radios';
  static const searchAgain = 'Search again';
  static const searching = 'Searching';
  static const bluetoothRefusedTitle = 'Bluetooth is not allowed';
  static const bluetoothRefused =
      'Stafett may not use Bluetooth, so it cannot look for the radio. Allow it when Android asks again, or plug the radio into the phone with a USB cable.';
  static const bluetoothRefusedForGood =
      'Stafett may not use Bluetooth, and Android no longer asks. Allow "Nearby devices" for Stafett in the phone\'s settings, or plug the radio into the phone with a USB cable.';
  static const askAgain = 'Ask again';
  static const openSettings = 'Open settings';
  static const openBluetoothSettings = 'Open Bluetooth settings';
  static const radiosNearby = 'Radios nearby';
  static const pinWhere =
      'The PIN that Android asks for is on the radio\'s screen. A radio without a screen uses 123456.';
  static const noRadioFound = 'No radio was found. Switch the radio on and hold it close to the phone.';
  static const radioWithoutName = 'Radio without a name';
  static const usbRadio = 'Radio on the USB cable';
  static const usbHint = 'A radio can also be plugged into the phone with a USB cable. It shows here when it is.';
  static const signalStrong = 'Strong signal';
  static const signalGood = 'Good signal';
  static const signalWeak = 'Weak signal';
  static String connectingTo(String radio) => 'Connecting to $radio…';

  // The first run: what went wrong. The link says what happened; these say what to do.
  static const notConnectedTitle = 'Not connected';
  static const doOutOfRange = 'Switch it on and hold it close to the phone.';
  static const doPinAgain = 'The radio shows the PIN on its screen. A radio without a screen uses 123456.';
  static const doBluetoothOn = 'Switch it on to reach the radio.';
  static const doUsbInstead = 'A radio on a USB cable needs no permission.';
  static const doHoldClose = 'Hold the radio close to the phone and search again.';
  static const doRestartRadio = 'Switch the radio off and on, then search again.';
  static const usbFailed = 'The radio on the cable could not be opened.';
  static const doReplug = 'Unplug the cable, plug it in again, and allow Stafett to use the radio when Android asks.';
  static const radioSilent = 'The radio is connected but did not answer.';

  // The first run: notifications.
  static const notificationsTitle = 'Notifications';
  static const notificationsWhy =
      'Android asks next if Stafett may show notifications: one while it stays connected to the radio, and one when a message comes.';
  static const allowNotifications = 'Allow notifications';
  static const notNow = 'Not now';
  static const notificationsOffTitle = 'Notifications are off';
  static const notificationsOff =
      'Stafett works without them, but a new message then shows only when you open the app. They can be allowed later in the phone\'s settings.';
  static const withoutNotifications = 'Continue without notifications';

  // The first run: the radio's name.
  static const nameTitle = 'Name your radio';
  static String nameWhy(String factoryName) => factoryName.isEmpty
      ? 'This is the name other people see when you write. The radio has none yet.'
      : 'This is the name other people see when you write. The radio came with the name $factoryName.';
  static const nameHint = 'Name';
  static const saveName = 'Save the name';
  static String keepName(String name) => 'Keep $name';
  static const keepNoName = 'Keep it without a name';

  // The first run: the radio's settings.
  static const presetTitle = 'Radio settings';
  static String presetWhy(String countryCode) =>
      'This radio is not set the way radios in ${countryName(countryCode)} are, and radios only hear each other on the same settings.';
  static const presetNow = 'This radio';
  static String presetUsual(String countryCode) => 'Usual in ${countryName(countryCode)}';
  static const switchSettings = 'Switch to the usual settings';
  static const keepSettings = 'Keep these settings';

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

  // The first run: how the mesh works, in three steps.
  static const stepsTitle = 'How a message gets there';
  static const stepRadioLead = 'Your radio sends it.';
  static const stepRadio =
      'The phone hands the message to the radio, and the radio sends it. No mobile coverage and no internet is used.';
  static const stepRepeaterLead = 'Repeaters pass it on.';
  static const stepRepeater =
      'A repeater is a radio on a roof, a mast or a hill that sends on what it hears. That is how a message gets further than your own radio reaches.';
  static const stepAnswerLead = 'The other radio answers.';
  static const stepAnswer =
      'Only a message to one person is confirmed. In a group, the repeaters passing it on are the sign that it went out.';
  static const openChats = 'Open the chats';

  // My radio.
  static const myRadio = 'My radio';
  static const changeName = 'Change the name';
  static String modelAndFirmware(String model, String version) => '$model, firmware $version.';
  static const onBluetooth = 'The radio is paired over Bluetooth.';
  static const onUsb = 'The radio is on the USB cable.';
  static const connected = 'Connected.';
  static String repeatersHeard(int repeaters) => switch (repeaters) {
    0 => 'No repeaters heard in the last 30 minutes.',
    1 => '1 repeater heard in the last 30 minutes.',
    _ => '$repeaters repeaters heard in the last 30 minutes.',
  };
  static String settingsNow(String settings) => 'Radio settings: $settings.';
  static String settingsUsual(String countryCode) => 'They are the usual ones in ${countryName(countryCode)}.';
  static const doPairAgain = 'Search for radios to pair it again.';
  static const doAllowAgain = 'Search for radios, and allow it when Android asks.';
  static const restWhenConnected = 'The rest shows here when the radio is connected.';
  static const useAnotherRadio = 'Use another radio';
  static String forgetWhy(String radio) =>
      'Stafett then forgets $radio and looks for radios nearby. Your chats stay on the phone.';
  static const forgetRadio = 'Forget this radio';
  static const keepRadio = 'Keep this radio';

  // My radio: staying connected, and notifications.
  static const stayConnected = 'Stay connected in the background';
  static const switchOn = 'On';
  static const switchOff = 'Off';
  static const stayConnectedOn =
      'Messages come in with the screen off too, and Android shows one notification for it. Switched off, they come in only while Stafett is open. After the phone is restarted, Stafett connects when you open it.';
  static const stayConnectedOff = 'Messages come in only while Stafett is open.';
  static const notificationsRefused =
      'Stafett may not show notifications, so a new message shows only when you open the app. They are allowed in the phone\'s settings.';

  // The notification while Stafett stays connected.
  static String serviceConnectedTo(String radio) => 'Connected to $radio.';
  static const serviceOpenToFix = 'Open Stafett to fix it.';
  static const serviceChannel = 'Connection to the radio';
  static const serviceChannelAbout = 'One silent notification while Stafett stays connected to the radio.';

  // The notifications for messages.
  static const messagesChannel = 'Messages';
  static const messagesChannelAbout = 'New messages, and one notification when the radio has been out of reach for a while.';
  static String newMessages(int count) => '$count new messages';

  // The "radio disconnected" notification: what happened, then what to do.
  static const theRadio = 'The radio';
  static const goneOutOfReach = 'Radio out of reach';
  static String goneOutOfReachDo(String radio, int minutes) =>
      '$radio has been out of reach for $minutes minutes. Switch it on and hold it close to the phone.';
  static const goneBluetoothOff = 'Bluetooth is off';
  static String goneBluetoothOffDo(String radio) => '$radio cannot be reached. Switch Bluetooth on.';
  static const gonePairingLost = 'Pairing was lost';
  static String gonePairingLostDo(String radio) =>
      '$radio cannot be reached. Open Stafett and search for radios to pair it again.';
  static const goneNotAllowed = 'Stafett may not use Bluetooth';
  static String goneNotAllowedDo(String radio) =>
      '$radio cannot be reached. Open Stafett, search for radios, and allow it when Android asks.';

  // My radio: the Advanced part.
  static const advanced = 'Advanced';
  static const show = 'Show';
  static const hide = 'Hide';
  static const region = 'Region';
  static const regionWhat = 'A region keeps your messages among the repeaters of one area.';

  /// The region in use and why, in one or two sentences.
  static String regionInUse(ScopeChoice choice) {
    final region = choice.scope;
    return switch (choice.source) {
      ScopeSource.learned => 'In use: $region, learned from the repeaters nearby.',
      ScopeSource.country => 'In use: $region, the country\'s usual region.',
      ScopeSource.none => 'In use: no region. No repeater nearby has said one.',
      ScopeSource.chosen => region == null ? 'In use: no region, chosen by you.' : 'In use: $region, chosen by you.',
      ScopeSource.radio =>
        region == null
            ? 'The radio decides. It had no region when Stafett last asked it.'
            : 'The radio decides. It had $region when Stafett last asked it.',
    };
  }

  static const chosen = 'Chosen';
  static const regionAutomatic = 'Decide for me';
  static const regionAutomaticWhat =
      'Stafett uses the region the repeaters nearby say, or the country\'s usual one when they say none.';
  static const regionNamed = 'A region you name';
  static const regionNamedWhat = 'Every message goes out with the region you type here.';
  static const regionNameHint = 'Region name';
  static const useRegion = 'Use this region';
  static const regionNameForm = 'A region name has letters a to z, digits and single hyphens, at most 30.';
  static const regionNameBad =
      'That is not a region name. Use letters a to z, digits and single hyphens, at most 30.';
  static const regionNone = 'No region';
  static const regionNoneWhat =
      'Messages go out without a region, and repeaters that ask for one do not pass them on.';
  static const regionRadio = 'Let the radio decide';
  static const regionRadioWhat =
      'The radio picks the region by itself, also while Stafett is closed, and Stafett sets none.';
  static const regionRadioCannot = 'This radio\'s firmware cannot pick a region by itself.';
  static const publicKey = 'Public key';
  static const copyKey = 'Copy the key';
  static const keyCopied = 'Copied.';
  static const contacts = 'Contacts';
  static String contactsOnRadio(int count, int room) =>
      room > 0 ? 'The radio holds $count of $room contacts.' : 'The radio holds $count contacts.';
  static String contactsTidy(int percent) =>
      'When the list is $percent % full, Stafett removes the oldest ones you never wrote with, repeaters first.';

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
