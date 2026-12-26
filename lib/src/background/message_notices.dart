import 'dart:async';

import '../app/alarm.dart';
import '../app/app_state.dart';
import '../store/chat_store.dart';
import '../ui/strings.dart';
import 'notifier.dart';

/// Whether a message that just came gets a notification.
///
/// - Never for the conversation that is on the screen: it is read there.
/// - Never for a conversation the owner has muted. Its messages still come in and are counted.
/// - A direct message always.
/// - A channel message only when the owner has opened that channel's chat at least once. Writing
///   in a channel is done from its chat, so a channel written in is an opened one. A channel the
///   radio came with and nobody looked at stays silent: its messages wait in the list.
/// - An alarm ([isAlarm]) always, also in a group that is muted or was never opened: it is the
///   one message that must not wait in a list. Only the chat on the screen shows it without one.
///   The all-clear ([isAllClear]) too: whoever got the alarm must hear that it is over.
bool notifiesFor({required bool channel, required bool opened, required bool onScreen, required bool muted, bool alarm = false}) =>
    !onScreen && (alarm || (!muted && (!channel || opened)));

/// Whether a notification only changes its words. The phone makes its sound for a conversation's
/// first message, and again for one that comes [MessageNotices.soundGap] or more after the last
/// sound: a queue of messages read from the radio in one go sounds once.
bool staysQuiet({required DateTime? lastSound, required DateTime now}) =>
    lastSound != null && now.difference(lastSound) < MessageNotices.soundGap;

/// The opened mark of a conversation, among the store's settings.
extension OpenedChats on ChatStore {
  /// The chat of [id] was on the screen at least once.
  Future<bool> chatOpened(ConversationId id) async => await setting('chat.opened.$id') != null;

  Future<void> markChatOpened(ConversationId id) => putSetting('chat.opened.$id', '1');

  /// "Delete chat": the conversation and its messages go from this phone, and so does its opened
  /// mark. A group that a later message brings back is then as one nobody has looked at: it is in
  /// the list, and it stays silent until its chat is opened again. False when there was none.
  Future<bool> deleteChat(ConversationId id) async {
    final deleted = await deleteConversation(id);
    if (deleted) await putSetting('chat.opened.$id', null);
    return deleted;
  }
}

/// One notification per conversation with messages the person has not seen.
///
/// The rules:
/// - a stored incoming message is notified when [notifiesFor] says so. The notification's title is
///   who wrote it: the conversation's name, and in a channel the sender's name and the channel's
///   ("Name in Group"). Its text is the newest message; from the second on it says how many came;
/// - a conversation that comes on the screen loses its notification and its count, also one left
///   in the phone's list by an earlier run of the app;
/// - an alarm has a notification and a count of its own in its conversation, in plain words: the
///   "hello" that comes after it, or another person's all-clear, never takes its place;
/// - a message the store dropped as a duplicate never gets here: [AppState.arrivals] has none;
/// - a message whose conversation is muted, or is no longer kept, is not notified.
class MessageNotices {
  MessageNotices(this.app, this.notifier, {DateTime Function() now = DateTime.now}) : _now = now {
    _subscriptions = [
      app.arrivals.listen((arrival) => _work = _work.then((_) => _arrived(arrival))),
      app.attention.changes.listen(_seen),
    ];
  }

  static const Duration soundGap = Duration(seconds: 10);

  final AppState app;
  final Notifier notifier;
  final DateTime Function() _now;
  late final List<StreamSubscription<Object?>> _subscriptions;
  final Map<ConversationId, int> _counts = {};
  final Map<ConversationId, int> _alarms = {};
  final Map<ConversationId, DateTime> _sounded = {};
  Future<void> _work = Future<void>.value();

  /// Ends when every message that has come so far was looked at.
  Future<void> get settled => _work;

  Future<void> _arrived(Arrival arrival) async {
    final id = arrival.conversation;
    final opened = id.isChannel && await app.store.chatOpened(id);
    // A chat that was deleted in the instant after its message came has nothing to open: silent.
    final muted = (await app.store.conversation(id))?.muted ?? true;
    final alarm = id.isChannel && isAlarm(group: arrival.title, text: arrival.text);
    final clear = !alarm && id.isChannel && isAllClear(group: arrival.title, text: arrival.text);
    if (!notifiesFor(channel: id.isChannel, opened: opened, onScreen: app.attention.onScreen == id, muted: muted, alarm: alarm || clear)) return;
    final counts = alarm ? _alarms : _counts;
    final count = (counts[id] ?? 0) + 1;
    counts[id] = count;
    final now = _now();
    // An alarm sounds every time: two people in trouble within ten seconds are two alarms.
    final quiet = !alarm && staysQuiet(lastSound: _sounded[id], now: now);
    if (!quiet && !alarm) _sounded[id] = now;
    final sender = arrival.senderName;
    await notifier.showMessage(
      MessageNotice(
        conversation: id,
        title: alarm
            ? (sender == null ? strings.alarmTitle : strings.alarmFrom(sender))
            : clear
            ? (sender == null ? strings.allClearTitle : strings.allClearFrom(sender))
            : (sender == null ? arrival.title : strings.senderInGroup(sender, arrival.title)),
        text: alarm ? _alarmWords(arrival.text) : clear ? _allClearWords(arrival.text) : arrival.text,
        count: count,
        countWords: count < 2 ? null : alarm ? strings.newAlarms(count) : strings.newMessages(count),
        quiet: quiet,
        alarm: alarm,
      ),
    );
  }

  /// An alarm in plain words. Whatever more its writer put in it comes first, as it was written.
  static String _alarmWords(String text) {
    final facts = alarmFacts(text);
    final place = facts.place, battery = facts.battery;
    final plain = [
      place == null ? strings.alarmNoPlace : strings.alarmHasPlace,
      if (battery != null) strings.alarmBattery(battery),
    ].join(' ');
    return facts.whole ? plain : '$text\n$plain';
  }

  static String _allClearWords(String text) => alarmFacts(text).whole ? strings.allClearWhat : text;

  void _seen(ConversationId? id) {
    if (id == null) return;
    _counts.remove(id);
    _alarms.remove(id);
    _sounded.remove(id);
    _work = _work.then((_) => notifier.clearMessage(id));
  }

  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }
}
