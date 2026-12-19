import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/preset.dart';
import 'package:stafett/src/radio/preset_table.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/radio/self_info.dart';

import 'support.dart';

const cmdSetRadio = 11;

/// A radio's self info with these settings; the test radio's own are Europe's.
SelfInfo radioWith({int khz = 869618, int hz = 62500, int sf = 8, int cr = 8}) => SelfInfo.parse(
  Uint8List.fromList(selfInfoFrame()),
).withRadio(frequencyKhz: khz, bandwidthHz: hz, spreadingFactor: sf, codingRate: cr);

void main() {
  group('the table', () {
    test('keeps the seven countries it had, on 869.618 MHz, 62.5 kHz, SF8, CR8', () {
      for (final code in ['SE', 'FI', 'DK', 'CH', 'FR', 'DE', 'GB']) {
        expect(presetTable[code]!.national, europeNarrow, reason: code);
      }
    });

    test('the Netherlands, Czechia and Slovakia are on SF7, CR5, not on EU/UK Narrow', () {
      expect(presetTable['NL']!.national, const RadioParameters(frequencyKhz: 869618, bandwidthHz: 62500, spreadingFactor: 7, codingRate: 5));
      expect(presetTable['CZ']!.national, const RadioParameters(frequencyKhz: 869432, bandwidthHz: 62500, spreadingFactor: 7, codingRate: 5));
      expect(presetTable['SK']!.national, const RadioParameters(frequencyKhz: 869618, bandwidthHz: 62500, spreadingFactor: 7, codingRate: 5));
    });

    test('leaves out every country without two sources for a preset', () {
      for (final code in ['IT', 'ES', 'EE', 'HU', 'LT', 'NO', 'IS', 'JP', 'NZ', 'TW', 'TH']) {
        expect(presetTable[code]?.allPresets ?? const [], isEmpty, reason: code);
        expect(checkPreset(radioWith(khz: 433000), code, repeatersHeard: 0, table: presetTable), isA<PresetUnknownCountry>(), reason: code);
      }
    });
  });

  group('several presets', () {
    test('Portugal has two networks and no national one: no change offered', () {
      final found = checkPreset(radioWith(khz: 433000), 'PT', repeatersHeard: 0, table: presetTable);
      expect(found, isA<PresetSeveral>());
      expect((found as PresetSeveral).options.map((p) => p.id), ['pt-433', 'pt-868']);
    });

    test('Australia has a preset per state only: no change offered', () {
      final found = checkPreset(radioWith(), 'AU', repeatersHeard: 0, table: presetTable);
      expect((found as PresetSeveral).options.map((p) => p.id), ['au-mid', 'au-sa-wa']);
    });

    test('a country with sub-areas but one national preset is offered the national one', () {
      final found = checkPreset(radioWith(), 'US', repeatersHeard: 0, table: presetTable) as PresetMismatch;
      expect(found.suggested, const RadioParameters(frequencyKhz: 910525, bandwidthHz: 62500, spreadingFactor: 7, codingRate: 5));
      expect(presetTable['US']!.subAreas.single.presets, isEmpty);
    });

    test('a radio that hears radios nearby is told nothing, split or not', () {
      expect(checkPreset(radioWith(), 'PT', repeatersHeard: 1, table: presetTable), isA<PresetHeardNearby>());
    });

    test('Norway has a scope and no preset: unknown', () {
      expect(checkPreset(radioWith(khz: 433000), 'NO', repeatersHeard: 0, table: presetTable), isA<PresetUnknownCountry>());
      expect(presetTable['NO']!.scope, 'no');
    });

    test('with the empty table every country is unknown', () {
      expect(checkPreset(radioWith(khz: 433000), 'SE', repeatersHeard: 0, table: PresetTable.empty), isA<PresetUnknownCountry>());
    });
  });

  group('the check', () {
    test('a radio set as its country is: fine', () {
      for (final code in presetTable.countries.keys.where((c) => presetTable[c]!.national == europeNarrow)) {
        expect(checkPreset(radioWith(), code, repeatersHeard: 0, table: presetTable), isA<PresetFine>(), reason: code);
      }
    });

    test('the country code is read in any case and with spaces around', () {
      expect(checkPreset(radioWith(), 'se', repeatersHeard: 0, table: presetTable), isA<PresetFine>());
      expect(checkPreset(radioWith(), ' Se ', repeatersHeard: 0, table: presetTable), isA<PresetFine>());
      expect(checkPreset(radioWith(sf: 7), 'gb', repeatersHeard: 0, table: presetTable), isA<PresetMismatch>());
    });

    test('no country, or one not in the table: unknown, whatever the radio is set to', () {
      for (final code in [null, '', 'XX', 'SWE', 'S']) {
        expect(checkPreset(radioWith(), code, repeatersHeard: 0, table: presetTable), isA<PresetUnknownCountry>(), reason: '$code');
        expect(checkPreset(radioWith(khz: 910525, sf: 7, cr: 5), code, repeatersHeard: 0, table: presetTable), isA<PresetUnknownCountry>(), reason: '$code');
      }
    });

    test('each setting that differs alone makes a mismatch, and is named', () {
      final cases = {
        RadioSetting.frequency: radioWith(khz: 869525),
        RadioSetting.bandwidth: radioWith(hz: 125000),
        RadioSetting.spreadingFactor: radioWith(sf: 7),
        RadioSetting.codingRate: radioWith(cr: 5),
      };
      cases.forEach((setting, info) {
        final found = checkPreset(info, 'SE', repeatersHeard: 0, table: presetTable);
        expect(found, isA<PresetMismatch>(), reason: setting.name);
        expect((found as PresetMismatch).differs, {setting});
        expect(found.suggested, europeNarrow);
        expect(found.current, RadioParameters.of(info));
      });
    });

    test('a radio on the American settings in Sweden: everything but the bandwidth differs', () {
      final found = checkPreset(radioWith(khz: 910525, sf: 7, cr: 5), 'SE', repeatersHeard: 0, table: presetTable) as PresetMismatch;
      expect(found.differs, {RadioSetting.frequency, RadioSetting.spreadingFactor, RadioSetting.codingRate});
      expect(found.current, const RadioParameters(frequencyKhz: 910525, bandwidthHz: 62500, spreadingFactor: 7, codingRate: 5));
      expect(found.suggested, europeNarrow);
      expect(found.toString(), 'PresetMismatch(910.525 MHz, 62.5 kHz, SF7, CR5, usual: 869.618 MHz, 62.5 kHz, SF8, CR8)');
    });

    test('a frequency one kHz off is a mismatch', () {
      expect(checkPreset(radioWith(khz: 869617), 'SE', repeatersHeard: 0, table: presetTable), isA<PresetMismatch>());
      expect(checkPreset(radioWith(khz: 869619), 'SE', repeatersHeard: 0, table: presetTable), isA<PresetMismatch>());
      expect(checkPreset(radioWith(hz: 62501), 'SE', repeatersHeard: 0, table: presetTable), isA<PresetMismatch>());
    });
  });

  group('radio parameters', () {
    test('are read from the self info', () {
      final p = RadioParameters.of(radioWith(khz: 1, hz: 2, sf: 3, cr: 4));
      expect([p.frequencyKhz, p.bandwidthHz, p.spreadingFactor, p.codingRate], [1, 2, 3, 4]);
    });

    test('are equal when all four are', () {
      const a = RadioParameters(frequencyKhz: 1, bandwidthHz: 2, spreadingFactor: 3, codingRate: 4);
      expect(a, const RadioParameters(frequencyKhz: 1, bandwidthHz: 2, spreadingFactor: 3, codingRate: 4));
      expect(a.hashCode, const RadioParameters(frequencyKhz: 1, bandwidthHz: 2, spreadingFactor: 3, codingRate: 4).hashCode);
      expect(a, isNot(const RadioParameters(frequencyKhz: 9, bandwidthHz: 2, spreadingFactor: 3, codingRate: 4)));
      expect(a, isNot(const RadioParameters(frequencyKhz: 1, bandwidthHz: 9, spreadingFactor: 3, codingRate: 4)));
      expect(a, isNot(const RadioParameters(frequencyKhz: 1, bandwidthHz: 2, spreadingFactor: 9, codingRate: 4)));
      expect(a, isNot(const RadioParameters(frequencyKhz: 1, bandwidthHz: 2, spreadingFactor: 3, codingRate: 9)));
    });

    test('the self info with other settings keeps everything else', () {
      final before = SelfInfo.parse(Uint8List.fromList(selfInfoFrame()));
      final after = before.withRadio(frequencyKhz: 910525, bandwidthHz: 125000, spreadingFactor: 7, codingRate: 5);
      expect([after.frequencyKhz, after.bandwidthHz, after.spreadingFactor, after.codingRate], [910525, 125000, 7, 5]);
      expect(after.name, before.name);
      expect(after.publicKey, before.publicKey);
      expect(after.txPower, before.txPower);
      expect(after.maxTxPower, before.maxTxPower);
      expect(after.latitude, before.latitude);
      expect(after.longitude, before.longitude);
      expect(after.advertType, before.advertType);
      expect(after.multiAcks, before.multiAcks);
      expect(after.advertLocationPolicy, before.advertLocationPolicy);
      expect(after.telemetryModes, before.telemetryModes);
      expect(after.manualAddContacts, before.manualAddContacts);
    });
  });

  group('setting the radio', () {
    const american = RadioParameters(frequencyKhz: 910525, bandwidthHz: 62500, spreadingFactor: 7, codingRate: 5);

    test('sends command 11: kHz and Hz in 4 bytes each, SF, CR, and no repeat byte', () async {
      final (link, session) = await started({cmdSetRadio: [ok]});
      await session.setRadioParameters(american);
      expect(link.sent.last, [cmdSetRadio, ...u32(910525), ...u32(62500), 7, 5]);
      expect(link.sent.last.length, 11);
      expect(link.sent.where((f) => f[0] == cmdSetRadio), hasLength(1));
    });

    test('on OK the self info has the new settings, and the check is fine', () async {
      final (_, session) = await started({cmdSetRadio: [ok]});
      await session.setRadioParameters(american);
      expect(RadioParameters.of(session.selfInfo!), american);
      expect(session.selfInfo!.name, 'Räven');
      final found = checkPreset(session.selfInfo!, 'SE', repeatersHeard: 0, table: presetTable) as PresetMismatch;
      await session.setRadioParameters(found.suggested);
      expect(checkPreset(session.selfInfo!, 'SE', repeatersHeard: 0, table: presetTable), isA<PresetFine>());
    });

    test('a radio that refuses throws, and the self info stays', () async {
      final (_, session) = await started({cmdSetRadio: [[1, 6]]});
      await expectLater(session.setRadioParameters(american), throwsA(isA<RadioRefused>()));
      expect(RadioParameters.of(session.selfInfo!), europeNarrow);
    });

    test('before the start it throws and sends nothing', () async {
      final (link, session) = await started();
      link.drop();
      await pumpEventQueue();
      final sent = link.sent.length;
      await expectLater(session.setRadioParameters(american), throwsA(isA<RadioNotStarted>()));
      expect(link.sent.length, sent);
    });

    test('the start and the check never send it', () async {
      final (link, session) = await started();
      checkPreset(session.selfInfo!.withRadio(frequencyKhz: 433000, bandwidthHz: 125000, spreadingFactor: 9, codingRate: 5), 'SE', repeatersHeard: 0, table: presetTable);
      await pumpEventQueue();
      expect(link.sent.where((f) => f[0] == cmdSetRadio), isEmpty);
    });
  });

  group('radios nearby heard', () {
    test('a radio that hears radios nearby is offered no change, whatever the country usually has', () {
      expect(checkPreset(radioWith(khz: 910525, sf: 7, cr: 5), 'SE', repeatersHeard: 1, table: presetTable), isA<PresetHeardNearby>());
      expect(checkPreset(radioWith(khz: 910525, sf: 7, cr: 5), 'SE', repeatersHeard: 0, table: presetTable), isA<PresetMismatch>());
    });

    test('an unknown country stays unknown with radios heard', () {
      expect(checkPreset(radioWith(), 'ZZ', repeatersHeard: 3, table: presetTable), isA<PresetUnknownCountry>());
    });
  });
}
