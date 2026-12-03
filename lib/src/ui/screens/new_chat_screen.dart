import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../radio/channel_list.dart';
import '../../radio/contact.dart';
import '../../radio/radio_exception.dart';
import '../../store/chat_store.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/rebuild_on.dart';
import '../widgets/sender_picture.dart';
import 'chat_screen.dart';

/// Pick who to write to: a person the radio has heard, one of the radio's channels, or a hashtag
/// channel by its name. A channel is a "group" in every word on the screen.
///
/// People come first when there are any, as in the chat apps people know; then the groups; then
/// joining a group by name, with what that means said in plain words. With nobody heard yet the
/// groups lead, and the sentence about people stands last.
class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key, required this.app});

  /// The search field is shown when there are more people and groups than this: about what one
  /// screen holds.
  static const int searchAbove = 10;

  final AppState app;

  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  final TextEditingController _channelName = TextEditingController();
  final TextEditingController _search = TextEditingController();
  String? _joinFault;
  bool _joining = false;

  AppState get _app => widget.app;

  @override
  void dispose() {
    _channelName.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Makes the conversation, so that it is in the list from now on, and opens it in place of this
  /// screen.
  Future<void> _open(ConversationId id, String title) async {
    await _app.store.keepConversation(id, title: title);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => ChatScreen(app: _app, id: id, title: title)),
    );
  }

  Future<void> _join() async {
    if (_joining) return;
    if (ChannelList.hashtagName(_channelName.text) == null) {
      setState(() => _joinFault = Strings.channelNameBad);
      return;
    }
    setState(() {
      _joining = true;
      _joinFault = null;
    });
    try {
      final slot = await _app.channels.joinHashtag(_channelName.text);
      await _open(ConversationId.channel(slot), slot.name);
    } on RadioNoRoom {
      _joinFault = Strings.channelsFull;
    } on RadioException {
      _joinFault = Strings.radioNoAnswer;
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text(Strings.newChat)),
      body: RebuildOn(
        streams: [_app.contacts.changed, _app.channels.changed, _app.statuses],
        builder: _lists,
      ),
    );
  }

  Widget _lists(BuildContext context) {
    final colors = StafettColors.of(context);
    final channels = _app.channels.inUse;
    final people = [..._app.contacts.people]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final started = _app.status.isStarted;
    if (!started && channels.isEmpty && people.isEmpty) return const _Words(Strings.notConnectedNoLists);

    final wanted = _search.text.trim().toLowerCase();
    final searching = people.length + channels.length > NewChatScreen.searchAbove;
    final narrowed = searching && wanted.isNotEmpty;
    bool isWanted(String name) => !narrowed || name.toLowerCase().contains(wanted);
    final shownPeople = [
      for (final Contact person in people)
        if (isWanted(person.name)) person,
    ];
    final shownChannels = [
      for (final slot in channels)
        if (isWanted(slot.name)) slot,
    ];
    final fault = _joinFault;
    return ListView(
      padding: const EdgeInsets.only(bottom: Space.l),
      children: [
        if (searching)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: TextField(
              key: const Key('search'),
              controller: _search,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(hintText: Strings.searchPeople),
            ),
          ),
        if (narrowed && shownPeople.isEmpty && shownChannels.isEmpty) const _Words(Strings.nobodyByThatName),
        if (shownPeople.isNotEmpty) ...[
          const _Heading(Strings.people),
          for (final person in shownPeople)
            _Pick(person.name, onTap: () => _open(ConversationId.contact(person), person.name)),
        ],
        if (shownChannels.isNotEmpty) ...[
          const _Heading(Strings.channels),
          for (final slot in shownChannels)
            _Pick(slot.name, channel: true, onTap: () => _open(ConversationId.channel(slot), slot.name)),
        ],
        if (started) ...[
          const _Heading(Strings.joinGroup),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s + Space.xs),
            child: Text(Strings.joinGroupWhat, style: StafettType.meta.copyWith(color: colors.inkMuted)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Semantics(
                    label: Strings.channelNameLabel,
                    child: TextField(
                      key: const Key('channel-name'),
                      controller: _channelName,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _join(),
                      decoration: const InputDecoration(hintText: Strings.channelNameHint),
                    ),
                  ),
                ),
                const SizedBox(width: Space.s),
                OutlinedButton(onPressed: _joining ? null : _join, child: const Text(Strings.join)),
              ],
            ),
          ),
        ],
        if (fault != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: Text(fault, style: StafettType.metaBold.copyWith(color: colors.warning)),
          ),
        if (people.isEmpty) ...[
          const _Heading(Strings.people),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Text(Strings.nobodyHeard, style: StafettType.meta.copyWith(color: colors.inkMuted)),
          ),
        ],
      ],
    );
  }
}

/// The label over a part of the list: small, bold and muted, as in a phone's contact list.
class _Heading extends StatelessWidget {
  const _Heading(this.words);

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

/// A sentence in place of a list.
class _Words extends StatelessWidget {
  const _Words(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.xl, Space.m),
      child: Text(words, style: StafettType.body.copyWith(color: StafettColors.of(context).ink)),
    );
  }
}

/// One person or group to pick: the round picture and the name.
class _Pick extends StatelessWidget {
  const _Pick(this.name, {required this.onTap, this.channel = false});

  final String name;
  final VoidCallback onTap;
  final bool channel;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: Shape.pickRow),
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
        child: Row(
          children: [
            SenderPicture(name: name, size: Shape.pictureLarge, channel: channel),
            const SizedBox(width: Space.m),
            Expanded(
              child: Text(
                name,
                style: StafettType.body.copyWith(color: StafettColors.of(context).ink),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
