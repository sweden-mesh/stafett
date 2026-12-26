import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/name_history.dart';
import '../../firstrun/nearby_hello.dart';
import '../../radio/channel_list.dart';
import '../../radio/group_link.dart';
import '../../radio/contact.dart';
import '../../radio/radio_exception.dart';
import '../../store/chat_store.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/rebuild_on.dart';
import '../widgets/name_clash_mark.dart';
import '../widgets/sender_picture.dart';
import 'chat_screen.dart';
import 'person_screen.dart';
import '../widgets/swipe_back.dart';

/// What became of a "Tell people nearby I am here", in words.
String helloWords(HelloOutcome told) => switch (told) {
  HelloOutcome.sent => strings.tellNearbyDone,
  HelloOutcome.unsure => strings.tellUnsure,
  HelloOutcome.refused => strings.tellRefused,
  HelloOutcome.failed || HelloOutcome.switchedOff => strings.radioNoAnswer,
};

/// Whether [helloWords] is a fault, in the warning colour. The switched-off build has no buttons.
bool helloFailed(HelloOutcome told) => told != HelloOutcome.sent && told != HelloOutcome.switchedOff;

/// Pick who to write to: a person the radio has heard, one of the radio's channels, or a hashtag
/// channel by its name. A channel is a "group" in every word on the screen.
///
/// A tap on a person opens the chat with them; a long press opens their page ([PersonScreen]).
///
/// People come first, always, as in the chat apps people know; then the groups; then joining a
/// group by name, with what that means said in plain words. With nobody heard yet "People" still
/// leads: the sentence on how people appear stands where they will.
///
/// Opened from the Groups list's plus, the groups archived from their page come first, under
/// "Archived": a tap brings one back to the list and opens it.
///
/// Under the people, always: one sentence on how a person gets into the list, because the friend a
/// newcomer looks for is not in it yet. With [hello] switched on and the radio connected, the
/// outlined button "Tell people nearby I am here" under it makes the radio say its name once. That
/// is a transmission: it follows a tap only.
class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key, required this.app, this.hello, this.groups});

  /// The search field is shown when there are more people and groups than this: about what one
  /// screen holds.
  static const int searchAbove = 10;

  final AppState app;

  /// Null, or switched off: nothing offers it.
  final NearbyHello? hello;

  /// What is offered: people only (false), groups only (true), as the tab of the list it was
  /// opened from, or both (null). Groups only offers new groups, to join by name or as a private
  /// group: the radio's own groups are in the Groups list already (NEWCOMER-APP-47).
  final bool? groups;

  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  final TextEditingController _channelName = TextEditingController();
  final TextEditingController _search = TextEditingController();
  final TextEditingController _privateName = TextEditingController();
  final TextEditingController _privateKey = TextEditingController();
  String? _joinFault;

  /// Whether [_joinFault] is about the private group's part: it is shown where it belongs.
  bool _faultIsPrivate = false;
  bool _joining = false;

  /// What became of the last "Tell people nearby I am here". Null before any.
  HelloOutcome? _told;
  bool _telling = false;

  /// The archived groups the Groups list leaves out, in the store's order. Read once, at the open.
  List<Conversation> _archived = const [];

  AppState get _app => widget.app;

  @override
  void initState() {
    super.initState();
    if (widget.groups == true) _readArchived();
  }

  Future<void> _readArchived() async {
    final all = await _app.store.conversations();
    if (!mounted) return;
    setState(() => _archived = [
      for (final conversation in all)
        if (conversation.archived && conversation.id.isChannel && _app.lists(conversation.id, conversation.title)) conversation,
    ]);
  }

  /// An archived group back in the list, on the radio again when it can be ([AppState.copyGroups]),
  /// and open.
  Future<void> _bringBack(Conversation group) async {
    await _app.store.setArchived(group.id, archived: false);
    unawaited(_app.copyGroups());
    await _open(group.id, group.title);
  }

  @override
  void dispose() {
    _channelName.dispose();
    _privateName.dispose();
    _privateKey.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Makes the conversation, so that it is in the list from now on, and opens it in place of this
  /// screen.
  Future<void> _open(ConversationId id, String title) async {
    await _app.store.keepConversation(id, title: title);
    if (id.isChannel) _app.shareGroups();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => SwipeBack(child: ChatScreen(app: _app, id: id, title: title))),
    );
  }

  Future<void> _join() async {
    if (_joining) return;
    if (ChannelList.hashtagName(_channelName.text) == null) {
      setState(() {
        _joinFault = strings.channelNameBad;
        _faultIsPrivate = false;
      });
      return;
    }
    setState(() {
      _joining = true;
      _joinFault = null;
      _faultIsPrivate = false;
    });
    try {
      final slot = await _app.channels.joinHashtag(_channelName.text);
      await _open(ConversationId.channel(slot), slot.name);
    } on RadioNoRoom {
      _joinFault = strings.channelsFull;
    } on RadioException {
      _joinFault = strings.radioNoAnswer;
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  /// A private group: from a pasted link in the name field, or from the name and the key.
  Future<void> _joinPrivate() async {
    if (_joining) return;
    final group = GroupLink.tryParse(_privateName.text) ?? GroupLink.fromParts(_privateName.text, _privateKey.text);
    if (group == null) {
      setState(() {
        _joinFault = strings.privateBad;
        _faultIsPrivate = true;
      });
      return;
    }
    setState(() {
      _joining = true;
      _joinFault = null;
      _faultIsPrivate = true;
    });
    try {
      final slot = await _app.channels.joinPrivate(group);
      await _open(ConversationId.channel(slot), slot.name);
    } on RadioNoRoom {
      _joinFault = strings.channelsFull;
    } on RadioException {
      _joinFault = strings.radioNoAnswer;
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Future<void> _tell() async {
    if (_telling) return;
    setState(() => _telling = true);
    HelloOutcome told = HelloOutcome.failed;
    try {
      told = await widget.hello!.send(_app);
    } finally {
      if (mounted) {
        setState(() {
          _telling = false;
          _told = told;
        });
      }
    }
  }

  /// How people get into the list and, where the build allows the transmission, the tap that makes
  /// this radio say its name, with what became of it.
  List<Widget> _peopleHow(StafettColors colors, {required bool started}) {
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final told = _told;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, 0),
        child: Text(strings.peopleHow, key: const Key('people-how'), style: muted),
      ),
      if (started && (widget.hello?.enabled ?? false))
        Padding(
          // A button, not words in a sentence: it is the thing to do when the friend is missing.
          padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
          child: OutlinedButton(
            key: const Key('tell-nearby'),
            onPressed: _telling ? null : _tell,
            child: Text(strings.tellNearby, textAlign: TextAlign.center),
          ),
        ),
      if (told != null && told != HelloOutcome.switchedOff)
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, 0),
          child: Semantics(
            liveRegion: true,
            child: Text(
              helloWords(told),
              key: const Key('told'),
              style: helloFailed(told) ? StafettType.metaBold.copyWith(color: colors.warning) : muted,
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.groups == true ? strings.newGroupChat : strings.newChat)),
      body: RebuildOn(
        streams: [_app.contactsChanged, _app.channelsChanged, _app.statuses],
        builder: _lists,
      ),
    );
  }

  Widget _lists(BuildContext context) {
    final colors = StafettColors.of(context);
    final withPeople = widget.groups != true, withGroups = widget.groups != false;
    final channels = widget.groups == null ? _app.channels.inUse : const <ChannelSlot>[];
    final people = withPeople
        ? ([..._app.knownPeople]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())))
        : const <Contact>[];
    final started = _app.status.isStarted;
    if (!started && channels.isEmpty && people.isEmpty) return _Words(strings.notConnectedNoLists);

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
              decoration: InputDecoration(hintText: strings.searchPeople),
            ),
          ),
        if (narrowed && shownPeople.isEmpty && shownChannels.isEmpty) _Words(strings.nobodyByThatName),
        if (_archived.isNotEmpty) ...[
          _Heading(strings.archivedGroups),
          for (final group in _archived)
            _Pick(group.title, key: Key('archived-${group.id}'), channel: true, onTap: () => _bringBack(group)),
        ],
        // People first in every state. With nobody heard, the sentence on how people appear stands
        // in their place; a search that finds no person shows no empty part.
        if (withPeople && (shownPeople.isNotEmpty || (people.isEmpty && !narrowed))) ...[
          _Heading(strings.people),
          for (final person in shownPeople)
            _Pick(
              person.name,
              clash: namesakes(person, people).isNotEmpty,
              onTap: () => _open(ConversationId.contact(person), person.name),
              onLongPress: () => Navigator.of(context).push(PersonScreen.route(_app, person)),
            ),
          if (!narrowed) ..._peopleHow(colors, started: started),
        ],
        if (shownChannels.isNotEmpty) ...[
          _Heading(strings.channels),
          for (final slot in shownChannels)
            _Pick(slot.name, channel: true, onTap: () => _open(ConversationId.channel(slot), slot.name)),
        ],
        if (started && withGroups) ...[
          _Heading(strings.joinGroup),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s + Space.xs),
            child: Text(strings.joinGroupWhat, style: StafettType.meta.copyWith(color: colors.inkMuted)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Semantics(
                    label: strings.channelNameLabel,
                    child: TextField(
                      key: const Key('channel-name'),
                      controller: _channelName,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _join(),
                      decoration: InputDecoration(hintText: strings.channelNameHint),
                    ),
                  ),
                ),
                const SizedBox(width: Space.s),
                OutlinedButton(onPressed: _joining ? null : _join, child: Text(strings.join)),
              ],
            ),
          ),
          if (fault != null && !_faultIsPrivate)
            Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: Text(fault, key: const Key('join-fault'), style: StafettType.metaBold.copyWith(color: colors.warning)),
          ),
          _Heading(strings.joinPrivate),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s + Space.xs),
            child: Text(
              strings.joinPrivateWhat,
              key: const Key('private-what'),
              style: StafettType.meta.copyWith(color: colors.inkMuted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  label: strings.privateNameLabel,
                  child: TextField(
                    key: const Key('private-name'),
                    controller: _privateName,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(hintText: strings.privateNameHint),
                  ),
                ),
                const SizedBox(height: Space.s),
                Semantics(
                  label: strings.privateKeyLabel,
                  child: TextField(
                    key: const Key('private-key'),
                    controller: _privateKey,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _joinPrivate(),
                    decoration: InputDecoration(hintText: strings.privateKeyHint),
                  ),
                ),
                const SizedBox(height: Space.s),
                OutlinedButton(
                  key: const Key('private-join'),
                  onPressed: _joining ? null : _joinPrivate,
                  child: Text(strings.joinPrivateButton),
                ),
              ],
            ),
          ),
          if (fault != null && _faultIsPrivate)
            Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: Text(fault, key: const Key('join-fault'), style: StafettType.metaBold.copyWith(color: colors.warning)),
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
  const _Pick(this.name, {super.key, required this.onTap, this.onLongPress, this.channel = false, this.clash = false});

  final String name;

  /// Another person has the same name: [NameClashMark] stands beside it.
  final bool clash;
  final VoidCallback onTap;

  /// A person's page, for a person; nothing for a group.
  final VoidCallback? onLongPress;
  final bool channel;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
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
            if (clash) ...[const SizedBox(width: Space.s), const NameClashMark()],
          ],
        ),
      ),
    );
  }
}
