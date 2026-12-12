import 'dart:ui';

final RegExp _twoLetters = RegExp(r'^[A-Za-z]{2}$');

/// The country named by the phone's language setting, as an ISO 3166-1 alpha-2 code in capitals.
/// Null when the setting names no country, or a region of several ("es-419"). This is where the
/// phone's owner chose their language from, not where the phone is: [chooseCountry] takes it last.
String? countryOf(Locale? locale) => _code(locale?.countryCode);

/// The country the phone is in, from the best of what it can say, in this order:
///
/// 1. [network]: the country of the mobile network it is on now (Android's network country). It
///    follows the phone abroad and needs no permission.
/// 2. [position]: the country at the phone's last known position, from the built-in map; only
///    there when the phone had no network country and the person allowed coarse location.
/// 3. [sim]: the country the SIM card is from: the home country, which is where most people are.
/// 4. [language]: the country of the language setting ([countryOf]), which says the least.
///
/// Each is two letters or nothing; anything else is passed over. Null when none says.
String? chooseCountry({String? network, String? position, String? sim, String? language}) =>
    _code(network) ?? _code(position) ?? _code(sim) ?? _code(language);

String? _code(String? value) {
  final code = value?.trim();
  if (code == null || !_twoLetters.hasMatch(code)) return null;
  return code.toUpperCase();
}
