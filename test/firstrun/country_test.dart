import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/firstrun/country.dart';
import 'package:stafett/src/firstrun/country_map.dart';

void main() {
  group('the country the phone is in', () {
    test('is the mobile network\'s country first, whatever the SIM or the language says', () {
      expect(chooseCountry(network: 'se', position: 'NO', sim: 'gb', language: 'GB'), 'SE');
    });

    test('is the position\'s country when there is no network country', () {
      expect(chooseCountry(network: '', position: 'SE', sim: 'GB', language: 'GB'), 'SE');
      expect(chooseCountry(network: null, position: 'se', language: 'GB'), 'SE');
    });

    test('is the SIM\'s country without a network or a position', () {
      expect(chooseCountry(network: '', position: null, sim: 'fi', language: 'GB'), 'FI');
    });

    test('is the language setting\'s country only when nothing else says', () {
      expect(chooseCountry(network: '', sim: '', language: 'GB'), 'GB');
      expect(chooseCountry(), isNull);
    });

    test('passes over anything that is not two letters', () {
      expect(chooseCountry(network: '310', position: 'SWE', sim: '-', language: 'DK'), 'DK');
    });
  });

  group('the built-in map', () {
    late CountryMap map;
    setUpAll(() => map = CountryMap.parse(File('assets/countries.json').readAsStringSync()));

    test('finds the country of a position inland', () {
      expect(map.countryAt(57.78, 14.16), 'SE'); // Jönköping
      expect(map.countryAt(59.33, 18.07), 'SE'); // Stockholm
      expect(map.countryAt(60.17, 24.94), 'FI'); // Helsinki
      expect(map.countryAt(59.91, 10.75), 'NO'); // Oslo
      expect(map.countryAt(52.52, 13.40), 'DE'); // Berlin
      expect(map.countryAt(48.86, 2.35), 'FR'); // Paris
      expect(map.countryAt(47.37, 8.54), 'CH'); // Zürich
      expect(map.countryAt(52.37, 4.90), 'NL'); // Amsterdam
      expect(map.countryAt(51.51, -0.13), 'GB'); // London
    });

    test('finds a shore or an island the coarse coast leaves out', () {
      expect(map.countryAt(55.68, 12.57), 'DK'); // Copenhagen, on the coast
      expect(map.countryAt(57.64, 18.30), 'SE'); // Visby, Gotland
      expect(map.countryAt(60.10, 19.94), 'FI'); // Mariehamn, Åland
      expect(map.countryAt(55.10, 14.70), 'DK'); // Rønne, Bornholm
    });

    test('says nothing far out at sea', () {
      expect(map.countryAt(45.0, -30.0), isNull); // the middle of the Atlantic
    });
  });
}
