import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_state.dart';
import '../../app/app_update.dart';
import '../../app/name_history.dart';
import '../../app/nothing_heard.dart';
import '../../firstrun/nearby_hello.dart';
import '../../radio/channel_list.dart';
import '../../radio/contact.dart';
import '../../radio/outbox.dart';
import '../../report/outside.dart';
import '../../report/reports.dart';
import '../../store/chat_store.dart';
import '../status_line.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';
import '../widgets/label_row.dart';
import '../widgets/mute_sheet.dart';
import '../widgets/name_clash_mark.dart';
import '../widgets/rebuild_on.dart';
import '../widgets/sender_picture.dart';
import '../widgets/sheet.dart';
import '../widgets/update_offer.dart';
import 'chat_screen.dart';
import 'new_chat_screen.dart';
import 'person_screen.dart';
import 'repeater_screen.dart';
import 'repeaters_list.dart';
import 'report_screen.dart';
import 'ticks_screen.dart';
import '../widgets/swipe_back.dart';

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

/// The rows whose chat has [typed] in its name, in the order they came. Capital letters and spaces
/// around what was typed make no difference, and nothing typed gives every row.
///
/// Only the name is looked at. What was written in the chats is not: the store has no index that
/// finds a word inside a text, so every letter typed would read every message kept, and a row
/// found that way would also have to show the message that was meant.
List<ConversationRow> rowsNamed(List<ConversationRow> rows, String typed) {
  final wanted = typed.trim().toLowerCase();
  if (wanted.isEmpty) return rows;
  return [
    for (final row in rows)
      if (row.conversation.title.toLowerCase().contains(wanted)) row,
  ];
}

/// The app's first screen, laid out as chat apps lay theirs out: the app's name with the status line
/// under it, the conversations, and on Groups a round "Add a group" button that floats at the lower
/// right.
///
/// People has no button: it lists every person the radio knows and everyone with a chat, and at its
/// top a switch shows only the favourites (a star) or all of them ([AppState.showsFavourites]).
///
/// [hasRadio] is false until a radio was chosen. [onPairRadio] opens the pairing of the first run
/// and [onOpenRadio] opens "Settings"; while either is null, nothing offers it.
///
/// A person who has chats always sees them. The header is the app's name and under it one short
/// line that never wraps: "Connected · 3 relays nearby", "Radio out of reach". The sentence that
/// explains a state is on "Settings", which a tap on the header opens. Only an app with no radio
/// and no chat shows the welcome instead of the list.
///
/// A long press on a row offers the chat's "Mute", which asks for how long ([askMute]), or
/// "Unmute", and "Delete chat": the same two as under the three dots in the chat. On a person with no chat yet it opens their page.
///
/// The three dots are on the list and on the welcome: "Settings" once a radio is chosen, "What the
/// ticks mean", "Report a problem" where there are [reports], and "Licences". On People, while the
/// radio is connected and the build allows it, "Tell people nearby I am here" comes first after
/// "Settings"; People's empty list offers it too.
///
/// Beside the dots, once there is a chat to find: a magnifying glass that turns the header into a
/// field. What is typed narrows the list to the chats with it in their name ([rowsNamed]). The
/// arrow beside the field, and the phone's own way back, end the search and bring every chat back.
///
/// Under the header stands at most one quiet band, the most pressing first ([headerBand]): the way
/// to connect a radio when none is chosen; what to do about a radio that is away, with "Search for
/// radios"; the offer to send the report an earlier run kept, which either answer takes away for
/// good; the groups that found no room on the radio, with "Choose", which offers to archive each
/// (NEWCOMER-APP-55); and, when the radio is connected and has heard no other radio for [NothingHeard.after],
/// one sentence that says so, with "See where relays are" when the phone's country has a [mapLink]
/// and there is an [outside] to open it. The last two can be closed.
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({
    super.key,
    required this.app,
    required this.hasRadio,
    this.onPairRadio,
    this.onOpenRadio,
    this.onOpenRadios,
    this.headerKey,
    this.hello,
    this.reports,
    this.outside,
    this.mapLink,
    this.updates,
    this.onOpenUpdate,
    this.now = DateTime.now,
  });

  final AppState app;
  final bool hasRadio;
  final VoidCallback? onPairRadio;
  final VoidCallback? onOpenRadio;

  /// The list of the owner's radios: what a tap on the header opens in place of "Settings" when there are
  /// several. Null with one.
  final VoidCallback? onOpenRadios;

  /// On the part of the header that is tapped, for the list that unfolds under it.
  final GlobalKey? headerKey;

  /// "Tell people nearby I am here", for "New chat". Null where there is none.
  final NearbyHello? hello;

  /// The kept report and "Report a problem". Null where there are none.
  final Reports? reports;

  /// What opens [mapLink]. Null where nothing does.
  final Outside? outside;

  /// Where the country's own community shows its radios. Null for a country that has no such place.
  final Uri? mapLink;

  /// A newer beta, offered in a toast above the tabs (NEWCOMER-APP-50) that a tap on opens Settings
  /// at the update ([onOpenUpdate]). Without either there is no toast: in tests that are not about it.
  final Updates? updates;
  final VoidCallback? onOpenUpdate;
  final DateTime Function() now;

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  late final StreamSubscription<void> _changes;
  late final StreamSubscription<AppStatus> _statuses;
  late final NothingHeard _nothingHeard = NothingHeard(now: widget.now);
  Timer? _untilHint;
  List<ConversationRow>? _rows;
  int _asked = 0;

  /// The report an earlier run kept, until the person has answered the line about it.
  late String? _report = widget.reports?.waiting;

  /// The search field is open in place of the header's name and line.
  bool _searching = false;
  final TextEditingController _search = TextEditingController();

  /// The tab in view: 0 the groups, 1 the chats with people, 2 the repeaters while
  /// [AppState.showsRepeaters]. They are never mixed in one list.
  /// The app always opens on the groups, where a newcomer's first message goes.
  int _tab = 0;
  final PageController _pages = PageController();

  /// The bands the person has closed. A closed band comes back when what it was about has ended
  /// and happens again.
  final Set<HeaderBand> _hidden = {};

  @override
  void initState() {
    super.initState();
    _changes = widget.app.store.changes.listen((_) => _load());
    _statuses = widget.app.statuses.listen(_look);
    _look(widget.app.status);
    _load();
  }

  @override
  void dispose() {
    _changes.cancel();
    _statuses.cancel();
    _untilHint?.cancel();
    _search.dispose();
    _pages.dispose();
    super.dispose();
  }

  /// Follows the status for the "no other radio" sentence, and comes back when its time is up.
  void _look(AppStatus status) {
    _nothingHeard.look(status);
    _untilHint?.cancel();
    final wait = _nothingHeard.untilTime;
    _untilHint = wait == null
        ? null
        : Timer(wait, () {
            if (!mounted) return;
            setState(() {});
            _look(widget.app.status);
          });
  }

  /// Either answer to the line takes the kept report away for good.
  void _answerReport({required bool send}) {
    final reports = widget.reports;
    final kept = _report;
    if (reports == null || kept == null) return;
    setState(() => _report = null);
    reports.clearWaiting();
    if (send) _openReport(kept);
  }

  void _openReport(String? kept) {
    final reports = widget.reports;
    if (reports == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReportScreen(reports: reports, kept: kept)));
  }

  /// The line about a kept report, for the welcome. Null when there is none.
  Widget? _reportLine() => _report == null
      ? null
      : _ReportWaiting(onSend: () => _answerReport(send: true), onNoThanks: () => _answerReport(send: false));

  /// The foot of the screen: [tabs] with the toast of a newer beta above them, either alone, or
  /// nothing.
  Widget? _foot(Widget? tabs) {
    final updates = widget.updates, open = widget.onOpenUpdate;
    if (updates == null || open == null) return tabs;
    final toast = UpdateToast(key: ObjectKey(updates), updates: updates, onOpen: open);
    if (tabs == null) return SafeArea(top: false, child: toast);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [toast, tabs]);
  }

  /// The radio the band about groups without room was about last ([AppState.noRoomOn]).
  String? _noRoomOn;

  /// The one band under the header, or null: see [headerBand].
  Widget? _band(HeaderWords words) {
    final nothingHeard = _nothingHeard.isTime;
    // What a closed band was about has ended: the next time is a new one, and is said again.
    if (!nothingHeard) _hidden.remove(HeaderBand.noRadios);
    final withoutRoom = widget.app.status.groupsWithoutRoom;
    // The same when it is about another radio.
    if (withoutRoom.isEmpty || widget.app.status.noRoomOn != _noRoomOn) _hidden.remove(HeaderBand.noRoom);
    _noRoomOn = widget.app.status.noRoomOn;
    final band = headerBand(
      hasRadio: widget.hasRadio,
      canPair: widget.onPairRadio != null,
      reportWaiting: _report != null,
      nothingHeard: nothingHeard,
      noRoom: withoutRoom.isNotEmpty,
      hidden: _hidden,
    );
    void hide(HeaderBand band) => setState(() => _hidden.add(band));
    switch (band) {
      case null:
        return null;
      case HeaderBand.connect:
        return _Band(
          strings.bandConnect,
          wordsKey: const Key('band-connect'),
          actions: [_BandAction(strings.pairRadio, key: const Key('fix-connect'), onPressed: widget.onPairRadio!)],
        );
      case HeaderBand.report:
        return _Band(
          strings.reportWaiting,
          wordsKey: const Key('report-waiting'),
          actions: [
            _BandAction(strings.reportSend, key: const Key('report-send'), onPressed: () => _answerReport(send: true)),
            _BandAction(strings.reportNoThanks, key: const Key('report-no-thanks'), onPressed: () => _answerReport(send: false)),
          ],
        );
      case HeaderBand.noRoom:
        return _Band(
          switch (widget.app.status.noRoomOn) {
            null => strings.noRoomBand(withoutRoom.join(', ')),
            final radio => strings.noRoomBandOn(radio, withoutRoom.join(', ')),
          },
          wordsKey: const Key('no-room'),
          actions: [_BandAction(strings.noRoomChoose, key: const Key('no-room-choose'), onPressed: _askNoRoom)],
          onHide: () => hide(HeaderBand.noRoom),
        );
      case HeaderBand.noRadios:
        final link = widget.mapLink;
        final outside = widget.outside;
        return _Band(
          strings.noRadiosHint(NothingHeard.after.inMinutes),
          wordsKey: const Key('no-radios'),
          actions: [
            if (link != null && outside != null)
              _BandAction(strings.seeRadios, key: const Key('see-radios'), onPressed: () => outside.open(link)),
          ],
          onHide: () => hide(HeaderBand.noRadios),
        );
    }
  }

  /// The groups that did not fit on the radio, each with "Archive": an archived group is no longer
  /// put on radios. The sheet follows the list as it shrinks.
  Future<void> _askNoRoom() {
    final app = widget.app;
    final colors = StafettColors.of(context);
    Future<void> archive(String name) async {
      for (final conversation in await app.store.conversations()) {
        if (conversation.id.isChannel && ChannelList.hashtagName(conversation.title) == name) {
          await app.store.setArchived(conversation.id, archived: true);
        }
      }
      await app.copyGroups();
    }

    return showSheet<void>(
      context,
      (sheet) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m),
        child: RebuildOn(
          streams: [app.statuses],
          builder: (_) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(strings.noRoomAsk, style: StafettType.bodyBold.copyWith(color: colors.ink)),
                ),
                const SizedBox(height: Space.s),
                Text(strings.noRoomWhat, style: StafettType.body.copyWith(color: colors.ink)),
                const SizedBox(height: Space.s),
                for (final name in app.groupsWithoutRoom)
                  Row(
                    children: [
                      Expanded(child: Text(name, style: StafettType.bodyBold.copyWith(color: colors.ink))),
                      OutlinedButton(key: Key('no-room-archive-$name'), onPressed: () => archive(name), child: Text(strings.archiveChat)),
                    ],
                  ),
                const SizedBox(height: Space.xs),
                TextButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(strings.noRoomClose)),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Reads the rows of the conversations the lists show (`AppState.lists`). An answer that a later
  /// reading has overtaken is dropped.
  Future<void> _load() async {
    final asked = ++_asked;
    final rows = [for (final row in await loadRows(widget.app.store)) if (widget.app.lists(row.conversation.id, row.conversation.title)) row];
    if (!mounted || asked != _asked) return;
    // The Repeaters tab switched off while in view: Groups instead, and [_tab] follows the page.
    if (_tab == 2 && !widget.app.showsRepeaters && _pages.hasClients) _pages.jumpToPage(0);
    setState(() => _rows = rows);
  }

  /// A tap on a tab: the lists slide, as they do under a finger. With the phone's "remove
  /// animations" on, the other list is there at once.
  void _showTab(int tab) {
    final pages = _pages;
    if (!pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(tab);
    } else {
      pages.animateToPage(tab, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
  }

  /// The Groups tab's list: its rows, or what to do while it has none. An archived group is not
  /// in it: "Add a group" lists it first.
  Widget _groups(List<ConversationRow> all, List<ConversationRow> found) {
    final tabRows = [
      for (final row in all)
        if (row.conversation.id.isChannel && !row.conversation.archived) row,
    ];
    final shown = [
      for (final row in found)
        if (row.conversation.id.isChannel && !row.conversation.archived) row,
    ];
    if (tabRows.isEmpty) {
      // A radio and no group chat: the radio's own first group to write in when it has one.
      // Nothing is joined for the person.
      return RebuildOn(
        streams: [widget.app.channelsChanged],
        builder: (context) {
          final inUse = widget.app.channels.inUse;
          final first = inUse.isEmpty ? null : inUse.first;
          return _Empty(
            first == null ? strings.emptyGroups : strings.emptyGroupsWith(first.name),
            action: first == null ? null : strings.openGroup(first.name),
            onAction: first == null ? null : () => _openGroup(first),
          );
        },
      );
    }
    if (shown.isEmpty) return _noneNamed(const Key('no-group-named'));
    return _rowList(shown, key: const PageStorageKey('groups'), kept: null, floating: widget.hasRadio);
  }

  /// What a search that found nothing says.
  Widget _noneNamed(Key key) => Align(
    alignment: Alignment.topLeft,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.xl, Space.m),
      child: Text(strings.noChatNamed, key: key, style: StafettType.body.copyWith(color: StafettColors.of(context).ink)),
    ),
  );

  /// [shown] as rows. A row whose id is not in [kept] is a person with no chat yet: a tap makes
  /// the chat, and a long press opens their page, as it did in "New chat". Null [kept]: every row
  /// has its chat.
  Widget _rowList(List<ConversationRow> shown, {required Key key, required Set<ConversationId>? kept, required bool floating}) =>
      ListView.builder(
        key: key,
        // The last row can be scrolled clear of the floating button.
        padding: EdgeInsets.only(bottom: floating ? Shape.floating + Space.xl : 0),
        itemCount: shown.length,
        itemBuilder: (context, i) {
          final conversation = shown[i].conversation;
          final isKept = kept?.contains(conversation.id) ?? true;
          return _Row(
            shown[i],
            clash: _clash(conversation.id),
            now: widget.now(),
            onTap: () => _open(conversation, kept: isKept),
            onHold: isKept ? () => _hold(conversation) : () => _openPerson(conversation.id),
          );
        },
      );

  /// Everyone People can list: the chats with people, in the store's order, then each person the
  /// radio knows who has no chat yet, by name. A chat with a room or a repeater is not one of them.
  List<ConversationRow> _everyone(List<ConversationRow> all) {
    final chats = [
      for (final row in all)
        if (!row.conversation.id.isChannel && !_notAPerson(row.conversation.id)) row,
    ];
    final kept = {for (final row in chats) row.conversation.id};
    final more = [
      for (final person in widget.app.knownPeople)
        if (!kept.contains(ConversationId.contact(person)))
          ConversationRow(Conversation(id: ConversationId.contact(person), title: person.name, lastMessageAt: null, unread: 0), null),
    ]..sort((a, b) => a.conversation.title.toLowerCase().compareTo(b.conversation.title.toLowerCase()));
    return [...chats, ...more];
  }

  /// The People tab (NEWCOMER-APP-49): the switch between the favourites and everyone at the top,
  /// and under it the people of the one in view, as the search narrows them.
  Widget _people(List<ConversationRow> all) => RebuildOn(
    streams: [widget.app.contactsChanged, widget.app.statuses],
    builder: (context) {
      final everyone = _everyone(all);
      // Why nobody is here yet, where a newcomer looks for their friend, and the tap that makes the
      // radio say its name so that the friend's radio hears it.
      if (everyone.isEmpty) {
        return _Empty(
          strings.emptyPeople,
          more: strings.peopleHow,
          action: _canTell ? strings.tellNearby : null,
          actionKey: const Key('tell-nearby'),
          onAction: _tell,
        );
      }
      final favourites = widget.app.showsFavourites;
      final listed = favourites ? [for (final row in everyone) if (widget.app.isFavourite(row.conversation.id)) row] : everyone;
      final shown = rowsNamed(listed, _searching ? _search.text : '');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PeopleView(favourites: favourites, onChoose: _choosePeople),
          Expanded(
            child: listed.isEmpty
                ? _Empty(strings.emptyFavourites)
                : shown.isEmpty
                ? _noneNamed(const Key('no-chat-named'))
                : _rowList(
                    shown,
                    key: PageStorageKey(favourites ? 'favourites' : 'people'),
                    kept: {for (final row in all) row.conversation.id},
                    floating: false,
                  ),
          ),
        ],
      );
    },
  );

  /// "Tell people nearby I am here" can be offered: the build allows it ([NearbyHello.enabled]) and
  /// the radio is connected.
  bool get _canTell => (widget.hello?.enabled ?? false) && widget.app.status.isStarted;

  /// "Tell people nearby I am here", from People's empty list or the three dots on People: the radio
  /// says its name once, as in "New chat", and a short note says what became of it. A transmission:
  /// it follows a tap only.
  Future<void> _tell() async {
    if (_telling) return;
    _telling = true;
    final messenger = ScaffoldMessenger.of(context);
    final HelloOutcome told;
    try {
      told = await widget.hello!.send(widget.app);
    } finally {
      _telling = false;
    }
    if (told == HelloOutcome.switchedOff) return;
    // The newest outcome takes the place of an earlier note at once.
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(helloWords(told), key: const Key('told')),
        behavior: SnackBarBehavior.floating,
        elevation: 0,
      ),
    );
  }

  bool _telling = false;

  Future<void> _choosePeople(bool favourites) async {
    await widget.app.setShowsFavourites(favourites);
    if (mounted) setState(() {});
  }

  /// A chat with a contact that is no person's chat radio: a room or a repeater. Those are in the
  /// Repeaters tab, and People lists people only.
  bool _notAPerson(ConversationId id) {
    for (final contact in widget.app.known) {
      if (contact.type != ContactType.chat && ConversationId.contact(contact) == id) return true;
    }
    return false;
  }

  /// The Repeaters tab, which follows the radio's contacts rather than the chats.
  Widget _repeaters() => RebuildOn(
    streams: [widget.app.contactsChanged],
    builder: (context) => RepeatersList(
      contacts: widget.app.known,
      typed: _searching ? _search.text : '',
      now: widget.now(),
      onTap: _openRepeater,
    ),
  );

  void _openRepeater(Contact contact) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SwipeBack(child: RepeaterScreen(app: widget.app, contact: contact, now: widget.now))),
    );
  }

  /// Whether the person of a chat has a name another person the radio knows has too.
  bool _clash(ConversationId id) {
    if (id.isChannel) return false;
    final people = widget.app.knownPeople;
    for (final person in people) {
      if (ConversationId.contact(person) == id) return namesakes(person, people).isNotEmpty;
    }
    return false;
  }

  /// What a long press on a row offers, as in every chat app: the chat's own "Mute" or "Unmute" and
  /// "Delete chat", the same as under the three dots in the chat. A deleted group leaves the radios too.
  void _hold(Conversation conversation) {
    final colors = StafettColors.of(context);
    final id = conversation.id;
    showSheet<void>(
      context,
      (sheet) => SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SenderPicture(name: conversation.title, size: Shape.pictureLarge, channel: id.isChannel),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Text(
                    conversation.title,
                    key: const Key('row-sheet-name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: StafettType.bodyBold.copyWith(color: colors.ink),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.m),
            OutlinedButton(
              key: const Key('row-mute'),
              onPressed: () {
                Navigator.of(sheet).pop();
                if (conversation.muted) {
                  widget.app.store.setMuted(id, muted: false);
                } else {
                  askMute(context, store: widget.app.store, id: id, now: widget.now);
                }
              },
              child: Text(conversation.muted ? strings.unmute : strings.mute),
            ),
            const SizedBox(height: Space.xs),
            OutlinedButton(
              key: const Key('row-delete'),
              onPressed: () async {
                Navigator.of(sheet).pop();
                if (!await askDeleteChat(context, group: id.isChannel)) return;
                await widget.app.deleteChat(id);
              },
              child: Text(strings.deleteChat),
            ),
            const SizedBox(height: Space.xs),
            TextButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(strings.cancel)),
          ],
        ),
      ),
    );
  }

  void _openPerson(ConversationId id) {
    for (final person in widget.app.knownPeople) {
      if (ConversationId.contact(person) == id) {
        Navigator.of(context).push(PersonScreen.route(widget.app, person, now: widget.now));
        return;
      }
    }
  }

  /// Opens the chat. A person with no chat yet gets one first, as "New chat" gives one.
  Future<void> _open(Conversation conversation, {bool kept = true}) async {
    if (!kept) await widget.app.store.keepConversation(conversation.id, title: conversation.title);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwipeBack(child: ChatScreen(app: widget.app, id: conversation.id, title: conversation.title, now: widget.now)),
      ),
    );
  }

  /// A group the radio has already, from the empty list: kept, and no longer archived, so that it is
  /// in the list from now on.
  Future<void> _openGroup(ChannelSlot slot) async {
    final id = ConversationId.channel(slot);
    await widget.app.store.keepConversation(id, title: slot.name);
    await widget.app.store.setArchived(id, archived: false);
    widget.app.shareGroups();
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwipeBack(child: ChatScreen(app: widget.app, id: id, title: slot.name, now: widget.now)),
      ),
    );
  }

  void _openTicks() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TicksScreen()));
  }

  void _newChat() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => NewChatScreen(app: widget.app, hello: widget.hello, groups: true)),
    );
  }

  /// Ends the search: the field goes, and every chat is back.
  void _closeSearch() => setState(() {
    _searching = false;
    _search.clear();
  });

  void _openLicences() => showLicensePage(context: context, applicationName: appName);

  /// The three dots. "Settings" is in it once a radio is chosen; the rest is there from the start.
  Widget _menu() => _Menu(
    onTell: _tab == 1 && _canTell ? _tell : null,
    onOpenRadio: widget.hasRadio ? widget.onOpenRadio : null,
    onOpenTicks: _openTicks,
    onReport: widget.reports == null ? null : () => _openReport(null),
    onOpenLicences: _openLicences,
  );

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final found = rows == null ? null : rowsNamed(rows, _searching ? _search.text : '');
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // There is no app bar to say it: the phone's own icons are dark on the light paper.
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      // The phone's way back ends a search before it leaves the app.
      child: PopScope(
        canPop: !_searching,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _closeSearch();
        },
        child: Scaffold(
        // Nothing yet, not even a radio: the welcome, which is all of the screen.
        body: !widget.hasRadio && rows != null && rows.isEmpty
            ? _Welcome(onPairRadio: widget.onPairRadio, menu: _menu(), report: _reportLine())
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StreamBuilder<AppStatus>(
                    stream: widget.app.statuses,
                    initialData: widget.app.status,
                    builder: (context, status) {
                      _nothingHeard.look(widget.app.status);
                      final words = headerWords(
                        widget.app.status,
                        hasRadio: widget.hasRadio,
                        canPair: widget.onPairRadio != null,
                        canOpenRadio: widget.onOpenRadio != null,
                      );
                      return _Header(
                        words,
                        tint: headerTint(widget.app.status, hasRadio: widget.hasRadio),
                        onPairRadio: widget.onPairRadio,
                        onOpenRadio: widget.onOpenRadios ?? widget.onOpenRadio,
                        unfolds: widget.onOpenRadios != null,
                        tapKey: widget.headerKey,
                        menu: _menu(),
                        band: _band(words),
                        // Nothing to find until there is a chat, or on the Repeaters tab a repeater.
                        onSearch: rows == null ||
                                switch (_tab) {
                                  2 => widget.app.known.every((c) => !isListedAsRepeater(c)),
                                  1 => _everyone(rows).isEmpty,
                                  _ => rows.isEmpty,
                                }
                            ? null
                            : () => setState(() => _searching = true),
                        search: _searching ? _search : null,
                        onSearchChanged: () => setState(() {}),
                        onSearchClosed: _closeSearch,
                      );
                    },
                  ),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      child: rows == null
                          ? const SizedBox.expand()
                          // People and groups, each a list of its own. A finger anywhere on a list
                          // slides to the other.
                          : PageView(
                              key: const Key('tabs-view'),
                              controller: _pages,
                              onPageChanged: (tab) => setState(() => _tab = tab),
                              children: [
                                _groups(rows, found!),
                                _people(rows),
                                if (widget.app.showsRepeaters) _repeaters(),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
        // A newer beta: a toast just above the tabs, which the button stands above in turn.
        bottomNavigationBar: _foot(
          !widget.hasRadio && rows != null && rows.isEmpty || rows == null
              ? null
              : _Tabs(
                  tab: _tab,
                  repeaters: widget.app.showsRepeaters,
                  unread: [
                    for (final groups in [true, false])
                      rows.any((row) => row.conversation.id.isChannel == groups && row.conversation.unread > 0 && !row.conversation.muted),
                    false,
                  ],
                  onTab: _showTab,
                ),
        ),
        // The button is there at once: nothing grows into place.
        floatingActionButtonAnimator: FloatingActionButtonAnimator.noAnimation,
        // Only Groups has the button: People lists everyone the radio knows (NEWCOMER-APP-49), and a
        // repeater is added by the radio when it hears one.
        floatingActionButton: widget.hasRadio && _tab == 0 ? _NewChatButton(onPressed: _newChat) : null,
        ),
      ),
    );
  }
}

/// The tabs at the foot of the list: "Groups", "People" and, once switched on, "Repeaters". The one in view has its picture on
/// a pill in the accent and its name in bold. A tab with a new message in a chat that is not muted
/// has a dot at its picture, so that a message in the other list is not missed.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.tab, required this.repeaters, required this.unread, required this.onTab});

  final int tab;

  /// Whether "Repeaters" is there ([AppState.showsRepeaters]).
  final bool repeaters;

  /// For each tab: whether a chat in it has a new message.
  final List<bool> unread;
  final ValueChanged<int> onTab;

  static const double dot = 10;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final names = [strings.tabGroups, strings.tabPeople, strings.tabRepeaters];
    const pictures = [Icons.group, Icons.person, Icons.cell_tower];
    return DecoratedBox(
      key: const Key('tabs'),
      decoration: BoxDecoration(
        color: colors.paper,
        border: Border(top: BorderSide(color: colors.divider, width: Shape.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (final i in [0, 1, if (repeaters) 2])
              Expanded(
                child: Semantics(
                  container: true,
                  button: true,
                  selected: tab == i,
                  label: unread[i] ? strings.tabUnread(names[i]) : names[i],
                  excludeSemantics: true,
                  onTap: () => onTab(i),
                  child: InkWell(
                    key: Key('tab-$i'),
                    onTap: () => onTab(i),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: Shape.touch + Space.s),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.s),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                DecoratedBox(
                                  decoration: ShapeDecoration(
                                    color: tab == i ? colors.accent : null,
                                    shape: StadiumBorder(
                                      side: tab == i ? BorderSide(color: colors.accentEdge, width: Shape.line) : BorderSide.none,
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: Space.l - Space.xs, vertical: Space.xs),
                                    child: Icon(pictures[i], size: 24, color: tab == i ? colors.onAccent : colors.inkMuted),
                                  ),
                                ),
                                if (unread[i])
                                  Positioned(
                                    top: -2,
                                    right: Space.s,
                                    child: Container(
                                      key: Key('tab-dot-$i'),
                                      width: dot,
                                      height: dot,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: colors.ink,
                                        border: Border.all(color: colors.paper, width: Shape.line),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: Space.xs),
                            // With three tabs and the phone's largest text the longest name is drawn smaller, not cut.
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                names[i],
                                maxLines: 1,
                                style: (tab == i ? StafettType.metaBold : StafettType.meta).copyWith(
                                  color: tab == i ? colors.ink : colors.inkMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The three dots, where people look for settings and for help: "Settings" once a radio is chosen,
/// "Tell people nearby I am here" on People, "What the ticks mean", and "Licences".
class _Menu extends StatelessWidget {
  const _Menu({required this.onOpenRadio, required this.onOpenTicks, required this.onReport, required this.onOpenLicences, this.onTell});

  /// "Tell people nearby I am here", on People only. Null where it is not offered.
  final VoidCallback? onTell;

  /// Null while there is no radio to show.
  final VoidCallback? onOpenRadio;
  final VoidCallback onOpenTicks;

  /// Null where there is nothing to report with.
  final VoidCallback? onReport;
  final VoidCallback onOpenLicences;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<VoidCallback>(
      key: const Key('menu'),
      tooltip: strings.more,
      icon: const Icon(Icons.more_vert),
      popUpAnimationStyle: AnimationStyle.noAnimation,
      // Under the dots, so that they stay in view while the menu is open.
      position: PopupMenuPosition.under,
      menuPadding: EdgeInsets.zero,
      // A pressed entry stays inside the menu's round corners.
      clipBehavior: Clip.antiAlias,
      onSelected: (open) => open(),
      itemBuilder: (_) => [
        if (onOpenRadio != null)
          PopupMenuItem<VoidCallback>(value: onOpenRadio, height: Shape.touch, padding: Shape.menuEntry, child: Text(strings.myRadio)),
        if (onTell != null)
          PopupMenuItem<VoidCallback>(key: const Key('menu-tell-nearby'), value: onTell, height: Shape.touch, padding: Shape.menuEntry, child: Text(strings.tellNearby)),
        PopupMenuItem<VoidCallback>(value: onOpenTicks, height: Shape.touch, padding: Shape.menuEntry, child: Text(strings.ticksTitle)),
        if (onReport != null)
          PopupMenuItem<VoidCallback>(value: onReport, height: Shape.touch, padding: Shape.menuEntry, child: Text(strings.reportProblem)),
        PopupMenuItem<VoidCallback>(value: onOpenLicences, height: Shape.touch, padding: Shape.menuEntry, child: Text(strings.licences)),
      ],
    );
  }
}

/// The app's name with one short line under it, and the three dots at the right. All of it but the
/// dots is one tap target.
///
/// The line is a few words that say whether a message can travel, at the size and in the ink of
/// everything else. It never wraps: where "Tap to fix" has no room after the words it is left out,
/// and a line that is still too long ends in three dots. A fault is bold, in the warning colour,
/// with the "not sent" disc before it. Under the line stands at most one quiet [band].
class _Header extends StatelessWidget {
  const _Header(
    this.status, {
    required this.tint,
    required this.onPairRadio,
    required this.onOpenRadio,
    this.unfolds = false,
    this.tapKey,
    required this.menu,
    this.band,
    this.onSearch,
    this.search,
    this.onSearchChanged,
    this.onSearchClosed,
  });

  final HeaderWords status;

  /// The state of the link as the colour the name and the line stand on: red not connected, yellow
  /// connecting, green connected. None while the search is open.
  final HeaderTint tint;
  final VoidCallback? onPairRadio;
  final VoidCallback? onOpenRadio;

  /// [onOpenRadio] unfolds a list under the header: an arrow says so.
  final bool unfolds;
  final Key? tapKey;
  final Widget menu;

  /// The one band, right under the line it adds to.
  final Widget? band;

  /// Opens the search. Null while there is no chat to find: the magnifying glass is not there then.
  final VoidCallback? onSearch;

  /// What is typed in the search, while it is open: the field then stands in place of the name
  /// and the line, as high as the two, so that the chats under it do not move.
  final TextEditingController? search;
  final VoidCallback? onSearchChanged;
  final VoidCallback? onSearchClosed;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final onTap = switch (status.tap) {
      StatusTap.nothing => null,
      StatusTap.pairing => onPairRadio,
      StatusTap.radio => onOpenRadio,
    };
    final line = status.isFault
        ? StafettType.bodyBold.copyWith(color: colors.warning)
        : StafettType.body.copyWith(color: colors.ink);
    final search = this.search;
    final onSearch = this.onSearch;
    final scaler = MediaQuery.textScalerOf(context);
    // The name's line, the gap, and the status line: what the search field stands in place of.
    final nameAndLine = scaler.scale(30) + Space.xs + scaler.scale(26);
    return DecoratedBox(
      key: const Key('header'),
      // The rows scroll under the header: the hairline says where it ends.
      decoration: BoxDecoration(
        color: search != null
            ? null
            : switch (tint) {
                HeaderTint.off => colors.headerOff,
                HeaderTint.connecting => colors.headerConnecting,
                HeaderTint.connected => colors.headerConnected,
              },
        border: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline)),
      ),
      child: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (search != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.xs, Space.m, Space.m, Space.s + Space.xs),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: nameAndLine),
                      child: Row(
                        children: [
                          IconButton(
                            key: const Key('search-close'),
                            onPressed: onSearchClosed,
                            tooltip: strings.searchClose,
                            icon: const Icon(Icons.arrow_back),
                          ),
                          Expanded(
                            child: TextField(
                              key: const Key('chat-search'),
                              controller: search,
                              autofocus: true,
                              autocorrect: false,
                              textInputAction: TextInputAction.search,
                              onChanged: (_) => onSearchChanged?.call(),
                              decoration: InputDecoration(hintText: strings.searchChats),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                InkWell(
                  key: tapKey,
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.s + Space.xs),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(appName, maxLines: 1, style: StafettType.title.copyWith(color: colors.ink)),
                        ),
                        const SizedBox(height: Space.xs),
                        Row(
                          children: [
                            if (status.isFault) ...[
                              const ExcludeSemantics(child: DeliveryMark.fault()),
                              const SizedBox(width: Space.s),
                            ],
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, box) => Text(
                                  // Measured in the typeface the line is drawn in, which the style alone does not name.
                                  headerLine(status, DefaultTextStyle.of(context).style.merge(line), MediaQuery.textScalerOf(context), box.maxWidth),
                                  key: const Key('status-line'),
                                  style: line,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            if (unfolds && status.tap == StatusTap.radio)
                              ExcludeSemantics(child: Icon(Icons.expand_more, key: const Key('header-unfolds'), color: colors.ink)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                // While a chat is looked for, nothing else asks for attention.
                if (search == null) ?band,
              ],
            ),
            if (search == null)
              Positioned(
                top: Space.xs,
                right: Space.xs,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onSearch != null)
                      IconButton(
                        key: const Key('search'),
                        onPressed: onSearch,
                        tooltip: strings.searchChats,
                        icon: const Icon(Icons.search),
                      ),
                    menu,
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the header's line says in [width]: the words with "Tap to fix" after them where both fit on
/// one line in [style] at the phone's text size, else the words alone.
String headerLine(HeaderWords status, TextStyle style, TextScaler scaler, double width) {
  if (status.more == null) return status.words;
  final whole = TextPainter(
    text: TextSpan(text: status.withMore, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final fits = whole.width <= width;
  whole.dispose();
  return fits ? status.withMore : status.words;
}

/// The one quiet thing under the header: a sentence on the tone of a field, the words to tap under
/// it, and a cross at the right where it can be closed. No colour and no box: it says something
/// once and is in nobody's way.
class _Band extends StatelessWidget {
  const _Band(this.words, {required this.wordsKey, required this.actions, this.onHide});

  final String words;
  final Key wordsKey;
  final List<Widget> actions;

  /// Null for a band that stays until what it is about is done.
  final VoidCallback? onHide;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final onHide = this.onHide;
    return ColoredBox(
      key: const Key('band'),
      color: colors.surface,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(Space.m, Space.m, onHide == null ? Space.m : 0, actions.isEmpty ? Space.m : 0),
                  child: Text(words, key: wordsKey, style: StafettType.meta.copyWith(color: colors.ink)),
                ),
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.s, Space.m),
                    child: Wrap(spacing: Space.s, runSpacing: Space.s, children: actions),
                  ),
              ],
            ),
          ),
          if (onHide != null)
            IconButton(key: const Key('band-hide'), onPressed: onHide, tooltip: strings.bandHide, icon: const Icon(Icons.close)),
        ],
      ),
    );
  }
}

/// A thing to do in a band: a small pill with an outline, at the size of the sentence it stands under.
class _BandAction extends StatelessWidget {
  const _BandAction(this.words, {super.key, required this.onPressed});

  final String words;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: ButtonStyle(
        // Lower than the screen's main buttons, and still a full touch target.
        minimumSize: const WidgetStatePropertyAll(Size(0, Shape.pill)),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.m)),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.bodySmall!.copyWith(fontWeight: StafettType.bold)),
      ),
      child: Text(words),
    );
  }
}

/// The first screen while there is no radio and no chat: the app's mark and name, one sentence on
/// what it does, and the one button. As the welcome of a chat app: nothing to read through, and no
/// list of features.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.onPairRadio, required this.menu, this.report});

  final VoidCallback? onPairRadio;

  /// The line about a kept report, under the three dots.
  final Widget? report;

  /// The three dots, at the top right: the licences are reachable before a radio is chosen.
  final Widget menu;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: Space.xs, right: Space.xs),
            child: Align(alignment: Alignment.centerRight, child: menu),
          ),
          ?report,
          Expanded(
            child: Align(
              // A little above the middle, where the eye rests on a tall screen.
              alignment: const Alignment(0, -0.25),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: Space.xl, vertical: Space.l),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: CustomPaint(
                        key: const Key('welcome-mark'),
                        size: const Size(_MarkPainter.side, _MarkPainter.side),
                        // By night the ink tile is as dark as the paper: a thin edge in the colour of
                        // a control's outline keeps it a tile, and not three bars adrift.
                        painter: _MarkPainter(
                          edge: Theme.of(context).brightness == Brightness.dark ? colors.rule : null,
                          // By night the bars are the lighter bronze, as every yellow is.
                          bar: Theme.of(context).brightness == Brightness.dark ? colors.accentEdge : colors.accent,
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.l),
                    Semantics(
                      header: true,
                      child: Text(appName, style: StafettType.display.copyWith(color: colors.ink)),
                    ),
                    const SizedBox(height: Space.m),
                    Text(
                      strings.welcome,
                      key: const Key('welcome'),
                      textAlign: TextAlign.center,
                      style: StafettType.body.copyWith(color: colors.ink),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (onPairRadio != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.m),
                    child: Text(
                      strings.welcomeReady,
                      textAlign: TextAlign.center,
                      // The one instruction on the screen: in ink, not muted.
                      style: StafettType.meta.copyWith(color: colors.ink),
                    ),
                  ),
                  FilledButton(onPressed: onPairRadio, child: Text(strings.pairRadio)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The one line after Stafett stopped working: what happened as a question, and the two answers.
/// Quiet: plain words at the size of the rest, no colour, no box.
class _ReportWaiting extends StatelessWidget {
  const _ReportWaiting({required this.onSend, required this.onNoThanks});

  final VoidCallback onSend;
  final VoidCallback onNoThanks;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.l, 0),
          child: Text(strings.reportWaiting, key: const Key('report-waiting'), style: StafettType.body.copyWith(color: colors.ink)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
          child: Wrap(
            spacing: Space.s,
            runSpacing: Space.s,
            children: [
              _BandAction(strings.reportSend, key: const Key('report-send'), onPressed: onSend),
              _BandAction(strings.reportNoThanks, key: const Key('report-no-thanks'), onPressed: onNoThanks),
            ],
          ),
        ),
      ],
    );
  }
}

/// The app's own mark, as on its icon: the baton in three legs, yellow on the ink, rising to the
/// right. Drawn from the icon's own points, in both themes alike, with an [edge] around the tile
/// where the paper is as dark as the tile.
class _MarkPainter extends CustomPainter {
  const _MarkPainter({this.edge, required this.bar});

  /// The colour of the three bars.
  final Color bar;

  /// The colour of a thin line around the tile. Null for none.
  final Color? edge;

  static const double side = 88;

  /// The three bars in the icon's 108 grid, of which the icon shows the middle 72.
  static const List<List<Offset>> _bars = [
    [Offset(28.37, 72.21), Offset(40.74, 59.83), Offset(48.17, 67.26), Offset(35.79, 79.63)],
    [Offset(44.10, 56.47), Offset(56.47, 44.10), Offset(63.90, 51.53), Offset(51.53, 63.90)],
    [Offset(59.83, 40.74), Offset(72.21, 28.37), Offset(79.63, 35.79), Offset(67.26, 48.17)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final tile = RRect.fromRectAndRadius(box, Radius.circular(size.width * 0.22));
    canvas.drawRRect(tile, Paint()..color = StafettColors.light.ink);
    final edge = this.edge;
    if (edge != null) {
      // Inside the tile's own outline, so that the tile is as large with the line as without.
      canvas.drawRRect(
        tile.deflate(Shape.line / 2),
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = Shape.line,
      );
    }
    final scale = size.width / 72;
    final bar = Paint()..color = this.bar;
    for (final points in _bars) {
      canvas.drawPath(
        Path()..addPolygon([for (final p in points) (p - const Offset(18, 18)) * scale], true),
        bar,
      );
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.edge != edge || old.bar != bar;
}

/// What the list says while it has a radio and no rows: one sentence a little above the middle of
/// the screen, and under it, when the radio has a group already, the button that opens it.
class _Empty extends StatelessWidget {
  const _Empty(this.words, {this.more, this.action, this.actionKey = const Key('open-group'), this.onAction});

  final String words;

  /// A second, quieter sentence under the button.
  final String? more;
  final String? action;
  final Key actionKey;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final action = this.action;
    final more = this.more;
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
            if (action != null) ...[
              const SizedBox(height: Space.l),
              // An outline: the yellow on this screen is the plus.
              OutlinedButton(key: actionKey, onPressed: onAction, child: Text(action)),
            ],
            if (more != null) ...[
              const SizedBox(height: Space.l),
              Text(
                more,
                key: const Key('people-how'),
                textAlign: TextAlign.center,
                style: StafettType.meta.copyWith(color: StafettColors.of(context).inkMuted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The switch at the top of People between the favourites (a star) and everyone ("All"): two halves
/// in one outline, round at both ends as the app's buttons are. The half in view is filled with the
/// accent, as the picture of the tab in view is.
class _PeopleView extends StatelessWidget {
  const _PeopleView({required this.favourites, required this.onChoose});

  final bool favourites;
  final ValueChanged<bool> onChoose;

  /// The least width of one half.
  static const double half = 72;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    Widget part(bool forFavourites, String label, Widget Function(Color) child) {
      final chosen = favourites == forFavourites;
      return Semantics(
        container: true,
        button: true,
        selected: chosen,
        label: label,
        excludeSemantics: true,
        onTap: () => onChoose(forFavourites),
        child: InkWell(
          key: Key(forFavourites ? 'people-favourites' : 'people-all'),
          customBorder: const StadiumBorder(),
          onTap: () => onChoose(forFavourites),
          child: Container(
            constraints: const BoxConstraints(minWidth: half, minHeight: Shape.pill),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            decoration: ShapeDecoration(
              color: chosen ? colors.accent : null,
              shape: StadiumBorder(side: chosen ? BorderSide(color: colors.accentEdge, width: Shape.line) : BorderSide.none),
            ),
            child: child(chosen ? colors.onAccent : colors.inkMuted),
          ),
        ),
      );
    }

    return Padding(
      // The space above and under it makes up the touch target.
      padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
      child: Align(
        alignment: Alignment.centerLeft,
        child: DecoratedBox(
          decoration: ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: colors.rule, width: Shape.line))),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              part(true, strings.peopleFavourites, (color) => Icon(Icons.star, size: 24, color: color)),
              part(
                false,
                strings.peopleAll,
                (color) => Text(strings.peopleAll, maxLines: 1, style: (favourites ? StafettType.meta : StafettType.metaBold).copyWith(color: color)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The round button on the Groups tab that opens "Add a group": the accent, with a plus drawn in
/// the app's own lines.
class _NewChatButton extends StatelessWidget {
  const _NewChatButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: strings.newGroupChat,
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
/// and under them the latest message in one line with the unread count at its right, and before
/// that the small mark of a chat that is muted. A row with
/// unread messages has its name, its message and its time in bold; a read row's name is medium.
///
/// There is no line between rows: the pictures mark where each row starts.
class _Row extends StatelessWidget {
  const _Row(this.row, {required this.now, required this.onTap, required this.onHold, this.clash = false});

  final ConversationRow row;

  /// Another person has the chat's name: [NameClashMark] stands beside it.
  final bool clash;
  final DateTime now;
  final VoidCallback onTap;

  /// A long press: "Mute" and "Delete chat", or for a person with no chat yet their page.
  final VoidCallback onHold;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final conversation = row.conversation;
    final at = conversation.lastMessageAt;
    final unread = conversation.unread;
    final isUnread = unread > 0;
    // Beside the name, the time would leave a long name too little room at the phone's largest text sizes.
    final under = labelsStacked(context);
    final time = at == null
        ? null
        : Text(
            strings.listTime(at.toLocal(), now, use24Hour: MediaQuery.alwaysUse24HourFormatOf(context)),
            maxLines: 1,
            style: isUnread
                ? StafettType.metaBold.copyWith(color: colors.ink)
                : StafettType.meta.copyWith(color: colors.inkMuted),
          );
    return InkWell(
      onTap: onTap,
      onLongPress: onHold,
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
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                            // A read row's name is medium, not regular: a name stands out from the line under it.
                            style: (isUnread ? StafettType.bodyBold : StafettType.body.copyWith(fontWeight: StafettType.medium)).copyWith(color: colors.ink),
                            maxLines: under ? 3 : 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (clash) ...[const SizedBox(width: Space.s), const NameClashMark()],
                        if (time != null && !under) ...[const SizedBox(width: Space.s), time],
                      ],
                    ),
                    if (time != null && under) time,
                    const SizedBox(height: Space.xs),
                    // The latest message, and the unread count under the time. As high as the count's
                    // disc on every row, so that rows with one-line names are the same height.
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: Shape.badge),
                      child: Row(
                        children: [
                          Expanded(child: _Preview(row.latest, unread: isUnread, group: conversation.id.isChannel)),
                          if (conversation.muted) ...[const SizedBox(width: Space.s), const MutedMark()],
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
  const _Preview(this.message, {required this.unread, required this.group});

  final StoredMessage? message;
  final bool unread;

  /// Whether the conversation is a group: its ticks are a group's.
  final bool group;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final message = this.message;
    final style = unread
        ? StafettType.metaBold.copyWith(color: colors.ink)
        : StafettType.meta.copyWith(color: colors.inkMuted);
    if (message == null) return Text(strings.noMessagesYet, style: style, maxLines: 1);
    final state = message.state;
    if (!message.outgoing || state == null) {
      final name = message.senderName;
      return Text(
        name == null ? message.text : strings.fromSender(name, message.text),
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    final isProblem = state == DeliveryState.failed || state == DeliveryState.notConfirmed;
    return Row(
      children: [
        ExcludeSemantics(excluding: isProblem, child: DeliveryMark(state: state, group: group, showWords: false)),
        const SizedBox(width: Space.s),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                // "Not sent" is a fault: bold, in the warning colour. "May not have arrived" is not
                // one: it stands in the row's own quiet tone, told from the message by its weight.
                if (isProblem)
                  TextSpan(
                    text: '${deliveryWords(state, group: group)}. ',
                    style: StafettType.metaBold.copyWith(
                      color: state == DeliveryState.failed ? colors.warning : colors.inkMuted,
                    ),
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
      label: strings.unread(count),
      child: ExcludeSemantics(
        child: Container(
          key: const Key('unread'),
          constraints: const BoxConstraints(minWidth: Shape.badge, minHeight: Shape.badge),
          // Between the scale's 4 and 8: with 8 one digit is an oval, with 4 two digits touch the round ends.
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: ShapeDecoration(color: colors.accent, shape: const StadiumBorder()),
          child: Text(strings.unreadBadge(count), style: StafettType.metaBold.copyWith(color: colors.onAccent, height: 1)),
        ),
      ),
    );
  }
}
