import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../radio/channel_list.dart';
import '../../radio/contact.dart';
import '../../radio/radio_exception.dart';
import '../../store/chat_store.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/rebuild_on.dart';
import 'chat_screen.dart';

/// Pick who to write to: one of the radio's channels, a hashtag channel by its name, or a person
/// the radio has heard. Channels come first: they are few, and a public one is the surest place
/// for a first message.
class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key, required this.app});

  /// The search field is shown when there are more people than this: about what one screen holds
  /// under the channels.
  static const int searchAbove = 8;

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
    final searching = people.length > NewChatScreen.searchAbove;
    final shown = searching && wanted.isNotEmpty ? people.where((c) => c.name.toLowerCase().contains(wanted)).toList() : people;
    final fault = _joinFault;
    return ListView(
      padding: const EdgeInsets.only(bottom: Space.l),
      children: [
        const _Heading(Strings.channels),
        for (final slot in channels) _Pick(slot.name, onTap: () => _open(ConversationId.channel(slot), slot.name)),
        if (started)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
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
        if (fault != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: Text(fault, style: StafettType.metaBold.copyWith(color: colors.warning)),
          ),
        const _Heading(Strings.people),
        if (searching)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s),
            child: TextField(
              key: const Key('search'),
              controller: _search,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(hintText: Strings.searchPeople),
            ),
          ),
        if (people.isEmpty)
          const _Words(Strings.nobodyHeard, top: 0)
        else if (shown.isEmpty)
          const _Words(Strings.nobodyByThatName, top: 0)
        else
          for (final Contact person in shown)
            _Pick(person.name, onTap: () => _open(ConversationId.contact(person), person.name)),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.s),
      child: Semantics(
        header: true,
        child: Text(words, style: StafettType.title.copyWith(color: StafettColors.of(context).ink)),
      ),
    );
  }
}

/// A sentence in place of a list.
class _Words extends StatelessWidget {
  const _Words(this.words, {this.top = Space.l});

  final String words;
  final double top;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.m, top, Space.xxl, Space.m),
      child: Text(words, style: StafettType.body.copyWith(color: StafettColors.of(context).ink)),
    );
  }
}

/// One name to pick, a thumb high.
class _Pick extends StatelessWidget {
  const _Pick(this.name, {required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: Shape.touch),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
        child: Text(
          name,
          style: StafettType.body.copyWith(color: StafettColors.of(context).ink),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}
