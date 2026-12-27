import 'preset_table.dart';
import 'self_info.dart';

/// The four settings two radios must share to hear each other.
class RadioParameters {
  const RadioParameters({
    required this.frequencyKhz,
    required this.bandwidthHz,
    required this.spreadingFactor,
    required this.codingRate,
  });

  /// What [info] says the radio is set to.
  RadioParameters.of(SelfInfo info)
    : frequencyKhz = info.frequencyKhz,
      bandwidthHz = info.bandwidthHz,
      spreadingFactor = info.spreadingFactor,
      codingRate = info.codingRate;

  final int frequencyKhz;
  final int bandwidthHz;

  /// 5 to 12.
  final int spreadingFactor;

  /// 5 to 8, for 4/5 to 4/8.
  final int codingRate;

  /// The settings that are not as [other] has them.
  Set<RadioSetting> differsFrom(RadioParameters other) => {
    if (frequencyKhz != other.frequencyKhz) RadioSetting.frequency,
    if (bandwidthHz != other.bandwidthHz) RadioSetting.bandwidth,
    if (spreadingFactor != other.spreadingFactor) RadioSetting.spreadingFactor,
    if (codingRate != other.codingRate) RadioSetting.codingRate,
  };

  @override
  bool operator ==(Object other) =>
      other is RadioParameters &&
      other.frequencyKhz == frequencyKhz &&
      other.bandwidthHz == bandwidthHz &&
      other.spreadingFactor == spreadingFactor &&
      other.codingRate == codingRate;

  @override
  int get hashCode => Object.hash(frequencyKhz, bandwidthHz, spreadingFactor, codingRate);

  @override
  String toString() =>
      '${frequencyKhz / 1000} MHz, ${bandwidthHz / 1000} kHz, SF$spreadingFactor, CR$codingRate';
}

/// One of the four settings.
enum RadioSetting { frequency, bandwidth, spreadingFactor, codingRate }

/// 869.618 MHz, 62.5 kHz, SF8, CR8: what most of Europe uses (groundwork, 2026-12-03).
const RadioParameters europeNarrow = RadioParameters(
  frequencyKhz: 869618,
  bandwidthHz: 62500,
  spreadingFactor: 8,
  codingRate: 8,
);

/// What the preset check found.
sealed class PresetCheck {
  const PresetCheck();
}

/// The radio is set as is usual in the country. The app says nothing.
class PresetFine extends PresetCheck {
  const PresetFine();
}

/// No country was given, or one with no preset in the table. The app says nothing.
class PresetUnknownCountry extends PresetCheck {
  const PresetUnknownCountry();
}

/// The country has several presets and none is the whole country's (Portugal's two networks, the
/// Australian states). No change is offered: a wrong one takes a working radio off its mesh.
class PresetSeveral extends PresetCheck {
  const PresetSeveral(this.options);

  final List<NamedPreset> options;
}

/// Radios nearby are heard with the radio as it is set, so it is on the mesh here, whatever the
/// country's usual settings are: a city or a state may differ from its country (Hamburg, Southern
/// California, British Columbia; planning/newcomer-app/presets-by-location-20261219.md). The app
/// says nothing.
class PresetHeardNearby extends PresetCheck {
  const PresetHeardNearby();
}

/// The radio is set otherwise than is usual in the country: one sentence, and one button that
/// calls `RadioSession.setRadioParameters` with [suggested].
class PresetMismatch extends PresetCheck {
  const PresetMismatch({required this.current, required this.suggested, required this.differs});

  final RadioParameters current;
  final RadioParameters suggested;

  /// The settings that are not as [suggested] has them. Never empty.
  final Set<RadioSetting> differs;

  @override
  String toString() => 'PresetMismatch($current, usual: $suggested)';
}

/// Compares the radio's settings with what is usual in [countryCode] (ISO 3166-1 alpha-2, any
/// case; the caller takes it from the phone's locale, never from a position). No I/O, and nothing
/// is changed: the owner's press of the button does that. [table] is the country records, as
/// assets/presets.json has them ([presetTable] in the app).
///
/// [repeatersHeard] is how many radios nearby that pass messages on were heard lately (the status
/// line's count, which forgets a radio 30 minutes after it was heard). With any heard, no change is
/// offered: the radio already reaches the mesh where it is (operator 2026-12-19, backlog
/// NEWCOMER-APP-13).
PresetCheck checkPreset(SelfInfo info, String? countryCode, {required int repeatersHeard, required PresetTable table}) {
  final record = table[countryCode];
  final options = record?.allPresets ?? const <NamedPreset>[];
  if (options.isEmpty) return const PresetUnknownCountry();
  if (repeatersHeard > 0) return const PresetHeardNearby();
  final usual = record!.national;
  if (usual == null) return PresetSeveral(options);
  final current = RadioParameters.of(info);
  final differs = current.differsFrom(usual);
  if (differs.isEmpty) return const PresetFine();
  return PresetMismatch(current: current, suggested: usual, differs: differs);
}
