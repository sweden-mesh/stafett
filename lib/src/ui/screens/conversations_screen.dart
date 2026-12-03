import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../radio/outbox.dart';
import '../../store/chat_store.dart';
import '../status_line.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';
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

/// The app's first screen: its name, the status line, the conversations, and one button.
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
    final action = widget.hasRadio ? _newChat : widget.onPairRadio;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: _Header.height,
        titleSpacing: 0,
        title: StreamBuilder<AppStatus>(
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
          ),
        ),
      ),
      body: rows == null
          ? const SizedBox.expand()
          : rows.isEmpty
          ? _Empty(widget.hasRadio ? Strings.emptyNoChats : Strings.emptyNoRadio)
          : ListView.separated(
              itemCount: rows.length,
              separatorBuilder: (_, _) => const Divider(indent: Space.m),
              itemBuilder: (context, i) => _Row(
                rows[i],
                now: widget.now(),
                onTap: () => _open(rows[i].conversation),
              ),
            ),
      bottomNavigationBar: action == null
          ? null
          : SafeArea(
              minimum: const EdgeInsets.all(Space.m),
              child: FilledButton(
                onPressed: action,
                child: Text(widget.hasRadio ? Strings.newChat : Strings.pairRadio),
              ),
            ),
    );
  }
}

/// The app's name with the status line under it. The whole of it is the tap target.
class _Header extends StatelessWidget {
  const _Header(this.status, {required this.onPairRadio, required this.onOpenRadio});

  static const double height = 84;

  final StatusWords status;
  final VoidCallback? onPairRadio;
  final VoidCallback? onOpenRadio;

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
        : StafettType.meta.copyWith(color: colors.ink);
    return InkWell(
      onTap: onTap,
      child: Container(
        height: height,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: Space.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(Strings.appName, style: StafettType.title.copyWith(color: colors.ink)),
            const SizedBox(height: Space.xs),
            Row(
              children: [
                if (status.isFault) ...[
                  const ExcludeSemantics(child: DeliveryMark(state: DeliveryState.failed, showWords: false)),
                  const SizedBox(width: Space.s),
                ],
                Expanded(
                  child: Text(status.words, key: const Key('status-line'), style: line, maxLines: 1, softWrap: false),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What the list says while it has no rows: one sentence, from the left margin.
class _Empty extends StatelessWidget {
  const _Empty(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.xxl, Space.m),
        child: Text(words, style: StafettType.body.copyWith(color: StafettColors.of(context).ink)),
      ),
    );
  }
}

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
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Shape.row),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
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
                      style: StafettType.bodyBold.copyWith(color: colors.ink),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (at != null) ...[
                    const SizedBox(width: Space.m),
                    Text(
                      Strings.listTime(at.toLocal(), now, use24Hour: MediaQuery.alwaysUse24HourFormatOf(context)),
                      style: StafettType.meta.copyWith(color: colors.inkMuted),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: Space.xs),
              // The latest message, and the unread count under the time. As high as the count's box
              // on every row, so that all rows are the same height.
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: Space.l),
                child: Row(
                  children: [
                    Expanded(child: _Preview(row.latest, unread: unread > 0)),
                    if (unread > 0) ...[const SizedBox(width: Space.m), _Unread(unread)],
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

/// The latest message in one line. One of yours starts with its delivery mark, and with the words
/// when it did not get through.
class _Preview extends StatelessWidget {
  const _Preview(this.message, {required this.unread});

  final StoredMessage? message;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final message = this.message;
    final style = StafettType.meta.copyWith(color: unread ? colors.ink : colors.inkMuted);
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
                    text: '${Strings.problemPrefix(state)} ',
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

/// The number of unread messages, in a yellow box.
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
          constraints: const BoxConstraints(minWidth: Space.l),
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.accent,
            border: Border.all(color: colors.accentEdge, width: Shape.line),
            borderRadius: BorderRadius.circular(Shape.corner),
          ),
          child: Text('$count', style: StafettType.metaBold.copyWith(color: colors.onAccent)),
        ),
      ),
    );
  }
}
