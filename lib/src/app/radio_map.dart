/// Where a country's own MeshCore community shows its radios, for "See where radios are".
///
/// A country is here when its community's own site covers the country. The link is the site's
/// front page. Two sites are written in the country's language and have their English pages under
/// `/en/`: a phone in another language gets those.
///
/// A link is opened in the phone's browser and carries nothing: no position, no name, no
/// parameter of any kind.
const Map<String, String> _sites = {
  'SE': 'https://meshcoresverige.se/',
  'FI': 'https://meshcore.fi/',
  'DK': 'https://meshguide.dk/',
  'NL': 'https://meshwiki.nl/',
  'CH': 'https://meshcore.ch/',
  'CZ': 'https://meshcore.cz/',
  'CA': 'https://meshcore.ca/',
};

/// The countries whose site has English pages under `/en/`, by the language the front page is in.
const Map<String, String> _ownLanguage = {'SE': 'sv', 'FI': 'fi'};

/// The countries that have a site of their own.
Iterable<String> get radioMapCountries => _sites.keys;

/// MeshMapper's front page, where a visitor picks the part of the world to see: the link for every
/// country that has no site of its own in [_sites], and for no country.
final Uri meshMapper = Uri.parse('https://meshmapper.net/');

/// The link for the phone's country ([countryCode], two letters, as `countryOf` gives it) and
/// language: the country's own site, else [meshMapper].
Uri radioMapLink(String? countryCode, {required String languageCode}) {
  final country = countryCode?.toUpperCase();
  final site = _sites[country];
  if (site == null) return meshMapper;
  final own = _ownLanguage[country];
  final english = own != null && languageCode.toLowerCase() != own;
  return Uri.parse(english ? '${site}en/' : site);
}
