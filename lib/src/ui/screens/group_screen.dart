import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_state.dart';
import '../../radio/group_link.dart';
import '../../store/chat_store.dart';
import '../../store/group_notes.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/group_region_sheet.dart';
import '../widgets/mute_sheet.dart';
import '../widgets/sender_picture.dart';
import '../widgets/sheet.dart';
import '../widgets/swipe_back.dart';
import 'group_code_screen.dart';

/// What the group's page asked of its chat when it closed: the chat goes from the list, or from the
/// phone.
enum GroupLeft { archived, deleted }

/// A group's page (backlog NEWCOMER-APP-52), opened by a tap on a group chat's top bar. It looks as
/// a person's page does.
///
/// From the top: the group's picture and name, and for a group anyone can join by its name, that
/// anyone who knows the name can read it; the region its messages carry, a row that opens "Region
/// for this group" ([GroupRegionSheet]); the notes; the notifications, with "Mute" (for 1, 4, 8 or
/// 24 hours, or until unmuted: [askMute]) or "Unmute"; how to invite someone: for a private group its
/// QR code and its link to copy, for any other group its name to tell; then "Archive" and "Delete
/// chat".
///
/// The rules:
/// - the notes are kept on this phone only ([GroupNotes]), saved at every change, and never sent;
/// - "Archive" takes the group out of the Groups list until a new message comes in it, and "Delete
///   chat" asks first ([askDeleteChat]). Either closes the page with a [GroupLeft], and the chat does
///   the rest: an archived group stays on the radio and is not put on other radios, a deleted one
///   leaves the radios too (`AppState.forgetGroup`);
/// - a private group says that it stays on this radio only (NEWCOMER-APP-55).
class GroupScreen extends StatefulWidget {
  const GroupScreen({super.key, required this.app, required this.id, required this.name, this.invitation, this.now = DateTime.now});

  final AppState app;
  final ConversationId id;

  /// The group's name, as the radio has it.
  final String name;

  /// A private group's link. Null for a group anyone can join by its name.
  final GroupLink? invitation;
  final DateTime Function() now;

  /// The page as a route, with the same swipe back as a chat.
  static Route<GroupLeft> route(AppState app, ConversationId id, {required String name, GroupLink? invitation, DateTime Function() now = DateTime.now}) =>
      MaterialPageRoute<GroupLeft>(
        builder: (_) => SwipeBack(child: GroupScreen(app: app, id: id, name: name, invitation: invitation, now: now)),
      );

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  final TextEditingController _notes = TextEditingController();
  late final StreamSubscription<void> _changes;
  Conversation? _kept;
  bool _typed = false;
  bool _copied = false;
  Future<void> _saving = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _changes = widget.app.store.changes.listen((_) => _load());
    _load();
  }

  @override
  void dispose() {
    _changes.cancel();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final note = await GroupNotes.read(widget.app.store, widget.id);
    final kept = await widget.app.store.conversation(widget.id);
    if (!mounted) return;
    setState(() {
      // What was typed before the store answered is not overwritten.
      if (!_typed) _notes.text = note;
      _kept = kept;
    });
  }

  /// Saves the notes, one save at a time, in the order typed.
  void _save(String note) {
    _typed = true;
    final store = widget.app.store, id = widget.id;
    _saving = _saving.then((_) => GroupNotes.write(store, id, note));
  }

  Future<void> _region() async {
    await showGroupRegionSheet(context, app: widget.app, group: widget.id, name: widget.name);
    if (mounted) setState(() {});
  }

  void _mute() {
    if (_kept?.muted ?? false) {
      widget.app.store.setMuted(widget.id, muted: false);
    } else {
      askMute(context, store: widget.app.store, id: widget.id, now: widget.now);
    }
  }

  Future<void> _copyLink(GroupLink invitation) async {
    await Clipboard.setData(ClipboardData(text: invitation.link));
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _delete() async {
    final yes = await askDeleteChat(context, group: true);
    if (yes && mounted) Navigator.of(context).pop(GroupLeft.deleted);
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final invitation = widget.invitation;
    final isMuted = _kept?.muted ?? false;
    return Scaffold(
      appBar: AppBar(shape: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Space.l),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, 0),
            child: Row(
              children: [
                SenderPicture(name: widget.name, size: Shape.pictureProfile, channel: true),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(widget.name, key: const Key('group-name'), style: StafettType.title.copyWith(color: colors.ink)),
                      ),
                      if (invitation == null) Text(strings.groupOpenWhat, key: const Key('group-open'), style: muted),
                      // The phone copies a group to its other radios from its name; a private
                      // group's secret is never kept, so it cannot be (NEWCOMER-APP-55).
                      if (invitation != null) Text(strings.groupOneRadio, key: const Key('group-one-radio'), style: muted),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _Label(strings.groupRegion),
          InkWell(
            key: const Key('group-page-region'),
            onTap: _region,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Shape.touch),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(groupRegionInUse(widget.app, widget.id, widget.name), key: const Key('group-page-region-words'), style: body),
                    ),
                    Icon(Icons.chevron_right, color: colors.inkMuted),
                  ],
                ),
              ),
            ),
          ),
          _Label(strings.personNotes),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: TextField(
              key: const Key('group-notes'),
              controller: _notes,
              onChanged: _save,
              minLines: 3,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: strings.groupNotesHint),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, 0),
            child: Text(strings.personNotesWhat, style: muted),
          ),
          _Label(strings.groupNotifications),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Text(
              muteWords(_kept, widget.now(), use24Hour: MediaQuery.alwaysUse24HourFormatOf(context)),
              key: const Key('group-mute-words'),
              style: body,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                key: const Key('group-mute'),
                onPressed: _mute,
                child: Text(isMuted ? strings.unmute : strings.mute),
              ),
            ),
          ),
          _Label(strings.groupInvite),
          if (invitation == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: Text(strings.groupShareName(widget.name), key: const Key('group-share-name'), style: body),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OutlinedButton(
                    key: const Key('group-page-code'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => GroupCodeScreen(group: invitation)),
                    ),
                    child: Text(strings.groupCodeShow),
                  ),
                  const SizedBox(height: Space.xs),
                  Row(
                    children: [
                      Flexible(
                        child: OutlinedButton(key: const Key('group-link-copy'), onPressed: () => _copyLink(invitation), child: Text(strings.groupLinkCopy)),
                      ),
                      if (_copied) ...[
                        const SizedBox(width: Space.s),
                        Flexible(child: Text(strings.keyCopied, key: const Key('group-link-copied'), style: muted)),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, 0),
              child: Text(strings.groupLinkWhat, style: muted),
            ),
          ],
          const SizedBox(height: Space.l),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Outlines: yellow is for the thing to do next, and neither is one.
                OutlinedButton(
                  key: const Key('group-archive'),
                  onPressed: () => Navigator.of(context).pop(GroupLeft.archived),
                  child: Text(strings.archiveChat),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, Space.s, Space.s, Space.m),
                  child: Text(strings.archiveWhat, style: muted),
                ),
                OutlinedButton(key: const Key('group-delete'), onPressed: _delete, child: Text(strings.deleteChat)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The name of one part of the page: small, bold and muted, as on a person's page.
class _Label extends StatelessWidget {
  const _Label(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.s),
      child: Semantics(
        header: true,
        child: Text(words, style: StafettType.metaBold.copyWith(color: StafettColors.of(context).inkMuted)),
      ),
    );
  }
}
