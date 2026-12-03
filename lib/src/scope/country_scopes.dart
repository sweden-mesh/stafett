/// The scope a country's community documents as its default, by ISO 3166-1 alpha-2 code.
///
/// A country is listed only when a community site documents the default (groundwork, 2026-12-03).
/// Everywhere else the app sends without a scope.
const Map<String, String> countryScopes = {
  'SE': 'se',
  'FI': 'fi',
  'DK': 'dk',
  'NL': 'nl',
  'CH': 'ch',
  'FR': 'fr',
  'DE': 'de',
  'GB': 'gb',
};

String? scopeForCountry(String? countryCode) => countryScopes[countryCode?.toUpperCase()];
