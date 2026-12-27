import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../firstrun/kept_radio.dart';
import '../../firstrun/own_radios.dart';
import '../../link/link.dart';
import '../../radio/preset.dart';
import '../../scope/scope_engine.dart';
import '../status_line.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/rebuild_on.dart';
import '../widgets/sheet.dart';

/// What [radio] is called: its own name, or while it is away what the list of radios called it.
String ownRadioName(OwnRadio radio) {
  final name = (radio.parts.session.selfInfo?.name ?? radio.kept?.name ?? '').trim();
  return name.isEmpty ? strings.settingsRadio : name;
}

/// What a row says about its radio, and whether it is the one that sends now.
({String words, bool isFault, bool inUse}) ownRadioState(AppState app, OwnRadio radio) {
  final link = radio.link;
  if (link.state == LinkState.connecting || link.state == LinkState.connected && !radio.parts.session.isStarted) {
    return (words: strings.headConnecting, isFault: false, inUse: false);
  }
  if (link.state == LinkState.connected) {
    final inUse = identical(radio.parts, app.radioInUse);
    if (!inUse) return (words: strings.radioReady, isFault: false, inUse: false);
    // Only when another would be in use but for the alarm.
    final kept = app.alarmStays && app.radios.takeWhile((other) => other != radio.parts).any((other) => other.session.isStarted);
    return (words: kept ? strings.radioInUseAlarm : strings.radioInUse, isFault: false, inUse: true);
  }
  final off = headerWords(
    AppStatus(link: link.state, fault: link.fault, radioName: null, scope: app.scope.choice, repeatersHeard: 0, heldByYou: app.heldByYou),
    hasRadio: true,
  );
  return (words: off.words, isFault: off.isFault, inUse: false);
}

/// How [radio] is set otherwise than [firstRadio], the first of the owner's radios: what differs, written for each of the two, and
/// whether they may then not hear the same radios. Null when they agree, and while one of them has not
/// answered.
///
/// The coding rate alone keeps nobody from hearing: it is written in every message's header. A region is compared
/// only where [radio] learned its own, or was left to: what the owner chose is set on all, and any other radio
/// takes the region over with the turn to send.
({List<String> here, List<String> there, bool apart})? ownRadioDiffers(OwnRadio firstRadio, OwnRadio radio) {
  final first = firstRadio.parts, own = radio.parts;
  final a = first.session.selfInfo, b = own.session.selfInfo;
  if (a == null || b == null) return null;
  final there = RadioParameters.of(a), here = RadioParameters.of(b);
  final settings = here.differsFrom(there);
  final regions = (here: own.scope.choice, there: first.scope.choice);
  final region =
      own.scope.radioWasRead &&
      first.scope.radioWasRead &&
      (regions.here.source == ScopeSource.radio || own.scope.radioOwnScope != null && own.scope.radioOwnScope == regions.here.scope) &&
      regions.here.scope != regions.there.scope;
  if (settings.isEmpty && !region) return null;
  return (
    here: [for (final setting in settings) strings.radioSetting(setting, here), if (region) regions.here.scope ?? strings.radioNoRegion],
    there: [for (final setting in settings) strings.radioSetting(setting, there), if (region) regions.there.scope ?? strings.radioNoRegion],
    apart: region || settings.any((setting) => setting != RadioSetting.codingRate),
  );
}

/// Whether [radio] waits for the person to ask for it. One that is only out of reach is tried again by the
/// app, except on a cable, and while everything is disconnected one "Connect" is for all of them.
bool _waitsForPerson(AppState app, OwnRadio radio) =>
    !app.heldByYou &&
    radio.link.state == LinkState.off &&
    ((radio.link.fault?.needsPerson ?? true) || radio.kept?.kind == RadioKind.usb);

/// The owner's radios, unfolded from the header they were tapped in (operator 2026-12-19): one row for each, in
/// the order the app takes them. The one in use stands on the header's green with a check mark. The handle at
/// the right drags a row to another place, and a tap on a row opens what can be done with that radio.
///
/// It closes with a tap outside it, and when fewer than two radios are left.
class OwnRadiosList extends StatefulWidget {
  const OwnRadiosList({
    super.key,
    required this.app,
    required this.own,
    required this.under,
    required this.onAdd,
    required this.onSetUp,
    required this.onRemove,
    required this.onConnectAll,
  });

  final AppState app;
  final OwnRadios own;

  /// How far under the phone's status bar the list begins: at the header's foot.
  final double under;

  /// Opens the pairing for one more, or for one that has to be found again.
  final VoidCallback onAdd;
  final void Function(OwnRadio radio) onSetUp;

  /// Fails when the phone cannot save it: nothing has changed then.
  final Future<void> Function(OwnRadio radio) onRemove;

  /// "Connect" for all of them, after "Disconnect".
  final Future<void> Function() onConnectAll;

  static Future<void> show(BuildContext context, Widget Function(BuildContext) builder) => Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: strings.radiosClose,
      // There at once, as the app's sheet is.
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => builder(context),
    ),
  );

  @override
  State<OwnRadiosList> createState() => _OwnRadiosListState();
}

class _OwnRadiosListState extends State<OwnRadiosList> {
  /// The order as it was dragged, until it has been taken: a radio that is being closed holds that up.
  List<OwnRadio>? _dragged;
  bool _unsaved = false;
  StreamSubscription<void>? _choices;

  @override
  void initState() {
    super.initState();
    _choices = widget.own.choices.listen((_) => _closeWithOneLeft());
  }

  @override
  void dispose() {
    _choices?.cancel();
    super.dispose();
  }

  void _closeWithOneLeft() {
    final route = ModalRoute.of(context);
    if (widget.own.all.length > 1 || route == null || !route.isActive) return;
    // With the sheet of a radio that lies over it.
    Navigator.of(context)
      ..popUntil((over) => identical(over, route) || over.isFirst)
      ..removeRoute(route);
  }

  List<OwnRadio> get _radios {
    final all = widget.own.all, dragged = _dragged;
    if (dragged == null) return all;
    return [...dragged.where(all.contains), ...all.where((radio) => !dragged.contains(radio))];
  }

  /// [shown]: the rows as they were drawn, which [from] and [to] count. One can have gone since.
  Future<void> _move(List<OwnRadio> shown, int from, int to) async {
    final order = [...shown];
    order.insert(to, order.removeAt(from));
    setState(() => _dragged = order);
    await _butSay(() => widget.own.order(order));
    if (mounted && identical(_dragged, order)) setState(() => _dragged = null);
  }

  /// Does [work], and says so when the phone could not save it.
  Future<void> _butSay(Future<void> Function() work) async {
    var unsaved = false;
    try {
      await work();
    } catch (_) {
      unsaved = true;
    }
    if (mounted) setState(() => _unsaved = unsaved);
  }

  Future<void> _open(OwnRadio radio) async {
    final act = await showSheet<_Act>(context, (_) => _RadioSheet(app: widget.app, own: widget.own, radio: radio));
    if (!mounted || act == null || !widget.own.all.contains(radio)) return;
    switch (act) {
      case _Act.first:
        final now = _radios;
        await _move(now, now.indexOf(radio), 0);
      case _Act.remove:
        await _butSay(() => widget.onRemove(radio));
    }
  }

  void _connect(OwnRadio radio) => switch (radio.link.fault) {
    // The phone has to ask, or the radio to be found, again: that is what the pairing does.
    LinkFault.staleBond || LinkFault.pairingRefused || LinkFault.permissionMissing => widget.onSetUp(radio),
    _ => widget.app.reconnect(radio.parts),
  };

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final media = MediaQuery.of(context);
    final top = media.padding.top + widget.under;
    return Stack(
      children: [
        // The header stays as it is: the list belongs to it. What is under it is dimmed, as under a sheet.
        Positioned.fill(top: top, child: IgnorePointer(child: ColoredBox(color: colors.scrim))),
        Positioned(
          top: top,
          left: 0,
          right: 0,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: media.size.height - top - media.padding.bottom),
            child: Semantics(
              scopesRoute: true,
              namesRoute: true,
              explicitChildNodes: true,
              label: strings.radiosYours,
              child: Material(
                key: const Key('own-radios'),
                color: Theme.of(context).brightness == Brightness.dark ? colors.surface : colors.paper,
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: RebuildOn(
                    streams: [widget.app.statuses, widget.own.choices, widget.app.alarm.changed, widget.app.louChanged, widget.app.scopesRead],
                    builder: (context) => _list(colors),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _list(StafettColors colors) {
    final radios = _radios;
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    return ReorderableListView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      buildDefaultDragHandles: false,
      // Flat, as all in this app: the row that is held gets the tone of a pressed one.
      proxyDecorator: (row, _, _) => Material(color: colors.surface, shape: Border.all(color: colors.rule), child: row),
      itemCount: radios.length,
      onReorderItem: (from, to) => _move(radios, from, to),
      itemBuilder: (context, at) => _RadioRow(
        key: ObjectKey(radios[at]),
        app: widget.app,
        radio: radios[at],
        first: radios.first,
        at: at,
        onTap: () => _open(radios[at]),
        onConnect: () => _connect(radios[at]),
      ),
      footer: Padding(
        padding: const EdgeInsets.all(Space.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_unsaved) ...[
              Semantics(
                liveRegion: true,
                child: Text(strings.radiosUnsaved, key: const Key('radios-unsaved'), style: StafettType.metaBold.copyWith(color: colors.warning)),
              ),
              const SizedBox(height: Space.s),
            ],
            Text(strings.radiosOrder, key: const Key('radios-order'), style: muted),
            const SizedBox(height: Space.xs),
            Text(strings.radiosNames, key: const Key('radios-names'), style: muted),
            const SizedBox(height: Space.m),
            if (widget.app.heldByYou) ...[
              FilledButton(key: const Key('connect-all'), onPressed: widget.onConnectAll, child: Text(strings.connectRadio)),
              const SizedBox(height: Space.s),
            ],
            OutlinedButton(key: const Key('add-radio'), onPressed: widget.onAdd, child: Text(strings.addRadio)),
          ],
        ),
      ),
    );
  }
}

class _RadioRow extends StatelessWidget {
  const _RadioRow({super.key, required this.app, required this.radio, required this.first, required this.at, required this.onTap, required this.onConnect});

  final AppState app;
  final OwnRadio radio;

  /// The one its radio settings are compared with.
  final OwnRadio first;
  final int at;
  final VoidCallback onTap;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) => RebuildOn(
    streams: [radio.link.states, radio.parts.scope.choices],
    builder: (context) {
      final colors = StafettColors.of(context);
      final state = ownRadioState(app, radio);
      final differs = ownRadioDiffers(first, radio);
      return Material(
        color: state.inUse ? colors.headerConnected : Colors.transparent,
        child: DecoratedBox(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline))),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      button: true,
                      selected: state.inUse,
                      child: InkWell(
                        key: Key('own-radio-$at'),
                        onTap: onTap,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: Shape.row),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, 0, Space.s),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: Space.xl,
                                  child: state.inUse
                                      ? Align(
                                          alignment: Alignment.centerLeft,
                                          child: ExcludeSemantics(child: Icon(Icons.check, key: const Key('in-use'), color: colors.ink)),
                                        )
                                      : null,
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(ownRadioName(radio), style: StafettType.bodyBold.copyWith(color: colors.ink)),
                                      Text(
                                        state.words,
                                        key: Key('own-radio-state-$at'),
                                        style: state.isFault
                                            ? StafettType.metaBold.copyWith(color: colors.warning)
                                            : StafettType.meta.copyWith(color: colors.inkMuted),
                                      ),
                                      if (differs != null) ...[
                                        const SizedBox(height: Space.xs),
                                        Text(
                                          strings.radioDiffers(ownRadioName(first)),
                                          key: Key('own-radio-differs-$at'),
                                          style: StafettType.metaBold.copyWith(color: colors.warning),
                                        ),
                                        Text(
                                          strings.radioDiffersHow(differs.here.join(', '), ownRadioName(first), differs.there.join(', ')),
                                          key: Key('own-radio-how-$at'),
                                          style: StafettType.meta.copyWith(color: colors.inkMuted),
                                        ),
                                        if (differs.apart)
                                          Text(
                                            strings.radioDiffersReach,
                                            key: Key('own-radio-apart-$at'),
                                            style: StafettType.meta.copyWith(color: colors.inkMuted),
                                          ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_waitsForPerson(app, radio))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(Space.m + Space.xl, 0, 0, Space.s + Space.xs),
                        child: OutlinedButton(key: Key('own-radio-connect-$at'), onPressed: onConnect, child: Text(strings.connectRadio)),
                      ),
                  ],
                ),
              ),
              ReorderableDragStartListener(
                index: at,
                child: Tooltip(
                  message: strings.radioDrag,
                  // A long press here is the start of a drag, not a question.
                  triggerMode: TooltipTriggerMode.manual,
                  child: SizedBox(
                    key: Key('own-radio-drag-$at'),
                    width: Shape.touch,
                    height: Shape.row,
                    child: Icon(Icons.drag_handle, color: colors.inkMuted),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

enum _Act { first, remove }

/// What can be done with one radio. "Put it first" is the same as dragging it to the top, for whoever does not drag.
class _RadioSheet extends StatelessWidget {
  const _RadioSheet({required this.app, required this.own, required this.radio});

  final AppState app;
  final OwnRadios own;
  final OwnRadio radio;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    void done(_Act act) => Navigator.of(context).pop(act);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(ownRadioName(radio), key: const Key('radio-sheet-name'), style: StafettType.bodyBold.copyWith(color: colors.ink)),
          ),
          const SizedBox(height: Space.m),
          if (!identical(own.all.first, radio)) ...[
            OutlinedButton(key: const Key('radio-first'), onPressed: () => done(_Act.first), child: Text(strings.radioFirst)),
            const SizedBox(height: Space.m),
          ],
          Text(strings.radioRemoveWhat, key: const Key('radio-remove-what'), style: StafettType.body.copyWith(color: colors.ink)),
          const SizedBox(height: Space.s),
          OutlinedButton(
            key: const Key('radio-remove'),
            style: OutlinedButton.styleFrom(foregroundColor: colors.warning, side: BorderSide(color: colors.warning, width: Shape.line)),
            onPressed: () => done(_Act.remove),
            child: Text(strings.radioRemove),
          ),
          const SizedBox(height: Space.xs),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(strings.cancel)),
        ],
      ),
    );
  }
}
