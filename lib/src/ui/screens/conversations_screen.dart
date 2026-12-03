import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_state.dart';
import '../../radio/outbox.dart';
import '../../store/chat_store.dart';
import '../status_line.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';
import '../widgets/sender_picture.dart';
import 'chat_screen.dart';
import 'new_chat_screen.dart';

/// One row of the list: a conversation and its latest message.
class ConversationRow {
  const ConversationRow(this.conversation, this.latest);

  final Conversation conversation;

  /// Null while the conversation has no message.
  final StoredMessage? latest;
}

/// The rows of the list, in the store's order: the latest message first.
Future<List<ConversationRow>> loadRows(ChatStore store) async {
  final rows = <ConversationRow>[];
  for (final conversation in await store.conversations()) {
    final latest = await store.messages(conversation.id, limit: 1);
    rows.add(ConversationRow(conversation, latest.isEmpty ? null : latest.last));
  }
  return rows;
}

/// The app's first screen, laid out as chat apps lay theirs out: the app's name with the status line
/// under it, the conversations, and a round "New chat" button that floats at the lower right.
///
/// [hasRadio] is false until a radio was chosen. [onPairRadio] opens the pairing of the first run
/// and [onOpenRadio] opens "My radio"; while either is null, nothing offers it.
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({
    super.key,
    required this.app,
    required this.hasRadio,
    this.onPairRadio,
    this.onOpenRadio,
    this.now = DateTime.now,
  });

  final AppState app;
  final bool hasRadio;
  final VoidCallback? onPairRadio;
  final VoidCallback? onOpenRadio;
  final DateTime Function() now;

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  late final StreamSubscription<void> _changes;
  List<ConversationRow>? _rows;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _changes = widget.app.store.changes.listen((_) => _load());
    _load();
  }

  @override
  void dispose() {
    _changes.cancel();
    super.dispose();
  }

  /// Reads the rows. An answer that a later reading has overtaken is dropped.
  Future<void> _load() async {
    final asked = ++_asked;
    final rows = await loadRows(widget.app.store);
    if (mounted && asked == _asked) setState(() => _rows = rows);
  }

  void _open(Conversation conversation) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(app: widget.app, id: conversation.id, title: conversation.title, now: widget.now),
      ),
    );
  }

  void _newChat() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NewChatScreen(app: widget.app)));
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // There is no app bar to say it: the phone's own icons are dark on the light paper.
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StreamBuilder<AppStatus>(
              stream: widget.app.statuses,
              initialData: widget.app.status,
              builder: (context, status) => _Header(
                statusWords(
                  widget.app.status,
                  hasRadio: widget.hasRadio,
                  canPair: widget.onPairRadio != null,
                  canOpenRadio: widget.onOpenRadio != null,
                ),
                onPairRadio: widget.onPairRadio,
                onOpenRadio: widget.onOpenRadio,
                hasMenu: widget.hasRadio && widget.onOpenRadio != null,
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: rows == null
                    ? const SizedBox.expand()
                    : rows.isEmpty
                    ? _Empty(
                        widget.hasRadio ? Strings.emptyNoChats : Strings.emptyNoRadio,
                        onPairRadio: widget.hasRadio ? null : widget.onPairRadio,
                      )
                    : ListView.builder(
                        // The last row can be scrolled clear of the floating button.
                        padding: EdgeInsets.only(bottom: widget.hasRadio ? Shape.floating + Space.xl : 0),
                        itemCount: rows.length,
                        itemBuilder: (context, i) => _Row(
                          rows[i],
                          now: widget.now(),
                          onTap: () => _open(rows[i].conversation),
                        ),
                      ),
              ),
            ),
          ],
        ),
        // The button is there at once: nothing grows into place.
        floatingActionButtonAnimator: FloatingActionButtonAnimator.noAnimation,
        floatingActionButton: widget.hasRadio ? _NewChatButton(onPressed: _newChat) : null,
      ),
    );
  }
}

/// The app's name with the status line under it, and the three dots at the right. All of it but the
/// dots is the status line's tap target.
///
/// The status is quiet while all is well: one muted line. Only a fault is bold, in the warning
/// colour, with the "not sent" disc before it.
class _Header extends StatelessWidget {
  const _Header(this.status, {required this.onPairRadio, required this.onOpenRadio, required this.hasMenu});

  final StatusWords status;
  final VoidCallback? onPairRadio;
  final VoidCallback? onOpenRadio;

  /// The three dots, with "My radio" behind them: where people look for settings.
  final bool hasMenu;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final onTap = switch (status.tap) {
      StatusTap.nothing => null,
      StatusTap.pairing => onPairRadio,
      StatusTap.radio => onOpenRadio,
    };
    final line = status.isFault
        ? StafettType.metaBold.copyWith(color: colors.warning)
        : StafettType.meta.copyWith(color: colors.inkMuted);
    return DecoratedBox(
      // The rows scroll under the header: the hairline says where it ends.
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline)),
      ),
      child: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.s + Space.xs),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(Strings.appName, maxLines: 1, style: StafettType.title.copyWith(color: colors.ink)),
                    ),
                    const SizedBox(height: Space.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (status.isFault) ...[
                          const Padding(
                            // Half of what the line is higher than the disc, so the two share a middle.
                            padding: EdgeInsets.only(top: 2),
                            child: ExcludeSemantics(child: DeliveryMark(state: DeliveryState.failed, showWords: false)),
                          ),
                          const SizedBox(width: Space.s),
                        ],
                        Expanded(
                          // Two lines at most: a long line at a large text size is still read whole.
                          child: Text(
                            status.words,
                            key: const Key('status-line'),
                            style: line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (hasMenu)
              Positioned(
                top: Space.xs,
                right: Space.xs,
                child: PopupMenuButton<bool>(
                  key: const Key('menu'),
                  tooltip: Strings.more,
                  icon: const Icon(Icons.more_vert),
                  popUpAnimationStyle: AnimationStyle.noAnimation,
                  // Under the dots, so that they stay in view while the menu is open.
                  position: PopupMenuPosition.under,
                  menuPadding: EdgeInsets.zero,
                  onSelected: (_) => onOpenRadio?.call(),
                  itemBuilder: (_) => const [
                    PopupMenuItem<bool>(value: true, height: Shape.touch, child: Text(Strings.myRadio)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the list says while it has no rows: one sentence in the middle of the screen, and under it
/// the pairing button while there is no radio.
class _Empty extends StatelessWidget {
  const _Empty(this.words, {required this.onPairRadio});

  final String words;
  final VoidCallback? onPairRadio;

  @override
  Widget build(BuildContext context) {
    final onPairRadio = this.onPairRadio;
    return Align(
      // A little above the middle, where the eye rests on a tall screen.
      alignment: const Alignment(0, -0.25),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: Space.xl, vertical: Space.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              words,
              textAlign: TextAlign.center,
              style: StafettType.body.copyWith(color: StafettColors.of(context).ink),
            ),
            if (onPairRadio != null) ...[
              const SizedBox(height: Space.l),
              FilledButton(onPressed: onPairRadio, child: const Text(Strings.pairRadio)),
            ],
          ],
        ),
      ),
    );
  }
}

/// The round button that opens "New chat": the accent, with a plus drawn in the app's own lines.
class _NewChatButton extends StatelessWidget {
  const _NewChatButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: Strings.newChat,
      button: true,
      child: SizedBox(
        width: Shape.floating,
        height: Shape.floating,
        child: FilledButton(
          key: const Key('new-chat'),
          onPressed: onPressed,
          style: const ButtonStyle(
            padding: WidgetStatePropertyAll(EdgeInsets.zero),
            shape: WidgetStatePropertyAll(CircleBorder()),
          ),
          child: ExcludeSemantics(
            child: CustomPaint(size: const Size(24, 24), painter: _PlusPainter(StafettColors.of(context).onAccent)),
          ),
        ),
      ),
    );
  }
}

/// A plus of two lines with round ends, in the weight of the delivery ticks.
class _PlusPainter extends CustomPainter {
  const _PlusPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width / 8
      ..strokeCap = StrokeCap.round;
    final middle = size.center(Offset.zero);
    final arm = size.width / 2 - line.strokeWidth;
    canvas.drawLine(middle.translate(-arm, 0), middle.translate(arm, 0), line);
    canvas.drawLine(middle.translate(0, -arm), middle.translate(0, arm), line);
  }

  @override
  bool shouldRepaint(_PlusPainter old) => old.color != color;
}

/// One conversation, as a chat app shows it: a round picture, the name with the time at its right,
/// and under them the latest message in one line with the unread count at its right. A row with
/// unread messages has its name, its message and its time in bold.
///
/// There is no line between rows: the pictures mark where each row starts.
class _Row extends StatelessWidget {
  const _Row(this.row, {required this.now, required this.onTap});

  final ConversationRow row;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final conversation = row.conversation;
    final at = conversation.lastMessageAt;
    final unread = conversation.unread;
    final isUnread = unread > 0;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Shape.chatRow),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
          child: Row(
            children: [
              SenderPicture(name: conversation.title, size: Shape.pictureList, channel: conversation.id.isChannel),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // The name, and when the latest message came.
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text(
                            conversation.title,
                            style: (isUnread ? StafettType.bodyBold : StafettType.body).copyWith(color: colors.ink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (at != null) ...[
                          const SizedBox(width: Space.s),
                          Text(
                            Strings.listTime(at.toLocal(), now, use24Hour: MediaQuery.alwaysUse24HourFormatOf(context)),
                            maxLines: 1,
                            style: isUnread
                                ? StafettType.metaBold.copyWith(color: colors.ink)
                                : StafettType.meta.copyWith(color: colors.inkMuted),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: Space.xs),
                    // The latest message, and the unread count under the time. As high as the count's
                    // disc on every row, so that all rows are the same height.
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: Shape.badge),
                      child: Row(
                        children: [
                          Expanded(child: _Preview(row.latest, unread: isUnread)),
                          if (isUnread) ...[const SizedBox(width: Space.s), _Unread(unread)],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The latest message in one line. In a group it starts with who wrote it. One of yours starts with
/// its tick, and with the chat's own words when it did not get through.
class _Preview extends StatelessWidget {
  const _Preview(this.message, {required this.unread});

  final StoredMessage? message;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final message = this.message;
    final style = unread
        ? StafettType.metaBold.copyWith(color: colors.ink)
        : StafettType.meta.copyWith(color: colors.inkMuted);
    if (message == null) return Text(Strings.noMessagesYet, style: style, maxLines: 1);
    final state = message.state;
    if (!message.outgoing || state == null) {
      final name = message.senderName;
      return Text(
        name == null ? message.text : Strings.fromSender(name, message.text),
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    final isProblem = state == DeliveryState.failed || state == DeliveryState.notConfirmed;
    return Row(
      children: [
        ExcludeSemantics(excluding: isProblem, child: DeliveryMark(state: state, showWords: false)),
        const SizedBox(width: Space.s),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                if (isProblem)
                  TextSpan(
                    text: '${deliveryWords(state)}. ',
                    style: StafettType.metaBold.copyWith(color: colors.warning),
                  ),
                TextSpan(text: message.text),
              ],
            ),
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// The number of unread messages, on a round badge in the accent.
class _Unread extends StatelessWidget {
  const _Unread(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      label: Strings.unread(count),
      child: ExcludeSemantics(
        child: Container(
          key: const Key('unread'),
          constraints: const BoxConstraints(minWidth: Shape.badge, minHeight: Shape.badge),
          // Between the scale's 4 and 8: with 8 one digit is an oval, with 4 two digits touch the round ends.
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: ShapeDecoration(color: colors.accent, shape: const StadiumBorder()),
          child: Text(Strings.unreadBadge(count), style: StafettType.metaBold.copyWith(color: colors.onAccent, height: 1)),
        ),
      ),
    );
  }
}
