import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_state.dart';
import '../../app/nothing_heard.dart';
import '../../firstrun/nearby_hello.dart';
import '../../radio/channel_list.dart';
import '../../radio/outbox.dart';
import '../../report/outside.dart';
import '../../report/reports.dart';
import '../../store/chat_store.dart';
import '../status_line.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';
import '../widgets/rebuild_on.dart';
import '../widgets/sender_picture.dart';
import 'chat_screen.dart';
import 'new_chat_screen.dart';
import 'report_screen.dart';
import 'ticks_screen.dart';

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
///
/// A person who has chats always sees them. With no radio chosen, or with the chosen one away, the
/// status line says so and one button under it mends it: "Connect your radio" or "Search for
/// radios". Only an app with no radio and no chat shows the welcome instead of the list.
///
/// The three dots are on the list and on the welcome: "My radio" once a radio is chosen, "What the
/// ticks mean", "Report a problem" where there are [reports], and "Licences".
///
/// Two quiet things can stand under the status line. When an earlier run kept a report of
/// something that went wrong: one line that offers to send it, with "Send report" and "No thanks",
/// and either takes the line away for good. And when the radio is connected and has heard no other
/// radio for [NothingHeard.after]: one sentence that says so, with "See where radios are" when the
/// phone's country has a [mapLink] and there is an [outside] to open it. It goes when a radio is heard.
class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({
    super.key,
    required this.app,
    required this.hasRadio,
    this.onPairRadio,
    this.onOpenRadio,
    this.hello,
    this.reports,
    this.outside,
    this.mapLink,
    this.now = DateTime.now,
  });

  final AppState app;
  final bool hasRadio;
  final VoidCallback? onPairRadio;
  final VoidCallback? onOpenRadio;

  /// "Tell people nearby I am here", for "New chat". Null where there is none.
  final NearbyHello? hello;

  /// The kept report and "Report a problem". Null where there are none.
  final Reports? reports;

  /// What opens [mapLink]. Null where nothing does.
  final Outside? outside;

  /// Where the country's own community shows its radios. Null for a country that has no such place.
  final Uri? mapLink;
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

  /// The line about a kept report. Null when there is none.
  Widget? _reportLine() => _report == null
      ? null
      : _ReportWaiting(onSend: () => _answerReport(send: true), onNoThanks: () => _answerReport(send: false));

  /// The sentence about no other radio, once it is time. Null before, and when one is heard.
  Widget? _noRadios() {
    if (!widget.hasRadio || !_nothingHeard.isTime) return null;
    final link = widget.mapLink;
    final outside = widget.outside;
    return _NoRadios(onSeeRadios: link == null || outside == null ? null : () => outside.open(link));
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

  /// A group the radio has already, from the empty list: kept, so that it is in the list from now on.
  Future<void> _openGroup(ChannelSlot slot) async {
    final id = ConversationId.channel(slot);
    await widget.app.store.keepConversation(id, title: slot.name);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(app: widget.app, id: id, title: slot.name, now: widget.now),
      ),
    );
  }

  void _openTicks() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TicksScreen()));
  }

  void _newChat() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => NewChatScreen(app: widget.app, hello: widget.hello)),
    );
  }

  void _openLicences() => showLicensePage(context: context, applicationName: appName);

  /// The three dots. "My radio" is in it once a radio is chosen; the rest is there from the start.
  Widget _menu() => _Menu(
    onOpenRadio: widget.hasRadio ? widget.onOpenRadio : null,
    onOpenTicks: _openTicks,
    onReport: widget.reports == null ? null : () => _openReport(null),
    onOpenLicences: _openLicences,
  );

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // There is no app bar to say it: the phone's own icons are dark on the light paper.
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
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
                      final words = statusWords(
                        widget.app.status,
                        hasRadio: widget.hasRadio,
                        canPair: widget.onPairRadio != null,
                        canOpenRadio: widget.onOpenRadio != null,
                      );
                      return _Header(
                        words,
                        onPairRadio: widget.onPairRadio,
                        onOpenRadio: widget.onOpenRadio,
                        menu: _menu(),
                        noRadios: _noRadios(),
                        report: _reportLine(),
                        // Chats and no radio to send them with: the one way to mend it, as a button.
                        // No radio chosen is the main thing to do, so it is the yellow one. A radio
                        // that is away is looked for by the app itself, so the button is an outline.
                        fix: widget.onPairRadio == null
                            ? null
                            : !widget.hasRadio
                            ? FilledButton(
                                key: const Key('fix-connect'),
                                onPressed: widget.onPairRadio,
                                child: Text(strings.pairRadio),
                              )
                            : words.isFault
                            ? OutlinedButton(
                                key: const Key('fix-search'),
                                onPressed: widget.onPairRadio,
                                child: Text(strings.searchForRadios),
                              )
                            : null,
                      );
                    },
                  ),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      child: rows == null
                          ? const SizedBox.expand()
                          : rows.isEmpty
                          // A radio and no chat: the first thing to do, with the radio's own first
                          // group to write in when it has one. Nothing is joined for the person.
                          ? RebuildOn(
                              streams: [widget.app.channels.changed],
                              builder: (context) {
                                final groups = widget.app.channels.inUse;
                                final first = groups.isEmpty ? null : groups.first;
                                return _Empty(
                                  first == null ? strings.emptyNoChats : strings.emptyWithGroup(first.name),
                                  // Why nobody is here yet, where a newcomer looks for their friend.
                                  more: widget.app.contacts.people.isEmpty ? strings.peopleHow : null,
                                  action: first == null ? null : strings.openGroup(first.name),
                                  onAction: first == null ? null : () => _openGroup(first),
                                );
                              },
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

/// The three dots, where people look for settings and for help: "My radio" once a radio is chosen,
/// "What the ticks mean", and "Licences".
class _Menu extends StatelessWidget {
  const _Menu({required this.onOpenRadio, required this.onOpenTicks, required this.onReport, required this.onOpenLicences});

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
          PopupMenuItem<VoidCallback>(value: onOpenRadio, height: Shape.touch, child: Text(strings.myRadio)),
        PopupMenuItem<VoidCallback>(value: onOpenTicks, height: Shape.touch, child: Text(strings.ticksTitle)),
        if (onReport != null)
          PopupMenuItem<VoidCallback>(value: onReport, height: Shape.touch, child: Text(strings.reportProblem)),
        PopupMenuItem<VoidCallback>(value: onOpenLicences, height: Shape.touch, child: Text(strings.licences)),
      ],
    );
  }
}

final RegExp _lastSpace = RegExp(r' (?=\S+$)');

/// The app's name with the status line under it, and the three dots at the right. All of it but the
/// dots is the status line's tap target.
///
/// The status is a plain line at the size and in the ink of everything else: it is the one thing
/// that says whether a message can travel. A fault is bold, in the warning colour, with the "not
/// sent" disc before it.
class _Header extends StatelessWidget {
  const _Header(
    this.status, {
    required this.onPairRadio,
    required this.onOpenRadio,
    required this.menu,
    this.fix,
    this.noRadios,
    this.report,
  });

  final StatusWords status;
  final VoidCallback? onPairRadio;
  final VoidCallback? onOpenRadio;
  final Widget menu;

  /// The sentence about no other radio, right under the status line it adds to.
  final Widget? noRadios;

  /// The line about a kept report, last in the header.
  final Widget? report;

  /// The one button that mends what the status line says, when a button can.
  final Widget? fix;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final onTap = switch (status.tap) {
      StatusTap.nothing => null,
      StatusTap.pairing => onPairRadio,
      StatusTap.radio => onOpenRadio,
    };
    final fix = this.fix;
    final noRadios = this.noRadios;
    final report = this.report;
    final line = status.isFault
        ? StafettType.bodyBold.copyWith(color: colors.warning)
        : StafettType.body.copyWith(color: colors.ink);
    return DecoratedBox(
      // The rows scroll under the header: the hairline says where it ends.
      decoration: BoxDecoration(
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
                      child: Text(appName, maxLines: 1, style: StafettType.title.copyWith(color: colors.ink)),
                    ),
                    const SizedBox(height: Space.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (status.isFault) ...[
                          const Padding(
                            // Half of what the line is higher than the disc, so the two share a middle.
                            padding: EdgeInsets.only(top: 5),
                            child: ExcludeSemantics(child: DeliveryMark(state: DeliveryState.failed, showWords: false)),
                          ),
                          const SizedBox(width: Space.s),
                        ],
                        Expanded(
                          // Two lines at most: a long line at a large text size is still read whole.
                          child: Text(
                            // The last two words stay together, so that a line that is too long for
                            // the screen does not end in one word alone.
                            status.words.replaceFirst(_lastSpace, '\u00A0'),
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
                ?noRadios,
                if (fix != null) Padding(padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.m), child: fix),
                if (report != null) ...[
                  Divider(height: Shape.hairline, thickness: Shape.hairline, color: colors.divider),
                  report,
                ],
              ],
            ),
            Positioned(top: Space.xs, right: Space.xs, child: menu),
          ],
        ),
      ),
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
                    const ExcludeSemantics(child: CustomPaint(size: Size(_MarkPainter.side, _MarkPainter.side), painter: _MarkPainter())),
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

/// What stands under the status line when the radio is connected and has heard no other radio for
/// a while: one calm sentence in the quiet tone, and under it the words that open the country's own
/// site, when there is one.
class _NoRadios extends StatelessWidget {
  const _NoRadios({required this.onSeeRadios});

  /// Null for a country with no site to show: the sentence then stands alone.
  final VoidCallback? onSeeRadios;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(Space.m, 0, Space.l, onSeeRadios == null ? Space.m : 0),
          child: Text(
            strings.noRadiosHint(NothingHeard.after.inMinutes),
            key: const Key('no-radios'),
            style: StafettType.meta.copyWith(color: colors.inkMuted),
          ),
        ),
        if (onSeeRadios != null)
          Padding(
            // The button's own padding brings the words to the margin.
            padding: const EdgeInsets.only(left: Space.s),
            child: TextButton(key: const Key('see-radios'), onPressed: onSeeRadios, child: Text(strings.seeRadios)),
          ),
      ],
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
          // The buttons' own padding brings the words to the margin.
          padding: const EdgeInsets.only(left: Space.s),
          child: Row(
            children: [
              TextButton(key: const Key('report-send'), onPressed: onSend, child: Text(strings.reportSend)),
              const SizedBox(width: Space.m),
              TextButton(key: const Key('report-no-thanks'), onPressed: onNoThanks, child: Text(strings.reportNoThanks)),
            ],
          ),
        ),
      ],
    );
  }
}

/// The app's own mark, as on its icon: the baton in three legs, yellow on the ink, rising to the
/// right. Drawn from the icon's own points, in both themes alike.
class _MarkPainter extends CustomPainter {
  const _MarkPainter();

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
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(size.width * 0.22)),
      Paint()..color = StafettColors.light.ink,
    );
    final scale = size.width / 72;
    final bar = Paint()..color = StafettColors.light.accent;
    for (final points in _bars) {
      canvas.drawPath(
        Path()..addPolygon([for (final p in points) (p - const Offset(18, 18)) * scale], true),
        bar,
      );
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => false;
}

/// What the list says while it has a radio and no rows: one sentence a little above the middle of
/// the screen, and under it, when the radio has a group already, the button that opens it.
class _Empty extends StatelessWidget {
  const _Empty(this.words, {this.more, this.action, this.onAction});

  final String words;

  /// A second, quieter sentence under the button.
  final String? more;
  final String? action;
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
              OutlinedButton(key: const Key('open-group'), onPressed: onAction, child: Text(action)),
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

/// The round button that opens "New chat": the accent, with a plus drawn in the app's own lines.
class _NewChatButton extends StatelessWidget {
  const _NewChatButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: strings.newChat,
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
/// unread messages has its name, its message and its time in bold; a read row's name is medium.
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
                            // A read row's name is medium, not regular: a name stands out from the line under it.
                            style: (isUnread ? StafettType.bodyBold : StafettType.body.copyWith(fontWeight: StafettType.medium)).copyWith(color: colors.ink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (at != null) ...[
                          const SizedBox(width: Space.s),
                          Text(
                            strings.listTime(at.toLocal(), now, use24Hour: MediaQuery.alwaysUse24HourFormatOf(context)),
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
        ExcludeSemantics(excluding: isProblem, child: DeliveryMark(state: state, showWords: false)),
        const SizedBox(width: Space.s),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                // "Not sent" is a fault: bold, in the warning colour. "May not have arrived" is not
                // one: it stands in the row's own quiet tone, told from the message by its weight.
                if (isProblem)
                  TextSpan(
                    text: '${deliveryWords(state)}. ',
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
