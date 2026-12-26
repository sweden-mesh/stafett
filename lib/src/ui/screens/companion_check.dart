import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../app/app_state.dart';
import '../../app/companion_guidelines.dart';
import '../../app/national_guidelines.dart';
import '../../firstrun/country_map.dart';
import '../../radio/preset.dart';
import '../../radio/radio_exception.dart';
import '../../scope/scope_controller.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/label_row.dart';

/// "Check my radio's settings" under Settings, Advanced (NEWCOMER-APP-58): the connected radio
/// held against its county's recommended settings, four rows each with a plain line why, and a Fix
/// for a fault that writes the value and reads the radio back. Nothing is read or fetched until
/// the owner asks; outside Sweden it says there are no recommended settings yet.
class CompanionCheck extends StatefulWidget {
  const CompanionCheck({super.key, required this.app, required this.countryCode});

  final AppState app;
  final String? countryCode;

  @override
  State<CompanionCheck> createState() => _CompanionCheckState();
}

class _CompanionCheckState extends State<CompanionCheck> {
  bool _busy = false;
  bool _asked = false;
  Guidelines? _rules;
  CompanionReadings? _readings;
  (double, double)? _phoneAt;
  String? _picked;

  /// Rows fixed and read back right, rows read back still wrong, rows the radio did not take.
  final Set<CompanionRow> _fixed = {};
  final Set<CompanionRow> _notFixed = {};
  final Set<CompanionRow> _failed = {};
  String? _countyCode;
  CountySource _source = CountySource.none;

  AppState get _app => widget.app;

  /// The radio that was checked. What was found is about this one, and is mended on it alone, also when
  /// another of the owner's radios is the one in use by then.
  late ScopeController _checked;

  Future<void> _check() async {
    setState(() => _busy = true);
    final rules = await _app.guidelines.get();
    final checked = _app.scope;
    CompanionReadings? readings;
    if (rules != null) {
      try {
        readings = await readCompanion(checked.session);
      } on RadioException {
        readings = null;
      }
      _phoneAt ??= await _app.phonePosition();
    }
    final map = rules == null ? null : await countyMap();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _asked = true;
      _checked = checked;
      _rules = rules;
      _readings = readings;
      _fixed.clear();
      _notFixed.clear();
      _failed.clear();
      if (rules != null && readings != null) _pick(rules, readings, map);
    });
  }

  CountryMap? _map;

  void _pick(Guidelines rules, CompanionReadings readings, CountryMap? map) {
    _map = map ?? _map;
    final self = _checked.session.selfInfo;
    final county = pickCounty(
      rules,
      region: readings.scope == ScopeReading.ok ? readings.region : null,
      picked: _picked,
      radioAt: self == null ? null : (self.latitude, self.longitude),
      phoneAt: _phoneAt,
      map: _map,
    );
    _countyCode = county.code;
    _source = county.source;
  }

  County? get _county => _countyCode == null ? null : _rules?.counties[_countyCode];

  /// The county the rows are judged by when the radio's region lies in none: the one found.
  County? get _stand => _source == CountySource.region ? null : _county;

  Future<void> _fix(CompanionRow row, Object value) async {
    final rules = _rules!;
    if (!allowed(rules, _readings!, row, value, picked: _stand)) return;
    setState(() {
      _busy = true;
      _fixed.remove(row);
      _notFixed.remove(row);
      _failed.remove(row);
    });
    CompanionReadings? back;
    try {
      switch (row) {
        case CompanionRow.radio:
          // The client-repeat byte is written back as the radio has it now (the website's Mend does
          // the same): left out, the firmware would turn it off.
          await _checked.session.setRadioParameters(value as RadioParameters, clientRepeat: await _checked.session.readClientRepeat());
        case CompanionRow.tx:
          await _checked.session.setTxPower(value as int);
        case CompanionRow.name:
          break; // The name is never judged, so it has no Fix ([allowed] refuses it).
        case CompanionRow.scope:
          _checked.chooseScope(value as String);
          await _checked.settled;
      }
      back = await readCompanion(_checked.session);
    } on RadioException {
      back = null;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (back == null) {
        _failed.add(row);
        return;
      }
      _readings = back;
      _pick(rules, back, null);
      final now = judgeCompanion(rules, back, picked: _stand)[row]!.verdict;
      (now == Verdict.ok ? _fixed : _notFixed).add(row);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final muted = StafettType.meta.copyWith(color: colors.inkMuted);
    final rules = _rules;
    final readings = _readings;
    return Padding(
      key: const Key('companion-check'),
      padding: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(header: true, child: Text(strings.ccTitle, style: StafettType.title.copyWith(color: colors.ink))),
          const SizedBox(height: Space.s),
          Text(strings.ccWhat, style: muted),
          if (widget.countryCode != 'SE') ...[
            const SizedBox(height: Space.s),
            Text(strings.ccNotSweden, key: const Key('cc-not-sweden'), style: body),
          ] else ...[
            if (_asked && (rules == null || readings == null)) ...[
              const SizedBox(height: Space.s),
              Text(rules == null ? strings.ccNoRules : strings.radioNoAnswer, key: const Key('cc-problem'), style: StafettType.metaBold.copyWith(color: colors.warning)),
            ],
            if (rules != null && readings != null) ..._result(rules, readings, colors, body, muted),
            const SizedBox(height: Space.m),
            OutlinedButton(key: const Key('cc-start'), onPressed: _busy ? null : _check, child: Text(strings.ccStart)),
          ],
        ],
      ),
    );
  }

  List<Widget> _result(Guidelines rules, CompanionReadings readings, StafettColors colors, TextStyle body, TextStyle muted) {
    final judged = judgeCompanion(rules, readings, picked: _stand);
    return [
      const SizedBox(height: Space.s),
      Text(strings.ccFrom(DateFormat('d MMM y', 'en').format(rules.generated.toLocal())), style: muted),
      const SizedBox(height: Space.m),
      // The menu goes under the label when the two do not fit on one line.
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.m,
        children: [
          Text(strings.ccCounty, style: body),
          if (_source == CountySource.region)
            Text(_county!.name, key: const Key('cc-county-name'), style: body)
          else
            DropdownButton<String>(
              key: const Key('cc-county'),
              isExpanded: labelsStacked(context),
              value: _countyCode,
              hint: Text(strings.ccPickCounty),
              onChanged: _busy
                  ? null
                  : (code) => setState(() {
                      _picked = code;
                      _fixed.clear();
                      _notFixed.clear();
                      _failed.clear();
                      _pick(rules, readings, null);
                    }),
              items: [
                for (final MapEntry(:key, :value) in rules.counties.entries)
                  DropdownMenuItem(value: key, child: Text(value.name.isEmpty ? value.scope : value.name)),
              ],
            ),
        ],
      ),
      Text(strings.ccCountyFrom(_source.name), key: const Key('cc-county-from'), style: muted),
      for (final row in CompanionRow.values) _row(row, judged[row]!, rules, readings, colors, body, muted),
    ];
  }

  String _label(CompanionRow row) => switch (row) {
    CompanionRow.radio => strings.ccRadio,
    CompanionRow.tx => strings.advTx,
    CompanionRow.name => strings.ccName,
    CompanionRow.scope => strings.ccRegion,
  };

  String _value(CompanionRow row, Guidelines rules, CompanionReadings r) => switch (row) {
    CompanionRow.radio when r.radio == rules.radio && rules.radioName.isNotEmpty => rules.radioName,
    CompanionRow.radio => strings.radioSettings(
      frequencyKhz: r.radio.frequencyKhz,
      bandwidthHz: r.radio.bandwidthHz,
      spreadingFactor: r.radio.spreadingFactor,
      codingRate: r.radio.codingRate,
    ),
    CompanionRow.tx => strings.advTxValue(r.txPower),
    CompanionRow.name => r.name,
    CompanionRow.scope when r.scope != ScopeReading.ok => '',
    CompanionRow.scope when r.region == stillLearning => strings.ccLearning,
    CompanionRow.scope => wholeRegions(r.region ?? strings.ccNoRegion),
  };

  /// The plain line why.
  String _why(CompanionRow row, CompanionVerdict v, Guidelines rules, CompanionReadings r) {
    switch (v.verdict) {
      case Verdict.ok:
        return strings.ccOk;
      case Verdict.info:
        return row == CompanionRow.scope ? strings.ccLearningNote : strings.ccInfo;
      case Verdict.absent:
        return strings.ccAbsent;
      case Verdict.unreadable:
        return strings.ccUnreadable;
      case Verdict.fault || Verdict.advice:
        return switch (row) {
          CompanionRow.radio => strings.ccRadioFault(rules.radioName.isNotEmpty ? rules.radioName : '${rules.radio}'),
          CompanionRow.tx => v.reason == 'above' ? strings.ccTxAbove(v.expected) : strings.ccTxAmplified(v.expected),
          CompanionRow.name => strings.ccInfo,
          CompanionRow.scope => [
            v.reason == 'missing' ? strings.ccRegionMissing : strings.ccRegionOutside,
            v.expected.isEmpty ? strings.ccRegionPick : strings.ccRegionWant(wholeRegions(v.expected)),
          ].join(' '),
        };
    }
  }

  Widget _row(CompanionRow row, CompanionVerdict v, Guidelines rules, CompanionReadings r, StafettColors colors, TextStyle body, TextStyle muted) {
    final bad = v.verdict == Verdict.fault || v.verdict == Verdict.advice;
    final fix = fixFor(rules, r, row, picked: _stand);
    final id = row.name;
    return Padding(
      key: Key('cc-$id'),
      padding: const EdgeInsets.only(top: Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LabelRow(
            label: Text(_label(row), style: body),
            value: Text(
              _value(row, rules, r),
              key: Key('cc-$id-value'),
              textAlign: labelsStacked(context) ? TextAlign.start : TextAlign.end,
              style: body,
            ),
            beside: (label, value) => Row(children: [label, const SizedBox(width: Space.m), Expanded(child: value)]),
          ),
          const SizedBox(height: Space.xs),
          Container(
            padding: bad ? const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xs) : EdgeInsets.zero,
            decoration: bad
                ? BoxDecoration(
                    color: v.verdict == Verdict.fault ? colors.warning.withValues(alpha: 0.1) : colors.accent.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(Shape.bubble),
                  )
                : null,
            child: Row(
              children: [
                if (bad) ...[
                  Icon(Icons.error, size: 18, color: v.verdict == Verdict.fault ? colors.warning : colors.ink),
                  const SizedBox(width: Space.xs),
                ],
                Expanded(
                  child: Text(
                    _why(row, v, rules, r),
                    key: Key('cc-$id-why'),
                    style: (bad ? StafettType.metaBold : StafettType.meta).copyWith(
                      color: v.verdict == Verdict.fault ? colors.warning : (bad ? colors.ink : colors.inkMuted),
                    ),
                  ),
                ),
                if (fix != null)
                  OutlinedButton(key: Key('cc-$id-fix'), onPressed: _busy ? null : () => _fix(row, fix), child: Text(strings.glFix)),
              ],
            ),
          ),
          if (fix != null && row == CompanionRow.scope) Text(strings.ccRegionFixNote, style: muted),
          if (_fixed.contains(row)) Text(strings.ccFixed, key: Key('cc-$id-fixed'), style: muted),
          if (_notFixed.contains(row))
            Text(strings.ccNotFixed(_value(row, rules, r)), key: Key('cc-$id-notfixed'), style: StafettType.metaBold.copyWith(color: colors.warning)),
          if (_failed.contains(row)) Text(strings.ccFixFailed, key: Key('cc-$id-failed'), style: StafettType.metaBold.copyWith(color: colors.warning)),
        ],
      ),
    );
  }
}
