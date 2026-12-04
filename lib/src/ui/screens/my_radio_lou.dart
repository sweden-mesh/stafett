part of 'my_radio_screen.dart';

/// Which half of a lou radio's settings a [LouSection] shows.
enum LouPart {
  /// For everybody: saving the battery as one choice of three, and the radio's own sound.
  plain,

  /// Inside "Advanced": the battery switches one by one, the power-off, the position.
  advanced,
}

/// What a radio with the lou additions can do more than a stock one (MeshCore-lou,
/// docs/companion-lou.md). It is shown only for such a radio, and of it only the parts the radio
/// says it has. Every control shows what the radio last answered: a tap asks the radio, and the
/// control moves when the radio has said so. A change the radio refuses leaves the control where
/// it was and says so in one line.
class LouSection extends StatefulWidget {
  const LouSection({super.key, required this.settings, required this.part, this.nameOfKey});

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
      streams: [_lou.changed],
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
      ],
    ];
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
                TextButton(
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
