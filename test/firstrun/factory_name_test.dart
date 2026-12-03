import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/firstrun/country.dart';
import 'package:stafett/src/firstrun/factory_name.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/radios.dart';
import 'package:stafett/src/radio/radio_session.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

void main() {
  const key = [0x1A, 0x2B, 0x0C, 0xD4, 0x55, 0x66];

  group('a name the firmware gave', () {
    test('the first 4 bytes of the radio\'s key as hex, in capitals or not', () {
      expect(looksLikeFactoryName('1A2B0CD4', key), isTrue);
      expect(looksLikeFactoryName('1a2b0cd4', key), isTrue);
      expect(looksLikeFactoryName(' 1A2B0CD4 ', key), isTrue);
    });

    test('the hex of another key is somebody\'s chosen name', () {
      expect(looksLikeFactoryName('1A2B0CD5', key), isFalse);
      expect(looksLikeFactoryName('2B0CD455', key), isFalse, reason: 'the first 4 bytes, not any 4');
      expect(looksLikeFactoryName('1A2B0C', key), isFalse);
      expect(looksLikeFactoryName('1A2B0CD455', key), isFalse);
    });

    test('NONAME, one board\'s build name, and no name at all', () {
      expect(looksLikeFactoryName('NONAME', key), isTrue);
      expect(looksLikeFactoryName('ME25LS01 Chat', key), isTrue);
      expect(looksLikeFactoryName('', key), isTrue);
      expect(looksLikeFactoryName('   ', key), isTrue);
      expect(looksLikeFactoryName('Noname', key), isFalse);
    });

    test('a board address: 12 hex digits in capitals, and nothing near it', () {
      expect(looksLikeFactoryName('C45BBE001A2B', key), isTrue);
      expect(looksLikeFactoryName('c45bbe001a2b', key), isFalse);
      expect(looksLikeFactoryName('C45BBE001A2', key), isFalse);
      expect(looksLikeFactoryName('C45BBE001A2B0', key), isFalse);
      expect(looksLikeFactoryName('C45BBE001A2G', key), isFalse);
      expect(looksLikeFactoryName('xC45BBE001A2B', key), isFalse);
    });

    test('a chosen name is left alone, and a key too short to compare is no match', () {
      expect(looksLikeFactoryName('Tall-7 Mobile', key), isFalse);
      expect(looksLikeFactoryName('1A2B0C', const [0x1A, 0x2B, 0x0C]), isFalse);
    });
  });

  group('the length of a name', () {
    const limit = RadioSession.maxNameBytes;

    test('is counted in UTF-8 bytes, without the spaces around it', () {
      expect(nameBytes('Tall-7'), 6);
      expect(nameBytes('  Tall-7 '), 6);
      expect(nameBytes('Räven'), 6);
      expect(nameBytes('山'), 3);
    });

    test('31 bytes fit and 32 do not', () {
      expect(limit, 31);
      expect(nameProblem('a' * 31, limit: limit), isNull);
      expect(nameProblem('a' * 32, limit: limit), NameProblem.tooLong);
      expect(nameProblem('${'å' * 15}a', limit: limit), isNull, reason: '15 letters of 2 bytes and one of 1');
      expect(nameProblem('å' * 16, limit: limit), NameProblem.tooLong, reason: '16 letters, 32 bytes');
    });

    test('no name is a problem too', () {
      expect(nameProblem('', limit: limit), NameProblem.empty);
      expect(nameProblem('   ', limit: limit), NameProblem.empty);
      expect(nameProblem('a', limit: limit), isNull);
    });
  });

  group('the country from the phone\'s language setting', () {
    test('is the setting\'s country, in capitals', () {
      expect(countryOf(const Locale('sv', 'SE')), 'SE');
      expect(countryOf(const Locale('en', 'gb')), 'GB');
    });

    test('is unknown without a country, and for a region of several countries', () {
      expect(countryOf(null), isNull);
      expect(countryOf(const Locale('en')), isNull);
      expect(countryOf(const Locale('es', '419')), isNull);
      expect(countryOf(const Locale('en', '')), isNull);
      expect(countryOf(const Locale('en', 'USA')), isNull);
      expect(countryOf(const Locale('en', 'S')), isNull);
    });
  });

  group('the remembered radio', () {
    test('comes back as it was saved, Bluetooth or cable', () {
      for (final radio in const [
        KeptRadio(RadioKind.bluetooth, 'C4:5B:BE:00:1A:2B', name: 'MeshCore-1A2B'),
        KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'),
        KeptRadio(RadioKind.bluetooth, 'C4:5B:BE:00:1A:2B'),
      ]) {
        expect(KeptRadio.read(radio.written), radio);
        expect(KeptRadio.read(radio.written)!.kind, radio.kind);
      }
    });

    test('a name with a line break is kept on one line', () {
      const radio = KeptRadio(RadioKind.bluetooth, 'id', name: 'Tall\n7');
      expect(KeptRadio.read(radio.written), const KeptRadio(RadioKind.bluetooth, 'id', name: 'Tall 7'));
    });

    test('nothing saved, and anything else, is no radio', () {
      expect(KeptRadio.read(null), isNull);
      expect(KeptRadio.read(''), isNull);
      expect(KeptRadio.read('ble\n\nname'), isNull, reason: 'no id');
      expect(KeptRadio.read('tcp\nid\nname'), isNull);
      expect(KeptRadio.read('ble\nid'), isNull);
      expect(KeptRadio.read('ble\nid\nname\nmore'), isNull);
    });

    test('is kept in the store, and taken away with null', () async {
      final store = MemoryChatStore();
      expect(await store.loadKeptRadio(), isNull);
      const radio = KeptRadio(RadioKind.usb, '/dev/ttyACM0', name: 'Heltec V3');
      await store.saveKeptRadio(radio);
      expect(await store.loadKeptRadio(), radio);
      await store.saveKeptRadio(null);
      expect(await store.loadKeptRadio(), isNull);
    });

    test('what was done is remembered per radio key, and the steps once', () async {
      final store = MemoryChatStore();
      const other = [9, 9, 9, 9];
      expect(await store.advertSent(key), isFalse);
      expect(await store.nameAsked(key), isFalse);
      await store.markAdvertSent(key);
      expect(await store.advertSent(key), isTrue);
      expect(await store.advertSent(other), isFalse);
      expect(await store.nameAsked(key), isFalse, reason: 'the advert is not the name');
      await store.markNameAsked(other);
      expect(await store.nameAsked(other), isTrue);
      expect(await store.nameAsked(key), isFalse);
      expect(await store.stepsShown(), isFalse);
      expect(await store.notificationsAsked(), isFalse);
      await store.markStepsShown();
      expect(await store.stepsShown(), isTrue);
      expect(await store.notificationsAsked(), isFalse);
      await store.markNotificationsAsked();
      expect(await store.notificationsAsked(), isTrue);
    });

    test('a cable\'s port is kept by its name, and shown by its description', () {
      final radio = Radios.onUsb('/dev/bus/usb/001/004 - Heltec V3 - 303A:1001');
      expect(radio, const KeptRadio(RadioKind.usb, '/dev/bus/usb/001/004', name: 'Heltec V3'));
    });
  });

  group('the signal in words', () {
    test('strong from -65, good from -80, weak below', () {
      expect(signalOf(-40), Signal.strong);
      expect(signalOf(-65), Signal.strong);
      expect(signalOf(-66), Signal.good);
      expect(signalOf(-80), Signal.good);
      expect(signalOf(-81), Signal.weak);
      expect(signalOf(-110), Signal.weak);
    });
  });
}
