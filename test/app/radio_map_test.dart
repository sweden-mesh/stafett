import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/radio_map.dart';

void main() {
  test('the table: a country to its own community\'s front page', () {
    expect({for (final country in radioMapCountries) country: '${radioMapLink(country, languageCode: 'en')}'}, {
      'SE': 'https://meshcoresverige.se/en/',
      'FI': 'https://meshcore.fi/en/',
      'DK': 'https://meshguide.dk/',
      'NL': 'https://meshwiki.nl/',
      'CH': 'https://meshcore.ch/',
      'CZ': 'https://meshcore.cz/',
      'CA': 'https://meshcore.ca/',
    });
  });

  test('Sweden and Finland: the front page in the country\'s language, the English pages for every other', () {
    expect('${radioMapLink('SE', languageCode: 'sv')}', 'https://meshcoresverige.se/');
    expect('${radioMapLink('SE', languageCode: 'SV')}', 'https://meshcoresverige.se/');
    expect('${radioMapLink('SE', languageCode: 'en')}', 'https://meshcoresverige.se/en/');
    expect('${radioMapLink('SE', languageCode: 'fi')}', 'https://meshcoresverige.se/en/');
    expect('${radioMapLink('FI', languageCode: 'fi')}', 'https://meshcore.fi/');
    expect('${radioMapLink('FI', languageCode: 'sv')}', 'https://meshcore.fi/en/');
    // A site with no English pages named is the same in every language.
    expect('${radioMapLink('DK', languageCode: 'da')}', 'https://meshguide.dk/');
    expect('${radioMapLink('DK', languageCode: 'sv')}', 'https://meshguide.dk/');
  });

  test('a country that is not in the table, and no country, get MeshMapper\'s front page', () {
    for (final country in ['DE', 'FR', 'GB', 'US', 'AU', 'NO', 'XX', '']) {
      expect('${radioMapLink(country, languageCode: 'en')}', 'https://meshmapper.net/', reason: country);
    }
    expect('${radioMapLink(null, languageCode: 'sv')}', 'https://meshmapper.net/');
    expect(meshMapper.hasQuery, isFalse);
    expect('${radioMapLink('se', languageCode: 'sv')}', 'https://meshcoresverige.se/', reason: 'small letters are the same country');
  });

  test('a link carries nothing: https, a site and a path, no parameter', () {
    for (final country in radioMapCountries) {
      for (final language in ['sv', 'fi', 'en']) {
        final link = radioMapLink(country, languageCode: language);
        expect(link.scheme, 'https', reason: '$link');
        expect(link.hasQuery, isFalse, reason: '$link');
        expect(link.hasFragment, isFalse, reason: '$link');
        expect(link.userInfo, isEmpty, reason: '$link');
        expect(link.path, anyOf('/', '/en/'), reason: '$link');
      }
    }
  });
}
