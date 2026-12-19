import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/preset_table.dart';
import 'package:stafett/src/scope/country_scopes.dart';
import 'package:stafett/src/scope/region_announcement.dart';
import 'package:stafett/src/scope/scope_engine.dart';

const minute = 60 * 1000;

RegionAnnouncement from(String repeater, String region, [double snr = 5]) =>
    RegionAnnouncement(repeater: repeater, region: region, snr: snr);

Uint8List frame(List<int> payload, {int snr4 = 50}) => Uint8List.fromList([0x8E, snr4, 0xEB, 0xFF, ...payload]);

List<int> announcement(String name, {List<int> prefix = const [0xF4, 0x15, 0x47, 0x3D]}) =>
    [0xD0, 0, 0, 0, 0, ...prefix, 0x9C, 0xD8, name.length, ...name.codeUnits];

void main() {
  group('the announcement frame', () {
    test('the frame seen on the air is read', () {
      final a = RegionAnnouncement.fromPushFrame(frame(announcement('test')))!;
      expect(a.repeater, 'f415473d');
      expect(a.region, 'test');
      expect(a.snr, 12.5);
    });

    test('a negative SNR is read as negative', () {
      expect(RegionAnnouncement.fromPushFrame(frame(announcement('se'), snr4: 0xF0))!.snr, -4);
    });

    test('other frames are not announcements', () {
      expect(RegionAnnouncement.fromPushFrame(Uint8List.fromList([0x88, 1, 2, 3])), isNull);
      expect(RegionAnnouncement.fromPushFrame(frame([0xC0, ...announcement('se').skip(1)])), isNull);
    });

    test('a short frame, an empty name and a name longer than the frame are refused', () {
      expect(RegionAnnouncement.fromPushFrame(frame(announcement('se').sublist(0, 11))), isNull);
      expect(RegionAnnouncement.fromPushFrame(frame(announcement(''))), isNull);
      final cut = announcement('se-jkp');
      expect(RegionAnnouncement.fromPushFrame(frame(cut.sublist(0, cut.length - 1))), isNull);
    });

    test('a name with other characters is refused', () {
      for (final name in ['SE', 'se jkp', '#se', 'se-', '-se', 'sé']) {
        expect(RegionAnnouncement.fromPushFrame(frame(announcement(name))), isNull, reason: name);
      }
    });
  });

  group('the country table', () {
    test('Sweden is se, in either case; an unlisted or unknown country has none', () {
      expect(scopeForCountry('SE'), 'se');
      expect(scopeForCountry('se'), 'se');
      expect(scopeForCountry('US'), isNull);
      expect(scopeForCountry(null), isNull);
    });

    test('is read from the presets file: a country with a scope there has it, one without has none', () {
      final defaults = {
        for (final code in ['SE', 'NO', 'FI', 'DK', 'NL', 'CH', 'BE', 'CZ', 'SK', 'SI', 'BG', 'IE', 'DE', 'FR', 'GB']) code: scopeForCountry(code),
      };
      expect(defaults, {
        'SE': 'se', 'NO': 'no', 'FI': 'fi', 'DK': 'dk', 'NL': 'nl', 'CH': 'ch', 'BE': 'be', 'CZ': 'cz', 'SK': 'sk', //
        'SI': 'si', 'BG': 'bg', 'IE': 'ioi', 'DE': null, 'FR': null, 'GB': null,
      });
      expect(countryScopes(), {'se', 'no', 'fi', 'dk', 'nl', 'ch', 'be', 'cz', 'sk', 'si', 'bg', 'ioi'});
    });

    test('follows the table it is given, and gives none for an empty one', () {
      final table = PresetTable({'XY': CountryRecord(presets: [], scope: 'xy', sources: ['https://a.example/x'], checked: '2026-12-19')});
      expect(scopeForCountry('xy', table: table), 'xy');
      expect(countryScopes(table: table), {'xy'});
      expect(scopeForCountry('SE', table: PresetTable.empty), isNull);
      expect(countryScopes(table: PresetTable.empty), isEmpty);
    });
  });

  group('what the engine chooses', () {
    test('nothing heard: the country default, and no scope where the country has none', () {
      expect(ScopeEngine(countryCode: 'SE').choice(0), const ScopeChoice('se', ScopeSource.country));
      expect(ScopeEngine(countryCode: 'US').choice(0), const ScopeChoice(null, ScopeSource.none));
      expect(ScopeEngine().choice(0), const ScopeChoice(null, ScopeSource.none));
    });

    test('one announcement is taken at once', () {
      final e = ScopeEngine(countryCode: 'SE')..heardAnnouncement(from('a', 'se-jkp'), 0);
      expect(e.choice(0), const ScopeChoice('se-jkp', ScopeSource.learned));
    });

    test('a tie keeps the region in use', () {
      final e = ScopeEngine()
        ..heardAnnouncement(from('a', 'east'), 0)
        ..heardAnnouncement(from('b', 'west', 20), minute);
      expect(e.choice(minute).scope, 'east');
    });

    test('a strict majority switches at once', () {
      final e = ScopeEngine()
        ..heardAnnouncement(from('a', 'east'), 0)
        ..heardAnnouncement(from('b', 'west'), minute)
        ..heardAnnouncement(from('c', 'west'), 2 * minute);
      expect(e.choice(2 * minute).scope, 'west');
    });

    test('a repeater has one vote: its latest announcement', () {
      final e = ScopeEngine()
        ..heardAnnouncement(from('a', 'east'), 0)
        ..heardAnnouncement(from('b', 'west'), 1)
        ..heardAnnouncement(from('b', 'west'), 2)
        ..heardAnnouncement(from('b', 'west'), 3);
      expect(e.choice(3).scope, 'east');
      e.heardAnnouncement(from('a', 'west'), 4);
      expect(e.choice(4).scope, 'west');
    });

    test('a vote counts for 30 minutes, to the millisecond', () {
      final e = ScopeEngine()
        ..heardAnnouncement(from('a', 'east'), 0)
        ..heardAnnouncement(from('b', 'east'), 0)
        ..heardAnnouncement(from('c', 'west'), 10 * minute);
      expect(e.choice(10 * minute).scope, 'east');
      // at exactly 30 minutes the two old votes still count: 2 east, 2 west, a tie, east is kept
      e.heardAnnouncement(from('d', 'west'), ScopeEngine.voteWindow);
      expect(e.choice(ScopeEngine.voteWindow).scope, 'east');
      // one millisecond later they are gone: west has every vote
      e.heardAnnouncement(from('d', 'west'), ScopeEngine.voteWindow + 1);
      expect(e.choice(ScopeEngine.voteWindow + 1).scope, 'west');
    });

    test('with nothing in use and no majority: the stronger signal, then the name', () {
      ScopeEngine tied(double eastSnr, double westSnr) => ScopeEngine()
        ..heardAnnouncement(from('c', 'north'), 0)
        ..heardAnnouncement(from('d', 'north'), 0)
        ..heardAnnouncement(from('a', 'east', eastSnr), 0)
        ..heardAnnouncement(from('b', 'west', westSnr), 0)
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2) // north is dropped and blocked; east and west tie
        ..heardAnnouncement(from('a', 'east', eastSnr), 3);
      expect(tied(3, 9).choice(3).scope, 'west');
      expect(tied(9, 3).choice(3).scope, 'east');
      expect(tied(5, 5).choice(3).scope, 'east');
    });

    test('silence does not drop the learned region: kept after a week (operator 2026-12-19)', () {
      final e = ScopeEngine(countryCode: 'SE')..heardAnnouncement(from('a', 'se-jkp'), 0);
      const week = 7 * 24 * 60 * 60 * 1000;
      expect(e.choice(week), const ScopeChoice('se-jkp', ScopeSource.learned));
      expect(e.learned, 'se-jkp');
      expect(e.learnedAt, 0);
    });

    test("the owner's choice rules, and handing it back returns to what was learned", () {
      final e = ScopeEngine(countryCode: 'SE', chosen: 'mine')..heardAnnouncement(from('a', 'se-jkp'), 0);
      expect(e.choice(0), const ScopeChoice('mine', ScopeSource.chosen));
      e.chosen = null;
      expect(e.choice(0).scope, 'se-jkp');
      e.chosen = '';
      expect(e.choice(0).scope, 'se-jkp');
    });
  });

  group('messages nobody repeats', () {
    ScopeEngine learned() => ScopeEngine(countryCode: 'SE')..heardAnnouncement(from('a', 'se-jkp'), 0);

    test('one miss changes nothing', () {
      final e = learned()
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1);
      expect(e.choice(1).scope, 'se-jkp');
    });

    test('two misses in a row drop the region at once, down to the country default', () {
      final e = learned()
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2);
      expect(e.choice(2), const ScopeChoice('se', ScopeSource.country));
    });

    test('a repeat between two misses starts the count again', () {
      final e = learned()
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: true, now: 2)
        ..floodOutcome(repeated: false, now: 3);
      expect(e.choice(3).scope, 'se-jkp');
    });

    test('with no repeater heard relaying, misses prove nothing', () {
      final e = learned()
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2);
      expect(e.choice(2).scope, 'se-jkp');
    });

    test('relaying heard more than 10 minutes ago does not count', () {
      final e = learned()..heardRelay(0);
      final late = ScopeEngine.relayHeardWindow + 1;
      e
        ..floodOutcome(repeated: false, now: late)
        ..floodOutcome(repeated: false, now: late + 1);
      expect(e.choice(late + 1).scope, 'se-jkp');
      e
        ..heardRelay(late + 2)
        ..floodOutcome(repeated: false, now: late + 3)
        ..floodOutcome(repeated: false, now: late + 4);
      expect(e.choice(late + 4).scope, 'se');
    });

    test('a dropped region is not taken again for 30 minutes, then it is', () {
      final e = learned()
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2)
        ..heardAnnouncement(from('a', 'se-jkp'), 3);
      expect(e.choice(3).scope, 'se');
      e.heardAnnouncement(from('a', 'se-jkp'), 2 + ScopeEngine.blockTime - 1);
      expect(e.choice(2 + ScopeEngine.blockTime - 1).scope, 'se');
      e.heardAnnouncement(from('a', 'se-jkp'), 2 + ScopeEngine.blockTime);
      expect(e.choice(2 + ScopeEngine.blockTime).scope, 'se-jkp');
    });

    test('while one region is blocked, another that is announced is taken', () {
      final e = learned()
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2)
        ..heardAnnouncement(from('b', 'se-vg'), 3);
      expect(e.choice(3).scope, 'se-vg');
    });

    test('the country default is dropped the same way, down to no scope, and comes back', () {
      final e = ScopeEngine(countryCode: 'SE')
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2);
      expect(e.choice(2), const ScopeChoice(null, ScopeSource.none));
      expect(e.choice(2 + ScopeEngine.blockTime).scope, 'se');
    });

    test('with no scope in use, misses are not counted', () {
      final e = ScopeEngine()
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2)
        ..heardAnnouncement(from('a', 'east'), 3)
        ..floodOutcome(repeated: false, now: 4);
      expect(e.choice(4).scope, 'east');
    });

    test("the owner's choice is never dropped", () {
      final e = ScopeEngine(chosen: 'mine')
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2);
      expect(e.choice(2).scope, 'mine');
    });

    test("misses under the owner's choice do not block that region for the engine", () {
      final e = ScopeEngine(chosen: 'se-jkp')
        ..heardAnnouncement(from('a', 'se-jkp'), 0)
        ..heardRelay(0)
        ..floodOutcome(repeated: false, now: 1)
        ..floodOutcome(repeated: false, now: 2)
        ..chosen = null;
      expect(e.choice(2), const ScopeChoice('se-jkp', ScopeSource.learned));
    });
  });
}
