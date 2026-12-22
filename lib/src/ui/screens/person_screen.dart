import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../../app/app_state.dart';
import '../../app/chat.dart';
import '../../app/name_history.dart';
import '../../radio/contact.dart';
import '../../store/chat_store.dart';
import '../../store/person_notes.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/fold.dart';
import '../widgets/name_clash_mark.dart';
import '../widgets/position_map.dart';
import '../widgets/sender_picture.dart';
import '../widgets/swipe_back.dart';
import 'chat_screen.dart';
import 'map_screen.dart';
import 'my_radio_screen.dart' show keyHex, keyInGroups;

/// A person's page (backlog NEWCOMER-APP-19): who they are, as far as the radio knows, and what the
/// person wrote about them on this phone.
///
/// It opens from a tap on a direct chat's top bar, from a long press on a person in "New chat" or on
/// one with no chat yet in People, and from a long press on a sender's name or picture in a group
/// when the radio knows exactly one person by that name.
///
/// From the top: the picture and the name with the star that makes them a favourite, or no longer
/// one (NEWCOMER-APP-49), when they were last heard (the words of a direct chat's
/// top bar), when another person has the same name what that means ([NameClashMark]), "Message" with the name,
/// where they are (three decimals and a small map under them, or that they shared no position), the names
/// their radio had before this one with the day each changed (only when there were any), the notes,
/// and under the fold the whole address of their radio, to copy.
///
/// The rules:
/// - the notes are kept on this phone only ([PersonNotes]), saved at every change, and never sent;
/// - "Message" with the name opens the direct chat in this page's place; opened from that chat, it goes back to it;
/// - the person shown is the radio's contact as it was when the page opened.
class PersonScreen extends StatefulWidget {
  const PersonScreen({super.key, required this.app, required this.person, this.fromChat = false, this.now = DateTime.now});

  final AppState app;
  final Contact person;

  /// Opened from the direct chat with [person]: "Message" with the name goes back to it.
  final bool fromChat;
  final DateTime Function() now;

  /// The page as a route, with the same swipe back as a chat.
  static Route<void> route(AppState app, Contact person, {bool fromChat = false, DateTime Function() now = DateTime.now}) =>
      MaterialPageRoute<void>(
        builder: (_) => SwipeBack(child: PersonScreen(app: app, person: person, fromChat: fromChat, now: now)),
      );

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  final TextEditingController _notes = TextEditingController();
  late final ConversationId _id = ConversationId.contact(widget.person);
  List<StoredMessage> _messages = const [];
  bool _typed = false;
  bool _advanced = false;
  bool _copied = false;
  Future<void> _saving = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final note = await PersonNotes.read(widget.app.store, widget.person.publicKey);
    final messages = await widget.app.store.messages(_id);
    if (!mounted) return;
    setState(() {
      // What was typed before the store answered is not overwritten.
      if (!_typed) _notes.text = note;
      _messages = messages;
    });
  }

  /// Saves the notes, one save at a time, in the order typed.
  void _save(String note) {
    _typed = true;
    final store = widget.app.store, key = widget.person.publicKey;
    _saving = _saving.then((_) => PersonNotes.write(store, key, note));
  }

  Future<void> _messagesTapped() async {
    if (widget.fromChat) {
      Navigator.of(context).pop();
      return;
    }
    final person = widget.person;
    await widget.app.store.keepConversation(_id, title: person.name);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => SwipeBack(child: ChatScreen(app: widget.app, id: _id, title: person.name, now: widget.now)),
      ),
    );
  }

  /// The star by the name: a favourite, or no longer one ([AppState.setFavourite]).
  Future<void> _favouriteTapped() async {
    await widget.app.setFavourite(_id, on: !widget.app.isFavourite(_id));
    if (mounted) setState(() {});
  }

  Future<void> _copyKey(List<int> key) async {
    await Clipboard.setData(ClipboardData(text: keyHex(key)));
    if (mounted) setState(() => _copied = true);
  }

  /// What the page says of a name another person has too: that they do, the name this person had
  /// before, and which of them had the name first.
  String _clashWords(List<Contact> others, List<KeptName> earlier, DateTime now) {
    final before = earlier.isEmpty
        ? strings.personClashNoOther
        : strings.personClashBefore(earlier.first.name, strings.nameDay(earlier.first.lastSeen.toLocal(), now));
    final first = switch (widget.app.names.isOriginal(widget.person, others)) {
      true => strings.personClashFirst,
      false => strings.personClashLater,
      null => strings.personClashSameTime,
    };
    return '${strings.personClash} $before $first';
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final person = widget.person;
    final now = widget.now();
    final heard = Chat.lastHeard(_messages, person, now);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final hasPlace = person.latitude != 0 || person.longitude != 0;
    final place = LatLng(person.latitude, person.longitude);
    final tiles = widget.app.mapTiles;
    final earlier = widget.app.names.earlier(person.publicKey, person.name);
    final others = namesakes(person, widget.app.contacts.people);
    final favourite = widget.app.isFavourite(_id);
    return Scaffold(
      appBar: AppBar(shape: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Space.l),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, 0),
            child: Row(
              children: [
                SenderPicture(name: person.name, size: Shape.pictureProfile),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(person.name, key: const Key('person-name'), style: StafettType.title.copyWith(color: colors.ink)),
                      ),
                      if (heard != null)
                        Text(
                          strings.lastHeard(heard.toLocal(), now, use24Hour: MediaQuery.alwaysUse24HourFormatOf(context)),
                          key: const Key('person-heard'),
                          style: muted,
                        ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('person-favourite'),
                  onPressed: _favouriteTapped,
                  tooltip: favourite ? strings.favouriteRemove : strings.favouriteAdd,
                  isSelected: favourite,
                  icon: Icon(favourite ? Icons.star : Icons.star_border, color: colors.ink),
                ),
              ],
            ),
          ),
          if (others.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(padding: EdgeInsets.only(top: 2), child: NameClashMark()),
                  const SizedBox(width: Space.s),
                  Expanded(child: Text(_clashWords(others, earlier, now), key: const Key('person-clash'), style: body)),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, 0),
            // "Message <name>", the words of the sheet about a group message's writer, as chat apps put it.
            child: FilledButton(
              key: const Key('person-messages'),
              onPressed: _messagesTapped,
              child: Text(strings.messagePerson(person.name), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          _Label(strings.personPlace),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Text(
              hasPlace
                  ? strings.wayPlace(person.latitude.toStringAsFixed(3), person.longitude.toStringAsFixed(3))
                  : strings.personNoPlace,
              key: const Key('person-place'),
              style: body,
            ),
          ),
          // Under the numbers a small map with a pin where they are; a tap opens it the whole screen big.
          if (hasPlace && tiles != null) ...[
            const SizedBox(height: Space.s),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: Semantics(
                button: true,
                label: strings.personMapOpen,
                child: _Framed(
                  child: PlacesMap(
                    key: const Key('person-map'),
                    tiles: tiles,
                    places: [place],
                    onTap: () => Navigator.of(context).push(MapScreen.route(tiles, person.name, [place])),
                  ),
                ),
              ),
            ),
          ],
          if (earlier.isNotEmpty) ...[
            _Label(strings.personEarlierNames),
            for (final name in earlier)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: Text(
                  strings.personEarlierName(name.name, strings.nameDay(name.lastSeen.toLocal(), now)),
                  key: const Key('person-earlier-name'),
                  style: body,
                ),
              ),
          ],
          _Label(strings.personNotes),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: TextField(
              key: const Key('person-notes'),
              controller: _notes,
              onChanged: _save,
              minLines: 3,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: strings.personNotesHint),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, 0),
            child: Text(strings.personNotesWhat, style: muted),
          ),
          const SizedBox(height: Space.m),
          Fold(open: _advanced, onTap: () => setState(() => _advanced = !_advanced)),
          if (_advanced) ...[
            _Label(strings.personAddress),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.l, 0),
              // Every character as wide as the next, so that none is taken for another.
              child: Text(
                keyInGroups(person.publicKey),
                key: const Key('person-key'),
                style: body.copyWith(fontFamily: StafettType.mono),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.m, 0),
              child: Row(
                children: [
                  TextButton(key: const Key('person-copy-key'), onPressed: () => _copyKey(person.publicKey), child: Text(strings.copyKey)),
                  if (_copied) ...[
                    const SizedBox(width: Space.s),
                    Flexible(child: Text(strings.keyCopied, key: const Key('person-key-copied'), style: muted)),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The name of one part of the page: small, bold and muted, as in "New chat".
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

/// The small map's frame: the rule colour round it and the corners of a message bubble, as the
/// repeater owner's map ([PositionMap]).
class _Framed extends StatelessWidget {
  const _Framed({required this.child});

  static const double height = 160;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Shape.bubble),
      side: BorderSide(color: colors.rule, width: Shape.line),
    );
    return Container(
      height: height,
      foregroundDecoration: ShapeDecoration(shape: shape),
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(shape: shape, color: colors.paper),
      child: child,
    );
  }
}
