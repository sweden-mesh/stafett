part of 'my_radio_screen.dart';

/// Which half of a lou radio's settings a [LouSection] shows.
enum LouPart {
  /// For everybody: saving the battery as one choice of three, and the radio's own sound.
  plain,

  /// Inside "Advanced": the battery switches one by one, the power-off, the position.
  advanced,
}

/// What a radio with the lou additions can do more than a stock one (MeshCore-lou-core,
/// docs/companion-lou.md). It is shown only for such a radio, and of it only the parts the radio
/// says it has. Every control shows what the radio last answered: a tap asks the radio, and the
/// control moves when the radio has said so. A change the radio refuses leaves the control where
/// it was and says so in one line.
class LouSection extends StatefulWidget {
  const LouSection({
    super.key,
    required this.settings,
    required this.part,
    this.nameOfKey,
    this.zone = _phoneZone,
    this.alarmArmed = !kDebugMode,
    this.alarm,
    this.alarmSaidAbove = false,
  });

  /// That the alarm was given up is said higher up on the page already.
  final bool alarmSaidAbove;

  /// Whether the alarm control sends. A build for testing never does: an alarm reaches real
  /// people. A test arms it, against a radio that is none.
  final bool alarmArmed;

  /// Sends the alarm. Null in the advanced part, which has no alarm.
  final Alarm? alarm;

  /// How long the alarm control is held before it sends.
  static const Duration alarmHold = Duration(seconds: 3);

  static Duration _phoneZone() => DateTime.now().timeZoneOffset;

  /// The phone's time zone now, for the radio's quiet hours.
  final Duration Function() zone;

  final LouSettings settings;
  final LouPart part;

  /// The name of the person whose key starts with these hex digits, when the radio's list of
  /// people has one; null otherwise. For the list of blocked people.
  final String? Function(String keyStart)? nameOfKey;

  @override
  State<LouSection> createState() => _LouSectionState();
}

class _LouSectionState extends State<LouSection> {
  bool _busy = false;
  bool _refused = false;

  /// The control was held in a build for testing.
  bool _testBuild = false;

  /// The control was held to its end: the alarm goes out, once. Also while a setting is changed on
  /// the radio.
  void _sendAlarm(Alarm alarm, bool armed) {
    if (armed) {
      unawaited(alarm.send());
    } else {
      alarm.letGo();
      if (mounted) setState(() => _testBuild = true);
    }
  }

  LouSettings get _lou => widget.settings;

  /// One change at a time: a second tap while the radio is asked does nothing.
  Future<void> _change(Future<void> Function() change) async {
    if (_busy) return;
    setState(() => _busy = true);
    var refused = false;
    try {
      await change();
    } on LouRefused {
      refused = true;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _refused = refused;
    });
  }

  @override
  Widget build(BuildContext context) {
    return RebuildOn(
      streams: [_lou.changed, if (widget.alarm != null) widget.alarm!.changed],
      builder: (context) {
        final colors = StafettColors.of(context);
        final muted = StafettType.meta.copyWith(color: colors.inkMuted);
        final body = StafettType.body.copyWith(color: colors.ink);
        final parts = widget.part == LouPart.plain ? _plain(body, muted) : _advanced(colors, muted);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...parts,
            if (_refused && parts.isNotEmpty) ...[
              const SizedBox(height: Space.s),
              _Words(strings.radioRefused, key: Key('lou-refused-${widget.part.name}'), style: body),
            ],
          ],
        );
      },
    );
  }

  List<Widget> _plain(TextStyle body, TextStyle muted) {
    final power = _lou.power;
    final quiet = _lou.quiet;
    return [
      if (_lou.batteryLow) ...[
        const SizedBox(height: Space.m),
        _Words(strings.radioBatteryLow, key: const Key('battery-low'), style: body),
      ],
      if (power != null) ...[
        _Heading(strings.batterySaving),
        _Words(strings.batterySavingWhat, style: muted),
        for (final (reason, words) in _heldWords(_lou.status.held)) ...[
          const SizedBox(height: Space.s),
          _Words(words, key: Key('battery-held-$reason'), style: body),
        ],
        const SizedBox(height: Space.s),
        for (final (profile, title, what) in [
          ('off', strings.batteryOff, strings.batteryOffWhat),
          ('recommended', strings.batteryRecommended, strings.batteryRecommendedWhat),
          ('extreme', strings.batteryExtreme, strings.batteryExtremeWhat),
        ])
          _Choice(
            key: Key('battery-$profile'),
            title: title,
            what: what,
            chosen: power.profile == profile,
            onTap: () => _change(() => _lou.setProfile(profile)),
          ),
        if (power.profile == 'custom') _Words(strings.batteryCustom, key: const Key('battery-custom'), style: body),
      ],
      if (quiet != null) ...[
        const SizedBox(height: Space.m),
        _Switch(
          name: 'quiet-app',
          title: strings.quietWhileConnected,
          on: quiet.whileApp,
          onTap: () => _change(() => _lou.setQuietWhileApp(!quiet.whileApp)),
        ),
        _Words(strings.quietWhileConnectedWhat, style: muted),
        const SizedBox(height: Space.s),
        _Switch(
          name: 'quiet-hours',
          title: strings.quietHours,
          on: quiet.from != null,
          onTap: () => _change(
            () => quiet.from != null ? _lou.setQuietHours(null, null) : _lou.setQuietHours(_quietFrom, _quietTo, zone: widget.zone()),
          ),
        ),
        _Words(quiet.from != null ? strings.quietHoursOn : strings.quietHoursOff, key: const Key('quiet-hours-what'), style: muted),
        if (quiet.from != null && quiet.to != null) ...[
          _Button(strings.quietFrom(quiet.from!), key: const Key('quiet-from'), onTap: () => _pickHour(quiet.from!, (time) => _lou.setQuietHours(time, quiet.to, zone: widget.zone()))),
          _Button(strings.quietUntil(quiet.to!), key: const Key('quiet-until'), onTap: () => _pickHour(quiet.to!, (time) => _lou.setQuietHours(quiet.from, time, zone: widget.zone()))),
        ],
      ],
      if (_lou.has('sos') && widget.alarm != null) ..._alarmParts(widget.alarm!, widget.alarmArmed, body, muted),
    ];
  }

  /// The alarm: what it is, the control that is held, and what it last did.
  List<Widget> _alarmParts(Alarm alarm, bool armed, TextStyle body, TextStyle muted) => [
    _Heading(strings.alarmHeading),
    _Words(alarm.withPlace ? strings.alarmWhatPlace : strings.alarmWhat, key: const Key('alarm-what'), style: muted),
    const SizedBox(height: Space.m),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.m),
      child: _HoldButton(key: const Key('alarm-hold'), words: strings.alarmHold, hold: LouSection.alarmHold, confirmWhat: alarm.withPlace ? strings.alarmConfirmWhatPlace : strings.alarmConfirmWhat, onStart: alarm.prepare, onLetGo: alarm.letGo, onHeld: () => _sendAlarm(alarm, armed)),
    ),
    if (_testBuild) ...[
      const SizedBox(height: Space.s),
      _Words(strings.alarmTestBuild, key: const Key('alarm-said'), style: body),
    ],
    AlarmStatus(alarm: alarm, givenUp: !widget.alarmSaidAbove),
    if (alarm.out) _Button(strings.alarmAllClear, key: const Key('alarm-all-clear'), onTap: () => unawaited(alarm.allClear())),
    const SizedBox(height: Space.s),
    _Switch(
      name: 'alarm-place',
      title: strings.alarmPlace,
      on: alarm.withPlace,
      onTap: () => alarm.setWithPlace(!alarm.withPlace),
    ),
    _Words(alarm.refused ? strings.alarmPlaceRefused : strings.alarmPlaceWhat, key: const Key('alarm-place-what'), style: muted),
  ];

  /// The hours the switch sets when it is switched on: a night.
  static const _quietFrom = '22:00', _quietTo = '07:00';

  /// The phone's own clock face, opened at [now] (`HH:MM`). The time picked is set on the radio.
  Future<void> _pickHour(String now, Future<void> Function(String time) set) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(now.substring(0, 2)), minute: int.parse(now.substring(3, 5))),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked == null) return;
    final time = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    await _change(() => set(time));
  }

  /// Why what is switched on saves nothing now, most telling first. A reason a later radio adds
  /// has no sentence here and is left out.
  static List<(String, String)> _heldWords(Set<String> held) => [
    if (held.contains('wifi')) ('wifi', strings.batteryHeldWifi),
    if (held.contains('usb')) ('usb', strings.batteryHeldUsb),
    if (held.contains('gps')) ('gps', strings.batteryHeldGps),
    if (held.contains('repeat')) ('repeat', strings.batteryHeldRepeat),
  ];

  /// A switch's name on the radio, as words. Null for one a later radio adds: it is shown under
  /// the radio's own name, with nothing claimed about what it does.
  static (String, String)? _switchWords(String name) => switch (name) {
    'cpu' => (strings.powerCpu, strings.powerCpuWhat),
    'ble.sleep' => (strings.powerBleSleep, strings.powerBleSleepWhat),
    'ble.tune' => (strings.powerBleTune, strings.powerBleTuneWhat),
    'light' => (strings.powerLight, strings.powerLightWhat),
    'idle' => (strings.powerIdle, strings.powerIdleWhat),
    'gps' => (strings.powerGps, strings.powerGpsWhat),
    'lna.off' => (strings.powerLna, strings.powerLnaWhat),
    _ => null,
  };

  List<Widget> _advanced(StafettColors colors, TextStyle muted) {
    final power = _lou.power;
    final lowBattery = _lou.lowBattery;
    final rounding = _lou.rounding;
    final quickStart = _lou.quickStart;
    final blocked = _lou.blocked;
    final pick = StafettType.bodyBold.copyWith(color: colors.ink);
    return [
      if (power != null) ...[
        _Heading(strings.batteryOneByOne),
        _Words(strings.batteryOneByOneWhat, style: muted),
        const SizedBox(height: Space.s),
        for (final MapEntry(key: name, value: on) in power.switches.entries) ...[
          _Switch(
            name: 'power-$name',
            title: _switchWords(name)?.$1 ?? name,
            on: on,
            onTap: () => _change(() => _lou.setSwitch(name, !on)),
          ),
          if (_switchWords(name) != null) _Words(_switchWords(name)!.$2, style: muted),
          const SizedBox(height: Space.s),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.xs),
          child: Semantics(header: true, child: Text(strings.listening, style: pick)),
        ),
        for (final (level, title, what) in [
          ('off', strings.listeningAlways, strings.listeningAlwaysWhat),
          ('on', strings.listeningTurns, strings.listeningTurnsWhat),
          ('deep', strings.listeningShortTurns, strings.listeningShortTurnsWhat),
        ])
          _Choice(
            key: Key('listening-$level'),
            title: title,
            what: what,
            chosen: power.rx == level,
            onTap: () => _change(() => _lou.setRx(level)),
          ),
      ],
      if (lowBattery != null) ...[
        const SizedBox(height: Space.m),
        _Switch(
          name: 'low-battery',
          title: strings.switchOffLow,
          on: lowBattery > 0,
          onTap: () => _change(() => _lou.setLowBattery(lowBattery > 0 ? 0 : _lowBatteryDefault)),
        ),
        _Words(
          lowBattery > 0 ? strings.switchOffLowOn((lowBattery / 1000).toStringAsFixed(2)) : strings.switchOffLowOff,
          key: const Key('low-battery-what'),
          style: muted,
        ),
      ],
      if (blocked != null && blocked.isNotEmpty) ...[
        _Heading(strings.blockedHeading),
        _Words(strings.blockedWhat, style: muted),
        const SizedBox(height: Space.s),
        for (final entry in blocked)
          Padding(
            padding: const EdgeInsets.only(left: Space.m, right: Space.s),
            child: Row(
              children: [
                Expanded(
                  child: Text(_blockedWords(entry), key: Key('blocked-${entry.index}'), style: StafettType.body.copyWith(color: colors.ink)),
                ),
                OutlinedButton(
                  key: Key('unblock-${entry.index}'),
                  onPressed: () => _change(() => _lou.unblock(entry)),
                  child: Text(strings.unblock),
                ),
              ],
            ),
          ),
      ],
      if (rounding != null) ...[
        _Heading(strings.whereSeen),
        _Words(strings.whereSeenWhat, style: muted),
        const SizedBox(height: Space.s),
        for (final metres in LouSettings.roundings)
          _Choice(
            key: Key('where-$metres'),
            title: metres == 0 ? strings.whereExact : (metres == 1000 ? strings.whereKilometre : strings.whereRounded(metres)),
            what: metres == 0 ? strings.whereExactWhat : (metres == 1000 ? strings.whereKilometreWhat : strings.whereRoundedWhat(metres)),
            chosen: rounding == metres,
            onTap: () => _change(() => _lou.setRounding(metres)),
          ),
      ],
      if (quickStart != null) ...[
        const SizedBox(height: Space.m),
        _Switch(
          name: 'quick-start',
          title: strings.quickStart,
          on: quickStart,
          onTap: () => _change(() => _lou.setQuickStart(!quickStart)),
        ),
        _Words(strings.quickStartWhat, style: muted),
      ],
    ];
  }

  /// Who an entry of the blocked list is, as far as it can be said: a name in groups as it is; a
  /// person by the name the radio's list has for the key, or by the start of the key.
  String _blockedWords(LouBlocked entry) {
    if (!entry.isKey) return strings.blockedInGroups(entry.value);
    return widget.nameOfKey?.call(entry.value.toLowerCase()) ?? strings.blockedUnknown(entry.value.substring(0, entry.value.length < 12 ? entry.value.length : 12));
  }

  /// What the switch sets when it is switched on again: the radio's own starting value.
  static const int _lowBatteryDefault = 3300;
}

/// What the alarm last did, in words, and the way to stop one that is tried again. Shown also while
/// the radio is away, when the rest of its page is gone.
class AlarmStatus extends StatelessWidget {
  const AlarmStatus({super.key, required this.alarm, this.givenUp = true, this.rest = true});

  final Alarm alarm;

  /// Whether this one says that the alarm was given up, and whether it says all the rest: where a
  /// page has two, each state is said by one of them.
  final bool givenUp, rest;

  static String? _words(AlarmState state) => switch (state) {
    AlarmState.none => null,
    AlarmState.sending || AlarmState.clearing => strings.alarmSending,
    AlarmState.sent => strings.alarmSent,
    AlarmState.sentPlace => strings.alarmSentPlace,
    AlarmState.tooSoon => strings.alarmTooSoon,
    AlarmState.waiting => strings.alarmWaiting,
    AlarmState.waitingUnsure => strings.alarmWaitingUnsure,
    AlarmState.gaveUp => strings.alarmGaveUp,
    AlarmState.cleared => strings.alarmAllClearSent,
    AlarmState.notCleared => strings.alarmAllClearNotSent,
    AlarmState.clearedUnsure => strings.alarmAllClearUnsure,
  };

  /// What became of the place after an alarm that went out without it.
  static String? _followWords(AlarmFollow follow) => switch (follow) {
    AlarmFollow.none => null,
    AlarmFollow.looking => strings.alarmPlaceLooking,
    AlarmFollow.sent => strings.alarmPlaceSent,
    AlarmFollow.notFound => strings.alarmPlaceNotFound,
  };

  @override
  Widget build(BuildContext context) => RebuildOn(
    streams: [alarm.changed],
    builder: (context) {
      if (!(alarm.state == AlarmState.gaveUp ? givenUp : rest)) return const SizedBox.shrink();
      final body = StafettType.body.copyWith(color: StafettColors.of(context).ink);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_words(alarm.state) case final said?) ...[
            const SizedBox(height: Space.s),
            Semantics(liveRegion: true, child: _Words(said, key: const Key('alarm-said'), style: body)),
          ],
          if (alarm.waiting) _Button(strings.alarmStopTrying, key: const Key('alarm-stop'), onTap: alarm.cancel),
          if (_followWords(alarm.follow) case final said?) ...[
            const SizedBox(height: Space.xs),
            _Words(said, key: const Key('alarm-follow'), style: body),
          ],
        ],
      );
    },
  );
}

/// A button that does its work only when it was held for [hold]: a tap, or a finger that slips
/// off, does nothing. A bar under the words fills while it is held, also with animations switched off
/// on the phone: Flutter would otherwise cut the time to a twentieth.
class _HoldButton extends StatefulWidget {
  const _HoldButton({super.key, required this.words, required this.hold, required this.confirmWhat, required this.onStart, required this.onLetGo, required this.onHeld});

  final String words;
  final Duration hold;

  /// What a screen reader's user is told before saying yes.
  final String confirmWhat;
  final VoidCallback onHeld;

  /// The finger came down, and it let go before the end.
  final VoidCallback onStart, onLetGo;

  @override
  State<_HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<_HoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _held = AnimationController(vsync: this, duration: widget.hold, animationBehavior: AnimationBehavior.preserve)
    ..addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      _held.value = 0;
      widget.onHeld();
    });

  @override
  void dispose() {
    _held.dispose();
    super.dispose();
  }

  void _let() {
    if (!_held.isAnimating) return;
    _held.value = 0;
    widget.onLetGo();
  }

  Future<void> _confirm() async {
    // Kept, since the page's part for the radio goes when the radio does: the yes counts all the same.
    final held = widget.onHeld;
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('alarm-confirm'),
        title: Text(strings.alarmConfirmTitle),
        content: Text(widget.confirmWhat),
        actions: [
          TextButton(key: const Key('alarm-confirm-cancel'), onPressed: () => Navigator.of(context).pop(false), child: Text(strings.cancel)),
          FilledButton(key: const Key('alarm-confirm-send'), onPressed: () => Navigator.of(context).pop(true), child: Text(strings.alarmConfirmSend)),
        ],
      ),
    );
    if (send == true) held();
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      button: true,
      label: widget.words,
      // A screen reader's long press cannot be held for the 3 seconds, so it asks first instead:
      // one more step, so a slip of the finger sends nothing (L22-X15, operator 2026-12-11).
      onLongPress: _confirm,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          widget.onStart();
          _held.forward(from: 0);
        },
        onTapUp: (_) => _let(),
        onTapCancel: _let,
        child: Container(
          constraints: const BoxConstraints(minHeight: Shape.touch),
          decoration: ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: colors.ink, width: 2))),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _held,
                  builder: (context, _) => FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: _held.value,
                    child: ColoredBox(key: const Key('alarm-held'), color: colors.rule),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
                child: ExcludeSemantics(
                  child: Text(widget.words, textAlign: TextAlign.center, style: StafettType.bodyBold.copyWith(color: colors.ink)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
