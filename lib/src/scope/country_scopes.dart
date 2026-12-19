import '../radio/preset_table.dart';

/// The scope a country's community documents as its default, by ISO 3166-1 alpha-2 code: the
/// `scope` of the country's record in assets/presets.json ([presetTable], or [table]). Null where
/// the record has none, or there is no record: the app then sends without a scope. Never a parent
/// such as `eu`: a record that names one is left out of the table whole (recordProblems).
String? scopeForCountry(String? countryCode, {PresetTable? table}) => (table ?? presetTable)[countryCode]?.scope;

/// Every country's default scope in [presetTable], or [table].
Set<String> countryScopes({PresetTable? table}) => {
  for (final record in (table ?? presetTable).countries.values) ?record.scope,
};
