import 'dart:ui';

final RegExp _twoLetters = RegExp(r'^[A-Za-z]{2}$');

/// The phone's country as an ISO 3166-1 alpha-2 code in capitals, from its language setting. No
/// position is read. Null when the setting names no country, or a region of several ("es-419").
String? countryOf(Locale? locale) {
  final code = locale?.countryCode?.trim();
  if (code == null || !_twoLetters.hasMatch(code)) return null;
  return code.toUpperCase();
}
