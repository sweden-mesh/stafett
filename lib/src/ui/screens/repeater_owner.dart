import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/repeater_control.dart';
import '../../radio/contact.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';
import '../widgets/label_row.dart';
import '../widgets/swipe_back.dart';

/// A span of time as the status says it: days and hours, hours and minutes, or minutes.
String spanWords(Duration span) {
  if (span.inDays >= 1) return strings.spanDays(span.inDays, span.inHours % 24);
  if (span.inHours >= 1) return strings.spanHours(span.inHours, span.inMinutes % 60);
  return strings.spanMinutes(span.inMinutes);
}

/// "just now" under a minute, else the span and "ago".
String agoWords(Duration span) => span.inMinutes < 1 ? strings.justNow : strings.agoWords(spanWords(span));

/// How old the last answer is, for its colour while the repeater does not answer (operator
/// 2026-12-20): plain up to 6 hours, yellow over 6, red over 12.
enum AnswerAge { fresh, old, stale }

AnswerAge answerAge(Duration age) {
  if (age > const Duration(hours: 12)) return AnswerAge.stale;
  if (age > const Duration(hours: 6)) return AnswerAge.old;
  return AnswerAge.fresh;
}

/// An airtime and its share of the time the repeater has run: "1 h 12 min · 0.8 %".
String airtimeWords(Duration air, Duration uptime) {
  if (uptime.inSeconds == 0) return spanWords(air);
  final share = air.inSeconds * 100 / uptime.inSeconds;
  return '${spanWords(air)} · ${share.toStringAsFixed(1)} %';
}

/// The status rows, label and value, in the mockup's order. What an older repeater did not send is
/// left out.
List<(String, String)> statusRows(RepeaterStatus status) => [
  (strings.statusBattery, '${(status.batteryMv / 1000).toStringAsFixed(2)} V'),
  (strings.statusRunning, spanWords(status.uptime)),
  (strings.statusAirSent, airtimeWords(status.airtimeSent, status.uptime)),
  if (status.airtimeHeard != null) (strings.statusAirHeard, airtimeWords(status.airtimeHeard!, status.uptime)),
  (strings.statusNoise, '${_minus(status.noiseFloor)} dBm'),
  (
    strings.statusSignal,
    status.lastSnr == null ? '${_minus(status.lastRssi)} dBm' : '${_minus(status.lastRssi)} dBm · SNR ${status.lastSnr} dB',
  ),
  (strings.statusPacketsHeard, '${status.packetsHeard}'),
  (strings.statusPacketsSent, '${status.packetsSent}'),
  (strings.statusQueue, '${status.queue}'),
  if (status.errors != null) (strings.statusErrors, '${status.errors}'),
];

/// A typographic minus, as the mockups write a negative number.
String _minus(num value) => value < 0 ? '−${-value}' : '$value';

/// The owner's status, read once after the login and again at "Refresh" (NEWCOMER-APP-27, answer
/// 4; mockups 06, 07, 07b). A lost answer says "No answer" with the time, and the last answer's
/// values stay, muted, under its time and age: never shown as fresh.
class OwnerStatus extends StatefulWidget {
  const OwnerStatus({super.key, required this.app, required this.contact, required this.now});

  final AppState app;
  final Contact contact;
  final DateTime Function() now;

  @override
  State<OwnerStatus> createState() => _OwnerStatusState();
}

class _OwnerStatusState extends State<OwnerStatus> {
  RepeaterStatus? _status;
  DateTime? _statusAt;
  DateTime? _noAnswerAt;

  /// The last read failed because the phone's own radio was out of reach, not the repeater.
  bool _outOfReach = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    setState(() => _reading = true);
    final status = await widget.app.remote.status(widget.contact);
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (status == null) {
        _noAnswerAt = widget.now();
        _outOfReach = widget.app.remote.outOfReach;
      } else {
        _status = status;
        _statusAt = widget.now();
        _noAnswerAt = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final now = widget.now();
    final status = _status;
    final at = _statusAt;
    final lost = _noAnswerAt;
    final age = at == null ? null : now.difference(at);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(header: true, child: Text(strings.statusTitle, style: StafettType.title.copyWith(color: colors.ink))),
                  if (lost == null && at != null)
                    Text(strings.statusReadAt(strings.clock(at, use24Hour: use24), agoWords(age!)), key: const Key('status-read-at'), style: muted),
                ],
              ),
            ),
            OutlinedButton.icon(
              key: const Key('status-refresh'),
              onPressed: _reading ? null : _read,
              icon: const Icon(Icons.refresh),
              label: Text(_reading ? strings.statusReading : strings.statusRefresh),
            ),
          ],
        ),
        if (lost != null) ...[
          const SizedBox(height: Space.s),
          Row(
            children: [
              const Padding(padding: EdgeInsets.only(right: Space.s), child: ExcludeSemantics(child: DeliveryMark.fault())),
              Expanded(
                child: Text(
                  _outOfReach ? strings.remoteOutOfReach : strings.statusNoAnswer(strings.clock(lost, use24Hour: use24)),
                  key: const Key('status-no-answer'),
                  style: StafettType.bodyBold.copyWith(color: colors.warning),
                ),
              ),
            ],
          ),
          if (at != null) ...[
            const SizedBox(height: Space.s),
            Row(
              children: [
                Flexible(child: Text(strings.statusLastAnswer(strings.clock(at, use24Hour: use24)), style: muted)),
                const SizedBox(width: Space.s),
                _AgePill(age!),
              ],
            ),
          ],
        ],
        if (status != null) ...[
          const SizedBox(height: Space.s),
          for (final (label, value) in statusRows(status))
            _Row(label, value, muted: lost != null),
        ],
        const SizedBox(height: Space.m),
        OutlinedButton(
          key: const Key('neighbours'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SwipeBack(child: NeighboursScreen(app: widget.app, contact: widget.contact, now: widget.now)),
            ),
          ),
          child: Text(strings.neighboursButton),
        ),
      ],
    );
  }
}

/// The last answer's age: plain, on yellow over 6 hours, on red over 12.
class _AgePill extends StatelessWidget {
  const _AgePill(this.age);

  final Duration age;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final words = agoWords(age);
    final tint = answerAge(age);
    if (tint == AnswerAge.fresh) {
      return Text(words, key: const Key('status-age-fresh'), style: StafettType.meta.copyWith(color: colors.inkMuted));
    }
    final stale = tint == AnswerAge.stale;
    return DecoratedBox(
      key: Key(stale ? 'status-age-stale' : 'status-age-old'),
      decoration: ShapeDecoration(color: stale ? colors.warning : colors.accent, shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 1),
        child: Text(words, style: StafettType.metaBold.copyWith(color: stale ? colors.onWarning : colors.onAccent)),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.muted = false});

  final String label;
  final String value;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final style = StafettType.body.copyWith(color: muted ? colors.inkMuted : colors.ink);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: LabelRow(
        label: Text(label, style: StafettType.body.copyWith(color: colors.inkMuted)),
        value: Text(value, key: Key('status-$label'), style: style),
        beside: (label, value) => Row(children: [Expanded(child: label), value]),
      ),
    );
  }
}

/// The repeaters a repeater hears directly, strongest first (mockup 08): read on opening and at
/// "Refresh". A key the phone's radio knows gives its name; one it does not is shown by its start.
class NeighboursScreen extends StatefulWidget {
  const NeighboursScreen({super.key, required this.app, required this.contact, required this.now});

  final AppState app;
  final Contact contact;
  final DateTime Function() now;

  @override
  State<NeighboursScreen> createState() => _NeighboursScreenState();
}

class _NeighboursScreenState extends State<NeighboursScreen> {
  List<Neighbour>? _all;
  DateTime? _at;
  bool _reading = false;
  bool _lost = false;
  bool _outOfReach = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    setState(() => _reading = true);
    final all = await widget.app.remote.neighbours(widget.contact);
    if (!mounted) return;
    setState(() {
      _reading = false;
      _lost = all == null;
      _outOfReach = _lost && widget.app.remote.outOfReach;
      if (all != null) {
        _all = all;
        _at = widget.now();
      }
    });
  }

  Contact? _known(String keyStart) {
    for (final contact in widget.app.contacts.contacts) {
      final hex = contact.publicKey.take(4).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      if (hex == keyStart) return contact;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final all = _all;
    final at = _at;
    final now = widget.now();
    return Scaffold(
      appBar: AppBar(title: Text(strings.neighboursTitle)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.l),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(strings.neighboursWhat(widget.contact.name), style: StafettType.bodyBold.copyWith(color: colors.ink)),
                      if (at != null)
                        Text(
                          strings.neighboursReadAt(
                            strings.clock(at, use24Hour: MediaQuery.alwaysUse24HourFormatOf(context)),
                            agoWords(now.difference(at)),
                          ),
                          style: muted,
                        ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('neighbours-refresh'),
                  onPressed: _reading ? null : _read,
                  icon: const Icon(Icons.refresh),
                  label: Text(_reading ? strings.statusReading : strings.statusRefresh),
                ),
              ],
            ),
            if (_lost) ...[
              const SizedBox(height: Space.s),
              Text(_outOfReach ? strings.remoteOutOfReach : strings.neighboursNoAnswer, key: const Key('neighbours-no-answer'), style: StafettType.metaBold.copyWith(color: colors.warning)),
            ],
            if (all != null && all.isEmpty) ...[
              const SizedBox(height: Space.m),
              Text(strings.neighboursNone, key: const Key('neighbours-none'), style: StafettType.body.copyWith(color: colors.ink)),
            ],
            if (all != null)
              for (final one in all) _neighbour(one, colors, muted),
            const SizedBox(height: Space.l),
            Text(strings.neighboursWhy, style: muted),
          ],
        ),
      ),
    );
  }

  Widget _neighbour(Neighbour one, StafettColors colors, TextStyle muted) {
    final known = _known(one.keyStart);
    final ago = agoWords(one.heardAgo);
    final line = known == null
        ? strings.neighboursUnknown(ago)
        : one.snr < 0
        ? strings.neighboursFar(ago)
        : strings.neighboursHeard(ago);
    return Padding(
      key: Key('neighbour-${one.keyStart}'),
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  known?.name ?? '<${one.keyStart}…>',
                  style: StafettType.body.copyWith(fontWeight: StafettType.medium, color: colors.ink),
                ),
                Text(line, style: muted),
              ],
            ),
          ),
          Text('${_minus(one.snr)} dB', style: StafettType.bodyBold.copyWith(color: colors.ink)),
        ],
      ),
    );
  }
}
