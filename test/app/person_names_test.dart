import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/person_names.dart';

/// LouHome's name as the field case had it (2026-12-19): 27 bytes of UTF-8, the last a zero width
/// joiner the setup left after the picture.
const louHome = 'SE-JKP-LouHome-AA04 \u{1F9D9}‍';

void main() {
  group('the form names are compared in', () {
    test('the joiner at the end of LouHome\'s name is left out', () {
      expect(sameName(louHome), 'SE-JKP-LouHome-AA04 \u{1F9D9}');
      expect(sameName(louHome), sameName('SE-JKP-LouHome-AA04 \u{1F9D9}'));
    });

    test('a cut emoji at the end is left out, so an older name kept with one is still the same name', () {
      expect(sameName('SE-JKP-LouHome-AA04 \uFFFD'), 'SE-JKP-LouHome-AA04');
    });

    test('every invisible character is left out, wherever it stands', () {
      for (final rune in [0x200B, 0x200C, 0x200D, 0x2060, 0xFE0E, 0xFE0F, 0xFEFF]) {
        final odd = 'Kar${String.fromCharCode(rune)}in';
        expect(sameName(odd), 'Karin', reason: 'U+${rune.toRadixString(16)}');
      }
      expect(sameName('\u{2764}️ Ada'), sameName('\u{2764} Ada'), reason: 'the picture selector');
      expect(sameName('﻿Ada​'), 'Ada');
    });

    test('a letter and its mark written apart are the letter written as one', () {
      const nfd = 'Gåseby', nfc = 'Gåseby';
      expect(nfd == nfc, isFalse, reason: 'two ways to write the same name');
      expect(sameName(nfd), nfc);
      expect(sameName('Ängö'), 'Ängö');
      expect(sameName('Renée'), sameName('Renée'));
      expect(sameName('x̊'), 'x̊', reason: 'a mark on a letter it has no form with stays');
      expect(sameName('̊a'), '̊a', reason: 'a mark with nothing before it stays');
    });

    test('the table of marks pairs each letter with one letter', () {
      expect(sameName('ĆćÑñÿŮůŘřň'), 'ĆćÑñÿŮůŘřň');
    });

    test('the spaces at the ends go, the ones inside stay, and case counts', () {
      expect(sameName('  Ada Lund  '), 'Ada Lund');
      expect(sameName('ada') == sameName('Ada'), isFalse);
      expect(sameName('‍'), '');
    });
  });

  group('a close name', () {
    test('the region part at the start is left out: a person who moved region is found', () {
      expect(closeOneOf('SE-JKG-LouHome-AA04 \u{1F9D9}', ['Karin', louHome, 'Nils']), 1);
      expect(closeOneOf('SE-0680-Strandängen', ['SE-JKP-Strandängen']), 0, reason: 'digits in the region part');
      expect(closeOneOf('LouHome-AA04', ['SE-JKP-LouHome-AA04']), 0, reason: 'one side without a region part');
    });

    test('only a part of the form XX-YYY- counts as a region part', () {
      expect(isClose('SEX-JKG-Bo', 'Bo'), isFalse, reason: 'three letters first');
      expect(isClose('S-JKG-Bo', 'Bo'), isFalse, reason: 'one letter first');
      expect(isClose('SE-JKPXY-Bo', 'Bo'), isFalse, reason: 'five letters second');
      expect(isClose('SE-J-Bo', 'Bo'), isFalse, reason: 'one letter second');
      expect(isClose('SE-JK-Bo', 'Bo'), isTrue);
      expect(isClose('SE-JKPX-Bo', 'Bo'), isTrue);
      expect(isClose('se-0680-Bo', 'Bo'), isTrue, reason: 'small letters and digits');
      expect(isClose('Ann SE-JKG-Bo', 'Ann Bo'), isFalse, reason: 'only at the start');
      expect(isClose('SE-ABC-', 'SE-XYZ-'), isFalse, reason: 'nothing after the region part is no name');
    });

    test('one or two letters apart, for names of six letters or more', () {
      expect(isClose('Karin Lund', 'Karin Lind'), isTrue);
      expect(isClose('Karin Lund', 'Karen Lind'), isTrue);
      expect(isClose('Karin Lund', 'Karen Lindh'), isFalse, reason: 'three apart');
      expect(isClose('Gustav', 'Gustaf'), isTrue, reason: 'six letters');
      expect(isClose('Nilss', 'Nils'), isFalse, reason: 'five letters');
      expect(isClose('Gustav', 'Gusta'), isFalse, reason: 'the other has five');
    });

    test('the edit distance counts adding, taking out and changing a letter, a picture as one', () {
      expect(editDistance('abc', 'abc'), 0);
      expect(editDistance('abc', 'abd'), 1);
      expect(editDistance('abc', 'ab'), 1);
      expect(editDistance('ab', 'abc'), 1);
      expect(editDistance('kitten', 'sitting'), 3);
      expect(editDistance('Ada \u{1F9D9}', 'Ada \u{1F600}'), 1);
      expect(editDistance('', 'abc'), 3);
    });

    test('two close names: no suggestion', () {
      expect(closeOneOf('Karin Lund', ['Karin Lind', 'Karin Lunds']), isNull);
      expect(closeOneOf('SE-JKG-Bo-1A', ['SE-JKP-Bo-1A', 'SE-SKA-Bo-1A']), isNull);
    });

    test('nobody close, and a name that is the same is no suggestion', () {
      expect(closeOneOf('Karin Lund', ['Nils', 'Tall-7 Mobile']), isNull);
      expect(closeOneOf('Karin Lund', ['Karin Lund']), isNull);
      expect(closeOneOf('Karin Lund‍', ['Karin Lund']), isNull, reason: 'that is the same name, not a close one');
      expect(closeOneOf('‍', ['Karin Lund']), isNull);
      expect(closeOneOf('Karin Lund', []), isNull);
    });
  });
}
