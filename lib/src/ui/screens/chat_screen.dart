import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../../app/alarm.dart';
import '../../app/android_version.dart';
import '../../app/lou_settings.dart';
import '../../app/message_hops.dart';
import '../../app/name_history.dart';
import '../../app/app_state.dart';
import '../../app/chat.dart';
import '../../radio/contact.dart';
import '../../radio/outbox.dart';
import '../../store/chat_store.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import 'group_code_screen.dart';
import 'group_screen.dart';
import 'map_screen.dart';
import 'person_screen.dart';
import '../widgets/delivery_mark.dart';
import '../widgets/sender_picture.dart';
import '../widgets/fold.dart';
import '../widgets/label_row.dart';
import '../widgets/mute_sheet.dart';
import '../widgets/name_clash_mark.dart';
import '../widgets/sheet.dart';

/// One conversation, a channel's or a person's: its messages with the oldest at the top, opened at
/// the newest, and one field to write in.
///
/// Every message is a bubble with its time inside: your own at the right, with the ticks that say
/// how far it got; what others wrote at the left, in a channel under the sender's name and beside
/// the sender's picture. Messages one person wrote within [ChatScreen.together] of each other stand
/// close together as one run. A message that did not get through has its mark in the bubble like
/// any other, and one short line under it: the two or three words, and "Send again", which sends a
/// new message with the same text. A tap on the mark or on the words shows what may be the reason.
///
/// A tap on a bubble does nothing, as in chat apps. A long press on any message offers its text to
/// copy and "How this message travelled". In a channel, a long press on somebody's message, or a tap
/// on their picture, also offers a direct chat with the sender, when the radio knows exactly one
/// person by that name; when it knows nobody by it but one person by a close name, it asks "Did you
/// mean" that person and offers a chat with them.
///
/// A tap on the top bar's name and picture opens the person's page ([PersonScreen]) in a direct
/// chat, and the group's page ([GroupScreen]) in a group, where its region, notes, notifications,
/// invitation and "Archive" are.
///
/// The three dots in the top bar hold what every chat app has there and what is possible here:
/// "Mute", which asks for how long ([askMute]), or "Unmute"; and "Delete chat", which asks once, in
/// a sentence that says what goes and what stays, and then takes the chat off this phone only.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.app, required this.id, required this.title, this.now = DateTime.now});

  /// How many messages are read at first, and how many more each time the top is reached.
  static const int page = 100;

  /// How far the text in the top bar grows with the phone's text size.
  static const double mostBarTextScale = 1.3;

  /// Messages of one sender that came at most this long after each other are one run.
  static const Duration together = Duration(minutes: 5);

  final AppState app;
  final ConversationId id;

  /// The title until the store has answered.
  final String title;
  final DateTime Function() now;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final Chat _chat = Chat(widget.app, widget.id);
  late final StreamSubscription<void> _changes;
  late final StreamSubscription<AppStatus> _statuses;

  /// A new advert changes when a person was last heard; the minutes in the top bar move on.
  late final StreamSubscription<void> _contacts;
  late final StreamSubscription<void> _groups;
  Timer? _minute;
  final TextEditingController _text = TextEditingController();
  final ScrollController _scroll = ScrollController();
  List<StoredMessage> _messages = const [];

  /// Whether the store has answered once: only then can an empty chat say so.
  bool _loaded = false;
  String? _title;
  bool _muted = false;
  int _limit = ChatScreen.page;
  int _asked = 0;

  /// Why the last message was not sent. Null when it was, and before any.
  SendRefusal? _refusal;

  /// The messages whose reason is open: a tap on a failed message's mark or words opens and closes it.
  final Set<int> _explained = {};

  @override
  void initState() {
    super.initState();
    _changes = widget.app.store.changes.listen((_) => _load());
    _statuses = widget.app.statuses.listen((_) {
      if (!mounted) return;
      // The radio is back: what was said about it is no longer true.
      setState(() {
        if (_refusal == SendRefusal.noRadio && widget.app.session.isStarted) _refusal = null;
      });
    });
    _groups = widget.app.channelsChanged.listen((_) {
      // The groups are read: what was said about waiting for them is no longer true.
      if (mounted && _refusal == SendRefusal.channelsUnread) setState(() => _refusal = null);
    });
    _contacts = widget.app.contactsChanged.listen((_) {
      if (mounted) setState(() {});
    });
    if (!widget.id.isChannel) {
      _minute = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) setState(() {});
      });
    }
    _scroll.addListener(_nearTop);
    _chat.open();
    _load();
  }

  /// Another screen over this one, or the way back to it: the chat is told.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _chat.cover(!(ModalRoute.isCurrentOf(context) ?? true));
  }

  @override
  void dispose() {
    _chat.close();
    _changes.cancel();
    _statuses.cancel();
    _contacts.cancel();
    _groups.cancel();
    _minute?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Reads the title and the messages. An answer that a later reading has overtaken is dropped.
  Future<void> _load() async {
    final asked = ++_asked;
    final kept = await widget.app.store.conversation(widget.id);
    final messages = await widget.app.store.messages(widget.id, limit: _limit);
    if (!mounted || asked != _asked) return;
    setState(() {
      _title = kept?.title;
      _muted = kept?.muted ?? false;
      _messages = messages;
      _loaded = true;
    });
  }

  /// When Stafett last heard from the person of a direct chat ([Chat.lastHeard]). Null in a group.
  DateTime? _lastHeard(DateTime now) => widget.id.isChannel ? null : Chat.lastHeard(_messages, _chat.person, now);

  /// The list is turned over, so "after" is up, toward the older messages.
  void _nearTop() {
    if (_scroll.position.extentAfter > 200 || _messages.length < _limit) return;
    _limit += ChatScreen.page;
    _load();
  }

  void _send() {
    final why = _chat.send(_text.text);
    setState(() {
      _refusal = why;
      if (why == null) _text.clear();
    });
  }

  void _sendAgain(StoredMessage old) {
    final why = _chat.sendAgain(old);
    setState(() => _refusal = why);
  }

  /// The app's one sheet ([showSheet]).
  Future<T?> _sheet<T>(WidgetBuilder builder, {bool tall = false}) => showSheet<T>(context, builder, tall: tall);

  /// "Delete chat" ([askDeleteChat]), then the chat goes and its screen closes.
  Future<void> _askDelete() async {
    final yes = await askDeleteChat(context, group: widget.id.isChannel);
    if (!yes || !mounted) return;
    final navigator = Navigator.of(context);
    await _chat.delete();
    if (mounted) navigator.pop();
  }

  /// One sentence over the chat, with one button that closes it.
  void _say(String words) {
    final colors = StafettColors.of(context);
    _sheet<void>(
      (sheet) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(words, key: const Key('said'), style: StafettType.body.copyWith(color: colors.ink)),
            const SizedBox(height: Space.s),
            TextButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(strings.understood)),
          ],
        ),
      ),
    );
  }

  /// The lou radio's settings when it can block senders; null on a stock radio.
  LouSettings? get _blocker {
    final lou = widget.app.louSettings;
    return lou != null && lou.canBlock ? lou : null;
  }

  /// The key this direct chat is with: all of it, or the six bytes of somebody unknown.
  List<int> get _chatKey {
    final hex = widget.id.value.substring(2);
    return [for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
  }

  /// Blocks, or unblocks when [entry] is the block in force. A full list and a refusal are said.
  Future<void> _block(LouSettings lou, LouBlocked? entry, Future<void> Function() block) async {
    if (entry == null && lou.blockedFull) return _say(strings.blockFull);
    try {
      await (entry == null ? block() : lou.unblock(entry));
    } on LouRefused {
      if (mounted) _say(strings.blockRefused);
    }
    if (mounted) setState(() {});
  }

  /// What a long press on any message offers, as in every chat app: its text to copy, and beside it
  /// how it travelled. On somebody's message in a group the sheet is the one about its writer, with
  /// both among its answers.
  void _hold(StoredMessage message) {
    final name = message.senderName;
    if (widget.id.isChannel && !message.outgoing && name != null) return _person(name, message: message);
    _sheet<void>(
      (sheet) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _copyButton(sheet, message.text),
            const SizedBox(height: Space.xs),
            _wayButton(sheet, message),
            const SizedBox(height: Space.xs),
            TextButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(strings.cancel)),
          ],
        ),
      ),
    );
  }

  /// "Copy the text": the message's text goes to the phone's clipboard, and the sheet closes. Android
  /// 13 and newer show their own note of what was copied; on older phones, which show nothing,
  /// Stafett says "Copied." in a short note at the bottom.
  Widget _copyButton(BuildContext sheet, String text) => OutlinedButton(
    key: const Key('copy-text'),
    onPressed: () async {
      Navigator.of(sheet).pop();
      final messenger = ScaffoldMessenger.of(context);
      await Clipboard.setData(ClipboardData(text: text));
      if (!appSaysCopied(await androidVersion())) return;
      // Short, flat and floating, as the phone's own note on newer Android is.
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.textCopied, key: const Key('copied')),
          behavior: SnackBarBehavior.floating,
          elevation: 0,
          duration: const Duration(seconds: 2),
        ),
      );
    },
    child: Text(strings.copyText),
  );

  /// "How this message travelled": the sheet closes and the one about the message's way opens.
  Widget _wayButton(BuildContext sheet, StoredMessage message) => OutlinedButton(
    key: const Key('way-open'),
    onPressed: () {
      Navigator.of(sheet).pop();
      _way(message);
    },
    child: Text(strings.wayTitle),
  );

  /// What a long press on a channel message of [name], or a tap on its sender's picture, offers: a direct chat when the radio knows
  /// one person by that name, else a sentence that says why not. From a long press, [message] is the
  /// one pressed: its text is offered to copy, and how it travelled.
  void _person(String name, {StoredMessage? message}) {
    final found = _chat.peopleNamed(name);
    // With nobody by the name, one person whose name is close is offered, never picked.
    final close = found.isEmpty ? _chat.personCloseTo(name) : null;
    final colors = StafettColors.of(context);
    _sheet<void>(
      (sheet) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Who the sheet is about: the picture and the name, as in the chat behind it.
            Row(
              children: [
                SenderPicture(name: name, size: Shape.pictureLarge),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Text(
                    name,
                    key: const Key('sheet-name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: StafettType.bodyBold.copyWith(color: colors.ink),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.m),
            if (found.length == 1)
              FilledButton(
                onPressed: () {
                  Navigator.of(sheet).pop();
                  _openDirect(found.single);
                },
                child: Text(strings.messagePerson(name), maxLines: 1, overflow: TextOverflow.ellipsis),
              )
            else if (close != null) ...[
              Text(strings.didYouMean(close.name), key: const Key('did-you-mean'), style: StafettType.body.copyWith(color: colors.ink)),
              const SizedBox(height: Space.s),
              FilledButton(
                key: const Key('message-close'),
                onPressed: () {
                  Navigator.of(sheet).pop();
                  _openDirect(close);
                },
                child: Text(strings.messagePerson(close.name), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ] else
              Text(
                found.isEmpty ? strings.nobodyNamed(name) : strings.severalNamed(found.length, name),
                style: StafettType.body.copyWith(color: colors.ink),
              ),
            if (message != null) ...[
              const SizedBox(height: Space.xs),
              _copyButton(sheet, message.text),
              const SizedBox(height: Space.xs),
              _wayButton(sheet, message),
            ],
            if (_blocker case final lou?) ...[
              const SizedBox(height: Space.xs),
              OutlinedButton(
                key: const Key('block-name'),
                onPressed: () {
                  Navigator.of(sheet).pop();
                  _block(lou, lou.blockOfName(name), () => lou.blockName(name));
                },
                child: Text(
                  lou.blockOfName(name) == null ? strings.blockInGroups(name) : strings.unblockNamed(name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (lou.blockOfName(name) == null) ...[
                const SizedBox(height: Space.xs),
                Text(strings.blockInGroupsWhat, style: StafettType.meta.copyWith(color: colors.inkMuted)),
              ],
            ],
            const SizedBox(height: Space.xs),
            TextButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(strings.cancel)),
          ],
        ),
      ),
    );
  }

  /// What "How this message travelled" in a message's long-press sheet opens: how it travelled, in
  /// one to three plain sentences.
  void _way(StoredMessage message) {
    final colors = StafettColors.of(context);
    final lines = wayWords(message, channel: widget.id.isChannel, contact: _chat.person);
    final path = message.hops;
    final steps = message.outgoing || path == null || path.isEmpty
        ? const <WayHop>[]
        : hopsOf(path, message.bytesPerHop, widget.app.known);
    final from = widget.id.isChannel ? message.senderName : widget.title;
    final incoming = !message.outgoing;
    // The positions under "Advanced" open the way on a map when at least one relay is on it. The
    // way runs from the sender, where their advert says they are (in a group the one person by that
    // name), to the phone, where Android already knows it is: never asked for, never sent.
    final tiles = widget.app.mapTiles;
    final onMap = wayOnMap(steps);
    final senderName = message.senderName;
    final named = widget.id.isChannel && senderName != null ? _chat.peopleNamed(senderName) : const <Contact>[];
    final sender = widget.id.isChannel ? (named.length == 1 ? named.single : null) : _chat.person;
    final VoidCallback? openMap = tiles == null || onMap.radios.isEmpty
        ? null
        : () async {
            final phone = await widget.app.phonePosition();
            if (!mounted) return;
            final way = wayMapOf(steps, sender: placeOfContact(sender), phone: phone);
            await Navigator.of(context).push(
              MapScreen.route(
                tiles,
                strings.wayTitle,
                [for (final (_, latitude, longitude) in way.stops) LatLng(latitude, longitude)],
                line: true,
                leftOut: way.leftOut,
                stops: [for (final (stop, _, _) in way.stops) stop],
                senderLeftOut: way.senderLeftOut ? from ?? strings.wayMapSender : null,
                phoneLeftOut: way.phoneLeftOut,
              ),
            );
          };
    final now = widget.now();
    final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    final meta = StafettType.meta.copyWith(color: colors.inkMuted);
    // The radios' codes and positions, and the numbers the radio heard it at, are under "Advanced",
    // closed each time the sheet opens.
    var advanced = false;
    _sheet<void>(
      (sheet) => StatefulBuilder(builder: (sheet, setSheet) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(strings.wayTitle, key: const Key('way-title'), style: StafettType.bodyBold.copyWith(color: colors.ink)),
            ),
            for (final (i, line) in lines.indexed) ...[
              const SizedBox(height: Space.s),
              Text(line, key: Key('way-$i'), style: StafettType.body.copyWith(color: colors.ink)),
            ],
            // How strongly the radio heard one that came in, and when it was sent and came.
            if (incoming) ...[
              const SizedBox(height: Space.s),
              Text(signalWords(message.snr, spreadingFactor: widget.app.session.selfInfo?.spreadingFactor), key: const Key('way-signal'), style: StafettType.body.copyWith(color: colors.ink)),
              const SizedBox(height: Space.s),
              Text(
                // A clock that was never set counts from 1970: that is no time either.
                message.senderTime < clockSetSince
                    ? strings.waySentUnknown
                    : strings.waySent(wayTime(DateTime.fromMillisecondsSinceEpoch(message.senderTime * 1000), now, use24Hour: use24Hour)),
                key: const Key('way-sent'),
                style: meta,
              ),
              Text(strings.wayArrived(wayTime(message.localTime.toLocal(), now, use24Hour: use24Hour)), key: const Key('way-arrived'), style: meta),
            ],
            // The radios it passed, one under the other by name, when the radio reported them. A
            // long way scrolls inside the sheet.
            if (steps.isNotEmpty || incoming) ...[
              const SizedBox(height: Space.m),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (steps.isNotEmpty) _WaySteps(from: from, steps: steps),
                      Fold(
                        open: advanced,
                        inset: 0,
                        tapKey: const Key('way-advanced'),
                        onTap: () => setSheet(() => advanced = !advanced),
                      ),
                      if (advanced && incoming) ...[
                        const SizedBox(height: Space.s),
                        Text(rawSignal(message), key: const Key('way-signal-raw'), style: meta),
                      ],
                      if (advanced && steps.isNotEmpty) _WayCodes(steps: steps, onMap: openMap),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: Space.s),
            TextButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(strings.wayClose)),
          ],
        ),
      )),
      // "Advanced" open holds a line or two for each radio: the sheet may grow for them.
      tall: true,
    );
  }

  /// The person's page ([PersonScreen]); from a direct chat's top bar, its "Message" with the name comes back here.
  void _openPage(Contact person, {bool fromChat = false}) =>
      Navigator.of(context).push(PersonScreen.route(widget.app, person, fromChat: fromChat, now: widget.now));

  Future<void> _openDirect(Contact person) async {
    final id = ConversationId.contact(person);
    await widget.app.store.keepConversation(id, title: person.name);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(app: widget.app, id: id, title: person.name, now: widget.now),
      ),
    );
  }

  /// The group's page ([GroupScreen]). What it asks of the chat when it closes, the chat does: an
  /// archived chat or a deleted one closes, and the list is shown.
  Future<void> _openGroup(String title) async {
    final navigator = Navigator.of(context);
    final channel = _chat.channel;
    final left = await navigator.push(
      GroupScreen.route(widget.app, widget.id, name: channel?.name ?? title, invitation: channel?.invitation, now: widget.now),
    );
    if (left == null || !mounted) return;
    if (left == GroupLeft.deleted) {
      await _chat.delete();
    } else {
      await _chat.close();
      await widget.app.store.setArchived(widget.id, archived: true);
    }
    if (mounted) navigator.pop();
  }

  /// The top bar's name and picture: a tap on them opens the group's page in a group, and the
  /// person's page in a direct chat with a person the radio knows.
  Widget _toPage(String title, Widget child) {
    if (widget.id.isChannel) {
      return Semantics(
        button: true,
        label: strings.personAbout(title),
        child: InkWell(key: const Key('bar-group'), onTap: () => _openGroup(title), child: child),
      );
    }
    final person = _chat.person;
    if (person == null) return child;
    return Semantics(
      button: true,
      label: strings.personAbout(title),
      child: InkWell(key: const Key('bar-person'), onTap: () => _openPage(person, fromChat: true), child: child),
    );
  }

  /// Whether [next] goes on the run that [message] is in: the same writer, the same day, and soon
  /// after.
  bool _sameRun(StoredMessage message, StoredMessage next) {
    final at = message.localTime.toLocal(), then = next.localTime.toLocal();
    return message.outgoing == next.outgoing &&
        message.senderName == next.senderName &&
        at.year == then.year &&
        at.month == then.month &&
        at.day == then.day &&
        then.difference(at).abs() <= ChatScreen.together;
  }

  /// The radio that is away and that this person's next answer goes to: the one their last message came to, or that
  /// the last one to them went through. Null in a group, which every radio hears. Looked at with every status: that
  /// tells how many of the radios are here.
  String? get _waitsFor {
    if (widget.id.isChannel) return null;
    final last = _messages.where((message) => message.state != DeliveryState.failed).lastOrNull;
    return last == null ? null : widget.app.awayRadioOf(last);
  }

  /// The radio to name under message [at]: once for those of a run that went the same way, and never under one
  /// that was not sent.
  String? _sentFrom(int at) {
    final message = _messages[at];
    if (message.sentFrom == null || message.state == DeliveryState.failed) return null;
    for (var i = at + 1; i < _messages.length && _sameRun(_messages[i - 1], _messages[i]); i++) {
      if (_messages[i].state == DeliveryState.failed) continue;
      return _messages[i].sentFrom == message.sentFrom ? null : message.sentFrom;
    }
    return message.sentFrom;
  }

  /// The messages with a label for each new day, the newest first: the order the turned list wants.
  List<Widget> _rows(BuildContext context) {
    final now = widget.now();
    final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    final rows = <Widget>[];
    // Whose page a long press on a sender's name or picture opens: the one person by that name.
    final pages = <String, Contact?>{};
    Contact? pageOf(String name) => pages.putIfAbsent(name, () {
      final found = _chat.peopleNamed(name);
      return found.length == 1 ? found.single : null;
    });
    DateTime? day;
    for (var i = 0; i < _messages.length; i++) {
      final message = _messages[i];
      final at = message.localTime.toLocal();
      if (day == null || at.year != day.year || at.month != day.month || at.day != day.day) {
        day = at;
        rows.add(_Day(strings.chatDay(at, now)));
      }
      final time = strings.clock(at, use24Hour: use24Hour);
      final name = message.senderName;
      final first = i == 0 || !_sameRun(_messages[i - 1], message);
      final last = i == _messages.length - 1 || !_sameRun(message, _messages[i + 1]);
      rows.add(
        message.outgoing
            ? _Own(
                message,
                time: time,
                first: first,
                last: last,
                sentFrom: _sentFrom(i),
                channel: widget.id.isChannel,
                explained: _explained.contains(message.id),
                onExplain: () => setState(() {
                  if (!_explained.remove(message.id)) _explained.add(message.id);
                }),
                onSendAgain: () => _sendAgain(message),
                onHold: () => _hold(message),
              )
            : _Theirs(
                message,
                time: time,
                first: first,
                last: last,
                channel: widget.id.isChannel,
                onPerson: widget.id.isChannel && name != null ? () => _person(name) : null,
                onPage: switch (widget.id.isChannel && name != null ? pageOf(name) : null) {
                  final person? => () => _openPage(person),
                  null => null,
                },
                onHold: () => _hold(message),
                onAlarmMap: _alarmMap(message),
              ),
      );
    }
    return rows.reversed.toList();
  }

  /// Where an alarm says its sender is, on a map. Null for any other message, for an alarm that
  /// says no place, and where the app has no map.
  VoidCallback? _alarmMap(StoredMessage message) {
    final tiles = widget.app.mapTiles;
    if (tiles == null || !widget.id.isChannel || !isAlarm(group: _title ?? widget.title, text: message.text)) return null;
    final place = alarmFacts(message.text).place;
    if (place == null) return null;
    final name = message.senderName;
    return () => Navigator.of(context).push(
      MapScreen.route(tiles, name == null ? strings.alarmTitle : strings.alarmFrom(name), [LatLng(place.$1, place.$2)]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final rows = _messages.isEmpty ? const <Widget>[] : _rows(context);
    final title = _title ?? widget.title;
    final now = widget.now();
    final heard = _lastHeard(now);
    final person = widget.id.isChannel ? null : _chat.person;
    final clash = person != null && namesakes(person, widget.app.knownPeople).isNotEmpty;
    // Under the name: "Group" for a group, when a person was last heard for a direct chat.
    final second = widget.id.isChannel
        ? strings.group
        : heard == null
        ? null
        : strings.lastHeard(heard.toLocal(), now, use24Hour: MediaQuery.alwaysUse24HourFormatOf(context));
    // The bar's text grows with the phone's text size up to a point, and the bar grows to hold the
    // name's line and a second line.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: ChatScreen.mostBarTextScale);
    final lines = scaler.scale(26) + (second != null ? scaler.scale(20) : 0);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: math.max(kToolbarHeight, lines + Space.s),
        titleSpacing: 0,
        title: MediaQuery.withClampedTextScaling(
          maxScaleFactor: ChatScreen.mostBarTextScale,
          child: _toPage(title, Row(
            children: [
              SenderPicture(name: title, size: Shape.pictureLarge, channel: widget.id.isChannel),
              const SizedBox(width: Space.s),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: StafettType.bodyBold.copyWith(color: colors.ink),
                          ),
                        ),
                        if (clash) ...[const SizedBox(width: Space.s), const NameClashMark()],
                        if (_muted) ...[const SizedBox(width: Space.s), const MutedMark()],
                      ],
                    ),
                    if (second != null)
                      Text(
                        second,
                        key: const Key('bar-second'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: StafettType.meta.copyWith(color: colors.inkMuted),
                      ),
                  ],
                ),
              ),
            ],
          )),
        ),
        actions: [
          PopupMenuButton<VoidCallback>(
            key: const Key('chat-menu'),
            tooltip: strings.more,
            icon: const Icon(Icons.more_vert),
            popUpAnimationStyle: AnimationStyle.noAnimation,
            position: PopupMenuPosition.under,
            menuPadding: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            onSelected: (act) => act(),
            itemBuilder: (_) => [
              PopupMenuItem<VoidCallback>(
                value: _muted ? () => _chat.setMuted(false) : () => askMute(context, store: widget.app.store, id: widget.id, now: widget.now),
                height: Shape.touch, padding: Shape.menuEntry,
                child: Text(_muted ? strings.unmute : strings.mute),
              ),
              // A private group can be handed on: its code is shown plainly, as MeshCore's app does.
              if (_chat.channel?.invitation case final invitation?)
                PopupMenuItem<VoidCallback>(
                  key: const Key('show-group-code'),
                  value: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => GroupCodeScreen(group: invitation)),
                  ),
                  height: Shape.touch, padding: Shape.menuEntry,
                  child: Text(strings.groupCodeShow),
                ),
              // A person is blocked by their key, on a radio that can: the radio drops their messages.
              if (_blocker case final lou? when !widget.id.isChannel)
                PopupMenuItem<VoidCallback>(
                  key: const Key('block-person'),
                  value: () => _block(lou, lou.blockOfKey(_chatKey), () => lou.blockKey(LouSettings.keyHex(_chatKey))),
                  height: Shape.touch, padding: Shape.menuEntry,
                  child: Text(
                    lou.blockOfKey(_chatKey) == null ? strings.blockPerson(widget.title) : strings.unblockNamed(widget.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              PopupMenuItem<VoidCallback>(value: _askDelete, height: Shape.touch, padding: Shape.menuEntry, child: Text(strings.deleteChat)),
            ],
          ),
          const SizedBox(width: Space.xs),
        ],
        // Messages scroll under the bar: the hairline keeps a bubble from reading as part of it.
        shape: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline)),
      ),
      body: Column(
        children: [
          Expanded(
            // A chat with nothing in it yet says so, as chat apps do, instead of a blank page.
            child: _loaded && rows.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Space.m),
                      child: Text(
                        strings.noMessagesYet,
                        key: const Key('no-messages'),
                        textAlign: TextAlign.center,
                        style: StafettType.body.copyWith(color: colors.inkMuted),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.symmetric(vertical: Space.s),
                    itemCount: rows.length,
                    itemBuilder: (context, i) => rows[i],
                  ),
          ),
          if (_waitsFor case final radio?)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, 0),
              child: Text(
                strings.repliesWaitFor(radio.isEmpty ? strings.settingsRadio : radio),
                key: const Key('replies-wait'),
                textAlign: TextAlign.center,
                style: StafettType.meta.copyWith(color: colors.inkMuted),
              ),
            ),
          _Input(
            controller: _text,
            left: _chat.remainingNearLimit(_text.text),
            refusal: _refusal,
            connected: widget.app.session.isStarted,
            onChanged: () => setState(() {}),
            onSend: !widget.app.session.isStarted || _text.text.trim().isEmpty || _chat.remaining(_text.text) < 0 ? null : _send,
          ),
        ],
      ),
    );
  }
}

/// The mark of a muted chat, beside its name: a bell struck through, in the quiet tone. A screen
/// reader says "Muted".
class MutedMark extends StatelessWidget {
  const MutedMark({super.key});

  @override
  Widget build(BuildContext context) {
    return Icon(
      Icons.notifications_off_outlined,
      size: MediaQuery.textScalerOf(context).scale(16),
      color: StafettColors.of(context).inkMuted,
      semanticLabel: strings.muted,
    );
  }
}

/// The day the messages under it came: a small label in the middle.
class _Day extends StatelessWidget {
  const _Day(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xs),
          decoration: BoxDecoration(color: colors.bubbleTheirs, borderRadius: BorderRadius.circular(Space.s)),
          child: Semantics(
            header: true,
            child: Text(words, style: StafettType.meta.copyWith(color: colors.inkMuted)),
          ),
        ),
      ),
    );
  }
}

/// The space over a message: little inside a run, more where another run starts.
double _over(bool first) => first ? Space.m : Space.xs;

/// A bubble: the text, and the time at the lower right, on the last line where there is room.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.own, required this.tail, required this.meta});

  final String text;
  final bool own;

  /// The last bubble of a run has one small corner, at the bottom on its writer's side.
  final bool tail;

  /// The time, and for your own message the ticks.
  final Widget meta;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    const round = Radius.circular(Shape.bubble);
    final small = tail ? const Radius.circular(Shape.bubbleTail) : round;
    return Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
      decoration: BoxDecoration(
        color: own ? colors.bubbleOwn : colors.bubbleTheirs,
        borderRadius: BorderRadius.only(
          topLeft: round,
          topRight: round,
          bottomLeft: own ? round : small,
          bottomRight: own ? small : round,
        ),
      ),
      child: _TextAndMeta(
        children: [
          Text(text, style: StafettType.body.copyWith(color: own ? colors.onBubbleOwn : colors.ink)),
          meta,
        ],
      ),
    );
  }
}

/// Lays out a message's text and, after it, its time: on the text's last line when that line has
/// room left, else on a line of its own. Either way the time ends at the right edge.
class _TextAndMeta extends MultiChildRenderObjectWidget {
  const _TextAndMeta({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTextAndMeta();
}

class _TextAndMetaData extends ContainerBoxParentData<RenderBox> {}

class _RenderTextAndMeta extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _TextAndMetaData>, RenderBoxContainerDefaultsMixin<RenderBox, _TextAndMetaData> {
  /// Between the last word and the time.
  static const double gap = Space.m;

  /// How far the time's line stands over the text line's lower edge, so that the two read as one line.
  static const double lift = 3;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _TextAndMetaData) child.parentData = _TextAndMetaData();
  }

  /// Where the last line of [text] ends. Null when that cannot be said, or the line runs from the
  /// right: the time then gets its own line.
  double? _lastLineEnd(RenderBox text) {
    if (text is! RenderParagraph) return null;
    final boxes = text.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: text.text.toPlainText().length));
    if (boxes.isEmpty) return 0;
    final lowest = boxes.reduce((a, b) => b.bottom > a.bottom ? b : a);
    var end = 0.0;
    for (final box in boxes) {
      final middle = (box.top + box.bottom) / 2;
      if (middle < lowest.top || middle > lowest.bottom) continue;
      if (box.direction == TextDirection.rtl) return null;
      end = math.max(end, box.right);
    }
    return end;
  }

  @override
  void performLayout() {
    final text = firstChild!;
    final meta = childAfter(text)!;
    final most = constraints.maxWidth;
    meta.layout(BoxConstraints(maxWidth: most), parentUsesSize: true);
    text.layout(BoxConstraints(maxWidth: most), parentUsesSize: true);
    final end = _lastLineEnd(text);
    final Size mine;
    final double metaTop;
    if (end != null && end + gap + meta.size.width <= most) {
      mine = Size(math.max(text.size.width, end + gap + meta.size.width), math.max(text.size.height, meta.size.height));
      metaTop = mine.height - meta.size.height - (text.size.height > meta.size.height ? lift : 0);
    } else {
      mine = Size(math.max(text.size.width, meta.size.width), text.size.height + meta.size.height);
      metaTop = text.size.height;
    }
    size = constraints.constrain(mine);
    (text.parentData! as _TextAndMetaData).offset = Offset.zero;
    (meta.parentData! as _TextAndMetaData).offset = Offset(size.width - meta.size.width, metaTop);
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// What somebody else wrote: a bubble at the left. In a channel the sender's name stands over the
/// first bubble of a run, in the sender's colour, and the sender's picture beside the last.
class _Theirs extends StatelessWidget {
  const _Theirs(
    this.message, {
    required this.time,
    required this.first,
    required this.last,
    required this.channel,
    required this.onPerson,
    this.onPage,
    required this.onHold,
    this.onAlarmMap,
  });

  /// Opens the place an alarm says on a map. Null for every other message.
  final VoidCallback? onAlarmMap;

  /// The room at the left of a channel's bubbles: the picture and the space on both sides of it.
  static const double pictureRoom = Space.s + Shape.picture + Space.s;

  final StoredMessage message;
  final String time;
  final bool first;
  final bool last;
  final bool channel;

  /// Opens "Message" and the name. Null where there is nobody to offer: a direct chat, or a channel
  /// message that carried no name.
  final VoidCallback? onPerson;

  /// A long press on the sender's name or picture: the person's page. Null unless the radio knows
  /// exactly one person by the name; a long press on the name is then the message's, as elsewhere.
  final VoidCallback? onPage;

  /// A long press: the text to copy, how it travelled, and in a group the writer.
  final VoidCallback onHold;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final name = message.senderName;
    final onPerson = this.onPerson, onPage = this.onPage;
    Widget words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (channel && first && name != null)
          Padding(
            padding: const EdgeInsets.only(left: Space.m, right: Space.m, bottom: Space.xs),
            child: GestureDetector(
              onLongPress: onPage,
              child: Text(
                name,
                maxLines: labelsStacked(context) ? 3 : 1,
                overflow: TextOverflow.ellipsis,
                style: StafettType.metaBold.copyWith(color: senderColor(context, name)),
              ),
            ),
          ),
        _Bubble(
          text: message.text,
          own: false,
          tail: last,
          meta: Text(time, style: StafettType.small.copyWith(color: colors.inkMuted)),
        ),
        if (onAlarmMap != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.xs),
            child: OutlinedButton(key: Key('alarm-map-${message.id}'), onPressed: onAlarmMap, child: Text(strings.alarmOnMap)),
          ),
      ],
    );
    // A tap on the message does nothing, as in chat apps; a long press offers its text, how it
    // travelled, and in a group its writer.
    final tappable = InkWell(
      key: Key('message-${message.id}'),
      onLongPress: onHold,
      borderRadius: BorderRadius.circular(Shape.bubble),
      child: words,
    );
    words = onPerson == null
        ? tappable
        : Semantics(
            customSemanticsActions: {
              CustomSemanticsAction(label: strings.messagePerson(name ?? '')): onPerson,
              CustomSemanticsAction(label: strings.personAbout(name ?? '')): ?onPage,
            },
            child: tappable,
          );
    return Padding(
      padding: EdgeInsets.only(top: _over(first), right: Space.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!channel)
            const SizedBox(width: Space.m)
          else if (last && name != null && onPerson != null)
            // The picture is small; the place to tap is the whole room it stands in.
            InkWell(
              onTap: onPerson,
              onLongPress: onPage,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: pictureRoom,
                height: pictureRoom,
                child: Align(alignment: Alignment.bottomCenter, child: SenderPicture(name: name)),
              ),
            )
          else
            const SizedBox(width: pictureRoom),
          Flexible(child: words),
        ],
      ),
    );
  }
}

/// One of your own messages: a bubble at the right with the time and its mark in it, whatever
/// became of it. One that did not get through also has one short line under the bubble: the mark's
/// two or three words, and "Send again". What may be the reason is a paragraph, so it is not there
/// until the person taps the mark or the words; a screen reader is read it with the words.
class _Own extends StatelessWidget {
  const _Own(
    this.message, {
    required this.time,
    required this.first,
    required this.last,
    required this.sentFrom,
    required this.channel,
    required this.explained,
    required this.onExplain,
    required this.onSendAgain,
    required this.onHold,
  });

  final StoredMessage message;
  final String time;
  final bool first;
  final bool last;

  /// The radio's name to say under the bubble. Null to say nothing.
  final String? sentFrom;
  final bool channel;

  /// Whether the reason is open.
  final bool explained;
  final VoidCallback onExplain;
  final VoidCallback onSendAgain;

  /// A long press: the text to copy, and how it travelled.
  final VoidCallback onHold;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final state = message.state ?? DeliveryState.sent;
    final failed = state == DeliveryState.failed;
    final isProblem = failed || state == DeliveryState.notConfirmed;
    final small = Theme.of(context).textTheme.bodySmall!;
    final words = deliveryWords(state, group: channel);
    final why = strings.problemWords(state, channel: channel, attempts: message.attempts);
    Widget meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(time, style: StafettType.small.copyWith(color: colors.onBubbleOwn)),
        const SizedBox(width: Space.xs),
        // The red disc is the one mark that is not in the bubble's own ink: it has to be seen at a glance.
        DeliveryMark(
          state: state,
          group: channel,
          showWords: false,
          color: failed ? colors.problemOnBubbleOwn : colors.onBubbleOwn,
        ),
      ],
    );
    if (isProblem) {
      // For a screen reader the words under the bubble do this, and carry the reason: the mark stays
      // a part of the message it is read with.
      meta = GestureDetector(
        key: Key('problem-mark-${message.id}'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onExplain,
        child: meta,
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.m, _over(first), Space.m, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          GestureDetector(
            key: Key('message-${message.id}'),
            onLongPress: onHold,
            child: _Bubble(text: message.text, own: true, tail: last, meta: meta),
          ),
          if (sentFrom != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs, right: Space.s),
              child: Text(
                strings.sentFrom(sentFrom!),
                key: Key('sent-from-${message.id}'),
                textAlign: TextAlign.right,
                style: StafettType.meta.copyWith(color: colors.inkMuted),
              ),
            ),
          if (isProblem)
            // One line, or two when the phone's text is large.
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // The words and the reason are one thing to a screen reader, open or not.
                Semantics(
                  container: true,
                  button: true,
                  label: '$words. $why',
                  onTap: onExplain,
                  excludeSemantics: true,
                  child: TextButton(
                    key: Key('problem-${message.id}'),
                    onPressed: onExplain,
                    style: ButtonStyle(
                      // "Not sent" is a fault: bold, in the warning colour. "May not have arrived" is
                      // not one: the quiet tone.
                      foregroundColor: WidgetStatePropertyAll(failed ? colors.warning : colors.inkMuted),
                      textStyle: WidgetStatePropertyAll(small.copyWith(fontWeight: failed ? StafettType.bold : StafettType.regular)),
                    ),
                    child: Text(words),
                  ),
                ),
                TextButton(
                  onPressed: onSendAgain,
                  style: ButtonStyle(
                    // At the size of the words it belongs to, not louder than them.
                    textStyle: WidgetStatePropertyAll(
                      small.copyWith(fontWeight: StafettType.bold, decoration: TextDecoration.underline),
                    ),
                  ),
                  child: Text(strings.sendAgain),
                ),
              ],
            ),
          if (isProblem && explained)
            Container(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
              padding: const EdgeInsets.only(right: Space.s, bottom: Space.xs),
              // In the tone of the words it explains, so that it is not taken for a message: the
              // warning under "Not sent", the quiet tone under "May not have arrived".
              child: ExcludeSemantics(
                child: Text(
                  why,
                  key: const Key('problem-words'),
                  textAlign: TextAlign.right,
                  style: StafettType.meta.copyWith(color: failed ? colors.warning : colors.inkMuted),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The field to write in and the button that sends. Over them, when there is something to say: why
/// the last message was not sent, and how much room is left once it is nearly used up.
class _Input extends StatelessWidget {
  const _Input({
    required this.controller,
    required this.left,
    required this.refusal,
    required this.connected,
    required this.onChanged,
    required this.onSend,
  });

  /// One line of the field: the text's line and the field's own padding over and under it.
  static const double height = 26 + 2 * Space.m;

  final TextEditingController controller;

  /// The bytes left, or null while there is plenty of room. Below 0: too long by that many.
  final int? left;
  final SendRefusal? refusal;

  /// The radio is connected. While it is not, nothing can be sent: the field is switched off and
  /// says why in place of its hint. What was typed stays in it.
  final bool connected;
  final VoidCallback onChanged;

  /// Null while there is nothing to send, or too much.
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final left = this.left;
    // The field is round like a bubble, and stays so while it grows.
    OutlineInputBorder round(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(Shape.field),
      borderSide: BorderSide(color: color, width: width),
    );
    final why = switch (refusal) {
      SendRefusal.noRadio => strings.notSentNoRadio,
      SendRefusal.personGone => strings.notSentPersonGone,
      SendRefusal.radioFull => strings.notSentRadioFull,
      SendRefusal.channelGone => strings.notSentChannelGone,
      SendRefusal.channelsUnread => strings.notSentChannelsUnread,
      SendRefusal.tooLong => strings.notSentTooLong,
      SendRefusal.empty || null => null,
    };
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (why != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The mark of "Not sent": the same shape for the same meaning.
                  const Padding(
                    // In the middle of the first line of the words.
                    padding: EdgeInsets.only(top: (20 - DeliveryMark.height) / 2),
                    child: ExcludeSemantics(child: DeliveryMark.fault()),
                  ),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        why,
                        key: const Key('send-refusal'),
                        style: StafettType.metaBold.copyWith(color: colors.warning),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (left != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.xs),
              child: Text(
                left < 0 ? strings.tooLongBy(-left) : strings.roomLeft(left),
                key: const Key('room-left'),
                textAlign: TextAlign.right,
                style: left < 0
                    ? StafettType.metaBold.copyWith(color: colors.warning)
                    : StafettType.meta.copyWith(color: colors.inkMuted),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('message'),
                  controller: controller,
                  minLines: 1,
                  // As many lines as the longest message takes on a narrow phone, so that all of it is
                  // read before it is sent.
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => onChanged(),
                  enabled: connected,
                  decoration: InputDecoration(
                    hintText: connected ? strings.messageHint : strings.messageNoRadio,
                    border: round(colors.rule, Shape.line),
                    enabledBorder: round(colors.rule, Shape.line),
                    disabledBorder: round(colors.divider, Shape.line),
                    focusedBorder: round(colors.ink, 2),
                  ),
                ),
              ),
              const SizedBox(width: Space.s),
              SizedBox(
                width: height,
                height: height,
                child: FilledButton(
                  onPressed: onSend,
                  style: ButtonStyle(
                    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                    shape: const WidgetStatePropertyAll(CircleBorder()),
                    // With nothing to send it keeps a ring, as the field beside it has one: a pale
                    // disc alone is lost on white paper in sunlight.
                    side: onSend == null
                        ? WidgetStatePropertyAll(BorderSide(color: colors.rule, width: Shape.line))
                        : null,
                  ),
                  // The button's own colours do not reach an icon, so it is given the ink that stands on yellow.
                  child: Icon(
                    Icons.send,
                    size: 24,
                    color: onSend == null ? colors.inkMuted : colors.onAccent,
                    semanticLabel: strings.send,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The way of a message as a line of stops: the sender, each radio that passed it on, this radio.
/// A stop whose few key bytes fit several known radios lists them all; one they fit none of says so.
class _WaySteps extends StatelessWidget {
  const _WaySteps({required this.from, required this.steps});

  final String? from;
  final List<WayHop> steps;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final label = StafettType.meta.copyWith(color: colors.inkMuted);
    final name = StafettType.body.copyWith(color: colors.ink);
    final sender = from;
    Widget stop(
      int i,
      int count,
      String head, {
      List<WayRadio> radios = const [],
      bool unsure = false,
    }) {
      return IntrinsicHeight(
        key: Key('way-step-$i'),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: Space.l,
              child: CustomPaint(
                painter: _StopPainter(
                  colors.inkMuted,
                  first: i == 0,
                  last: i == count - 1,
                  hollow: unsure,
                ),
              ),
            ),
            const SizedBox(width: Space.s),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(head, style: radios.isEmpty ? name : label),
                    for (final radio in radios)
                      Text(radio.name, style: name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    final count = steps.length + 2;
    return Semantics(
      label: strings.wayStepsRead,
      child: Column(
        key: const Key('way-steps'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          stop(
            0,
            count,
            sender == null
                ? strings.waySenderUnnamed
                : strings.waySender(sender),
          ),
          // By name only, as the radio's list calls it: a default name such as "MeshCore-1A2B" is
          // shown as it is. The codes and positions are under "Advanced" ([_WayCodes]).
          for (final (i, hop) in steps.indexed)
            if (hop.isKnown)
              stop(i + 1, count, hop.radios.single.name)
            else if (hop.isUnsure)
              stop(i + 1, count, strings.wayRadioOneOf, radios: hop.radios, unsure: true)
            else
              stop(i + 1, count, strings.wayRadioUnknown, unsure: true),
          stop(count - 1, count, strings.wayYou),
        ],
      ),
    );
  }
}

/// Under "Advanced" in "How this message travelled": each radio the message passed with the bytes
/// of its key the path carried, and where each radio it may be says it is.
class _WayCodes extends StatelessWidget {
  const _WayCodes({required this.steps, this.onMap});

  final List<WayHop> steps;

  /// What a tap on a position does: the way on a map. Null when no relay can be on one.
  final VoidCallback? onMap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final label = StafettType.meta.copyWith(color: colors.inkMuted);
    final name = StafettType.body.copyWith(color: colors.ink);
    return Column(
      key: const Key('way-codes'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, hop) in steps.indexed) ...[
          const SizedBox(height: Space.s),
          Text.rich(
            TextSpan(
              text: hop.isUnsure ? '${strings.wayRadio(i + 1)}: ${strings.wayRadioOneOf}' : strings.wayRadio(i + 1),
              children: [TextSpan(text: '  ${hop.id}', style: label.copyWith(fontFamily: StafettType.mono))],
            ),
            style: label,
          ),
          if (hop.radios.isEmpty) Text(strings.wayRadioUnknown, style: name),
          for (final (j, radio) in hop.radios.indexed) ...[
            Text(radio.name, style: name, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (radio.hasPosition && onMap == null) Text(placeOf(radio), style: label),
            if (radio.hasPosition && onMap != null)
              Semantics(
                link: true,
                hint: strings.wayMapOpen,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onMap,
                  child: Text(
                    placeOf(radio),
                    key: Key('way-place-$i-$j'),
                    style: label.copyWith(decoration: TextDecoration.underline, decorationColor: colors.inkMuted),
                  ),
                ),
              ),
          ],
        ],
      ],
    );
  }
}

/// Where a radio says it is, and how far that is from the stop before when that is known.
String placeOf(WayRadio radio) {
  final latitude = radio.latitude!.toStringAsFixed(4), longitude = radio.longitude!.toStringAsFixed(4);
  final km = radio.kmFromBefore;
  return km == null ? strings.wayPlace(latitude, longitude) : strings.wayPlaceFar(latitude, longitude, km.toStringAsFixed(1));
}

/// A dot on a line that runs from the stop above to the stop below.
class _StopPainter extends CustomPainter {
  const _StopPainter(
    this.color, {
    required this.first,
    required this.last,
    required this.hollow,
  });

  final Color color;
  final bool first;
  final bool last;
  final bool hollow;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = 5.0, top = 10.0;
    final x = size.width / 2;
    final line = Paint()
      ..color = color
      ..strokeWidth = 2;
    if (!first) canvas.drawLine(Offset(x, 0), Offset(x, top), line);
    if (!last) canvas.drawLine(Offset(x, top), Offset(x, size.height), line);
    canvas.drawCircle(
      Offset(x, top),
      radius,
      Paint()
        ..color = color
        ..style = hollow ? PaintingStyle.stroke : PaintingStyle.fill
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_StopPainter old) =>
      old.color != color ||
      old.first != first ||
      old.last != last ||
      old.hollow != hollow;
}

/// The earliest sender's time the way sheet believes, in seconds since 1970: 1 January 2000. A radio
/// whose clock was never set sends a time just after 1970, which is said to be unknown.
final int clockSetSince = DateTime.utc(2000).millisecondsSinceEpoch ~/ 1000;

/// The lowest SNR, in dB, at which LoRa still decodes a packet at [spreadingFactor]: −2.5 dB per step
/// below SF4, so −10 dB at SF8 and −20 dB at SF12 (Semtech's SX1276 and SX1262 datasheets).
double demodulationFloor(int spreadingFactor) => -2.5 * (spreadingFactor - 4);

/// The bands of "How this message travelled": how far above the radio's [demodulationFloor] a
/// message was heard, in dB, for each of the words. The floor moves with the spreading factor, so
/// one fixed dB number would mean "clearly" on one preset and "only just" on another. At SF8 (the
/// Swedish preset, and what is assumed when the radio is not connected) the edges are +5, −2 and
/// −7 dB SNR. Below the last edge the radio heard it, but only just.
const double signalClearAbove = 15, signalWellAbove = 8, signalFaintAbove = 3;

/// The spreading factor [signalWords] assumes when the radio does not say: SF8, the Swedish preset.
const int signalAssumedSpreadingFactor = 8;

/// How well this radio heard an incoming message, from its [snr] in dB and the radio's
/// [spreadingFactor] (SF8 when it is not known), in words without a unit, or that it is not known.
/// The number itself is under "Advanced".
String signalWords(double? snr, {int? spreadingFactor}) {
  if (snr == null) return strings.waySignalUnknown;
  final margin = snr - demodulationFloor(spreadingFactor ?? signalAssumedSpreadingFactor);
  if (margin >= signalClearAbove) return strings.waySignalClear;
  if (margin >= signalWellAbove) return strings.waySignalWell;
  if (margin >= signalFaintAbove) return strings.waySignalFaint;
  return strings.waySignalOnlyJust;
}

/// The numbers under "Advanced": the SNR and the RSSI as the radio gave them, each "unknown" when
/// it did not.
String rawSignal(StoredMessage message) {
  String signed(num value) => value < 0 ? '−${-value}' : '$value';
  final snr = message.snr, rssi = message.rssi;
  return [
    snr == null ? strings.wayRawSnrUnknown : strings.wayRawSnr(signed(snr == snr.roundToDouble() ? snr.toInt() : snr)),
    rssi == null ? strings.wayRawRssiUnknown : strings.wayRawRssi(signed(rssi)),
  ].join(' · ');
}

/// A time in "How this message travelled": the time of day, after the day when it is not today.
String wayTime(DateTime at, DateTime now, {required bool use24Hour}) {
  final time = strings.clock(at, use24Hour: use24Hour);
  final day = strings.chatDay(at, now);
  return day == strings.today ? time : strings.wayDayTime(day, time);
}

/// How [message] travelled, as the sentences of the sheet its long press leads to. One that came in: how
/// many radios passed it on. One of yours: how far it got, and in a chat with one person the way
/// the radio knows to [contact]'s radio.
List<String> wayWords(StoredMessage message, {required bool channel, Contact? contact}) {
  if (!message.outgoing) {
    return [
      switch (message.route) {
        null => strings.wayInUnknown,
        -1 => strings.wayInLearned,
        0 => strings.wayInStraight,
        final radios => strings.wayInPassed(radios),
      },
    ];
  }
  final state = message.state ?? DeliveryState.sent;
  final isProblem = state == DeliveryState.failed || state == DeliveryState.notConfirmed;
  final hops = contact?.hops;
  return [
    if (isProblem)
      strings.problemWords(state, channel: channel, attempts: message.attempts)
    else
      switch (tickFor(state, group: channel)) {
        Tick.clock => state == DeliveryState.sending ? strings.wayOutSending : strings.wayOutGroupWaiting,
        Tick.one when channel && state == DeliveryState.heardNearby => strings.wayOutNearby,
        Tick.one => channel ? strings.wayOutPassedOn : strings.wayOutSent,
        _ => strings.wayOutDelivered,
      },
    if (!isProblem && message.attempts > 1) strings.wayOutTwice,
    if (!channel && contact != null && state != DeliveryState.failed)
      hops == null
          ? strings.wayToNone
          : hops == 0
          ? strings.wayToStraight
          : strings.wayToVia(hops),
  ];
}
