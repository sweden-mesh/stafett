import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../app/app_state.dart';
import '../../app/chat.dart';
import '../../radio/contact.dart';
import '../../radio/outbox.dart';
import '../../store/chat_store.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';

/// One conversation, a channel's or a person's: its messages with the oldest at the top, opened at
/// the newest, and one field to write in.
///
/// Your own messages are yellow blocks at the right with the time and the delivery mark under them.
/// What others wrote is plain text from the left margin, in a channel under the sender's name. The
/// newest of your messages and every one that did not get through say the mark in words, and the
/// ones that did not get through offer "Send again", which sends a new message with the same text.
///
/// In a channel, a long press on somebody's message offers a direct chat with its sender, when the
/// radio knows exactly one person by that name.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.app, required this.id, required this.title, this.now = DateTime.now});

  /// How many messages are read at first, and how many more each time the top is reached.
  static const int page = 100;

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
  final TextEditingController _text = TextEditingController();
  final ScrollController _scroll = ScrollController();
  List<StoredMessage> _messages = const [];
  String? _title;
  int _limit = ChatScreen.page;
  int _asked = 0;

  /// Why the last message was not sent. Null when it was, and before any.
  SendRefusal? _refusal;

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
      _messages = messages;
    });
  }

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

  /// What a long press on a channel message of [name] offers: a direct chat when the radio knows
  /// one person by that name, else a sentence that says why not.
  void _person(String name) {
    final found = _chat.peopleNamed(name);
    final colors = StafettColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.paper,
      // Flat like the rest: nothing dims the chat behind it, and it is there at once.
      barrierColor: Colors.transparent,
      sheetAnimationStyle: AnimationStyle.noAnimation,
      elevation: 0,
      showDragHandle: false,
      shape: const Border(),
      constraints: const BoxConstraints(minWidth: double.infinity),
      builder: (sheet) => Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.ink, width: Shape.line)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.l),
          child: found.length == 1
              ? OutlinedButton(
                  onPressed: () {
                    Navigator.of(sheet).pop();
                    _openDirect(found.single);
                  },
                  child: Text(Strings.messagePerson(name), maxLines: 1, overflow: TextOverflow.ellipsis),
                )
              : Text(
                  found.isEmpty ? Strings.nobodyNamed(name) : Strings.severalNamed(found.length, name),
                  style: StafettType.body.copyWith(color: colors.ink),
                ),
        ),
      ),
    );
  }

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

  /// The messages with a line for each new day, the newest first: the order the turned list wants.
  List<Widget> _rows(BuildContext context) {
    final now = widget.now();
    final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    final newestOwn = _messages.lastWhere((m) => m.outgoing, orElse: () => _messages.first);
    final rows = <Widget>[];
    DateTime? day;
    for (final message in _messages) {
      final at = message.localTime.toLocal();
      if (day == null || at.year != day.year || at.month != day.month || at.day != day.day) {
        day = at;
        rows.add(_Day(Strings.chatDay(at, now)));
      }
      final time = Strings.clock(at, use24Hour: use24Hour);
      final name = message.senderName;
      rows.add(
        message.outgoing
            ? _Own(
                message,
                time: time,
                newest: identical(message, newestOwn),
                channel: widget.id.isChannel,
                onSendAgain: () => _sendAgain(message),
              )
            : _Theirs(message, time: time, onPerson: widget.id.isChannel && name != null ? () => _person(name) : null),
      );
    }
    return rows.reversed.toList();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _messages.isEmpty ? const <Widget>[] : _rows(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_title ?? widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        // Messages scroll under the bar: the hairline keeps a sender's name from reading as part of it.
        shape: Border(bottom: BorderSide(color: StafettColors.of(context).divider, width: Shape.hairline)),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              reverse: true,
              padding: const EdgeInsets.symmetric(vertical: Space.s),
              itemCount: rows.length,
              itemBuilder: (context, i) => rows[i],
            ),
          ),
          _Input(
            controller: _text,
            left: _chat.remainingNearLimit(_text.text),
            refusal: _refusal,
            onChanged: () => setState(() {}),
            onSend: _text.text.trim().isEmpty || _chat.remaining(_text.text) < 0 ? null : _send,
          ),
        ],
      ),
    );
  }
}

/// The day the messages under it came: the words, then a hairline to the right edge.
class _Day extends StatelessWidget {
  const _Day(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.m, 0, Space.s),
      child: Row(
        children: [
          Semantics(
            header: true,
            child: Text(words, style: StafettType.meta.copyWith(color: colors.inkMuted)),
          ),
          const SizedBox(width: Space.s),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }
}

/// What somebody else wrote: plain text on the paper, in a channel under the sender's name.
class _Theirs extends StatelessWidget {
  const _Theirs(this.message, {required this.time, required this.onPerson});

  final StoredMessage message;
  final String time;

  /// Opens "Message this person". Null where there is nobody to offer: a direct chat, or a channel
  /// message that carried no name.
  final VoidCallback? onPerson;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final name = message.senderName;
    final onPerson = this.onPerson;
    final words = Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.xxl, Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (name != null) Text(name, style: StafettType.bodyBold.copyWith(color: colors.ink)),
          Text(message.text, style: StafettType.body.copyWith(color: colors.ink)),
          const SizedBox(height: Space.xs),
          Text(time, style: StafettType.meta.copyWith(color: colors.inkMuted)),
        ],
      ),
    );
    if (onPerson == null) return words;
    return Semantics(
      customSemanticsActions: {const CustomSemanticsAction(label: Strings.messageThisPerson): onPerson},
      child: InkWell(onLongPress: onPerson, child: words),
    );
  }
}

/// One of your own messages: a yellow block at the right, and under it the time and how far it got.
class _Own extends StatelessWidget {
  const _Own(this.message, {required this.time, required this.newest, required this.channel, required this.onSendAgain});

  final StoredMessage message;
  final String time;

  /// The newest of your messages says its mark in words, so that the shapes are learnt there.
  final bool newest;
  final bool channel;
  final VoidCallback onSendAgain;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final state = message.state ?? DeliveryState.sent;
    final isProblem = state == DeliveryState.notConfirmed || state == DeliveryState.failed;
    final widest = MediaQuery.sizeOf(context).width * 0.8;
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, isProblem ? 0 : Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Container(
            constraints: BoxConstraints(maxWidth: widest),
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
            decoration: BoxDecoration(
              color: colors.accent,
              border: Border.all(color: colors.accentEdge, width: Shape.line),
              borderRadius: BorderRadius.circular(Shape.corner),
            ),
            child: Text(message.text, style: StafettType.body.copyWith(color: colors.onAccent)),
          ),
          if (!isProblem) const SizedBox(height: Space.xs),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Space.s,
            children: [
              Text(time, style: StafettType.meta.copyWith(color: colors.inkMuted)),
              DeliveryMark(state: state, showWords: newest || isProblem),
              if (isProblem) TextButton(onPressed: onSendAgain, child: const Text(Strings.sendAgain)),
            ],
          ),
          if (isProblem && newest)
            Container(
              constraints: BoxConstraints(maxWidth: widest),
              padding: const EdgeInsets.only(bottom: Space.s),
              child: Text(
                Strings.problemWords(state, channel: channel, attempts: message.attempts),
                textAlign: TextAlign.right,
                style: StafettType.meta.copyWith(color: colors.ink),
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
    required this.onChanged,
    required this.onSend,
  });

  /// One line of the field: the text's line and the field's own padding over and under it.
  static const double height = 26 + 2 * Space.m;

  final TextEditingController controller;

  /// The bytes left, or null while there is plenty of room. Below 0: too long by that many.
  final int? left;
  final SendRefusal? refusal;
  final VoidCallback onChanged;

  /// Null while there is nothing to send, or too much.
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final left = this.left;
    final why = switch (refusal) {
      SendRefusal.noRadio => Strings.notSentNoRadio,
      SendRefusal.personGone => Strings.notSentPersonGone,
      SendRefusal.channelGone => Strings.notSentChannelGone,
      SendRefusal.tooLong => Strings.notSentTooLong,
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
                  // The struck bar of "Not sent": the same shape for the same meaning.
                  const Padding(
                    // In the middle of the first line of the words.
                    padding: EdgeInsets.only(top: (20 - DeliveryMark.height) / 2),
                    child: ExcludeSemantics(child: DeliveryMark(state: DeliveryState.failed, showWords: false)),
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
                left < 0 ? Strings.tooLongBy(-left) : Strings.roomLeft(left),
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
                  decoration: const InputDecoration(hintText: Strings.messageHint),
                ),
              ),
              const SizedBox(width: Space.s),
              SizedBox(
                width: height,
                height: height,
                child: FilledButton(
                  onPressed: onSend,
                  style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.zero)),
                  // The button's own colours do not reach an icon, so it is given the ink that stands on yellow.
                  child: Icon(
                    Icons.send,
                    size: 24,
                    color: onSend == null ? colors.inkMuted : colors.onAccent,
                    semanticLabel: Strings.send,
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
