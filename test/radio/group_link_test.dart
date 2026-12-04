import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/group_link.dart';

import 'support.dart';

// An invented key: no real group's.
const hexKey = '000102030405060708090a0b0c0d0e0f';
final keyBytes = List<int>.generate(16, (i) => i);

void main() {
  group('a private group\'s link', () {
    test('is MeshCore\'s: the name and the key as 32 hex digits', () {
      final group = GroupLink.tryParse('meshcore://channel/add?name=Family&secret=$hexKey')!;
      expect(group.name, 'Family');
      expect(group.secret, keyBytes);
      expect(group.link, 'meshcore://channel/add?name=Family&secret=$hexKey');
    });

    test('a name with spaces and other letters comes through, and goes back out as a link that reads the same', () {
      final group = GroupLink.tryParse('meshcore://channel/add?name=Sj%C3%B6stugan%20nord&secret=$hexKey')!;
      expect(group.name, 'Sjöstugan nord');
      expect(GroupLink.tryParse(group.link)!.name, 'Sjöstugan nord');
      expect(GroupLink.tryParse(group.link)!.secret, keyBytes);
    });

    test('white space around a pasted link, and capitals in its first part, do not matter', () {
      expect(GroupLink.tryParse('  MeshCore://Channel/add?name=A&secret=$hexKey\n'), isNotNull);
    });

    test('anything else is no group link', () {
      for (final text in [
        '',
        'Family',
        'https://example.org/channel/add?name=A&secret=$hexKey',
        'meshcore://contact/add?name=A&public_key=$hexKey',
        'meshcore://channel/remove?name=A&secret=$hexKey',
        'meshcore://channel/add?name=A',
        'meshcore://channel/add?secret=$hexKey',
        'meshcore://channel/add?name=&secret=$hexKey',
        'meshcore://channel/add?name=A&secret=0001',
        'meshcore://channel/add?name=A&secret=${hexKey}00',
        'meshcore://channel/add?name=A&secret=zz0102030405060708090a0b0c0d0e0f',
        'meshcore://channel/add?name=${'a' * 32}&secret=$hexKey',
        'meshcore://%',
      ]) {
        expect(GroupLink.tryParse(text), isNull, reason: text);
      }
    });

    test('the name fits the radio: 31 bytes, counted as the radio keeps them', () {
      expect(GroupLink.fromParts('a' * 31, hexKey), isNotNull);
      expect(GroupLink.fromParts('a' * 32, hexKey), isNull);
      expect(GroupLink.fromParts('å' * 15, hexKey), isNotNull, reason: '30 bytes');
      expect(GroupLink.fromParts('å' * 16, hexKey), isNull, reason: '32 bytes');
      expect(GroupLink.fromParts('  Family  ', hexKey)!.name, 'Family');
      expect(GroupLink.fromParts('   ', hexKey), isNull);
    });

    test('a key typed by hand: hex in any case, with spaces, colons or dashes, or base64', () {
      expect(GroupLink.fromParts('A', '00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F')!.secret, keyBytes);
      expect(GroupLink.fromParts('A', '00:01:02:03:04:05:06:07:08:09:0a:0b:0c:0d:0e:0f')!.secret, keyBytes);
      expect(GroupLink.fromParts('A', '00010203-04050607-08090a0b-0c0d0e0f')!.secret, keyBytes);
      expect(GroupLink.fromParts('A', 'AAECAwQFBgcICQoLDA0ODw==')!.secret, keyBytes);
      expect(GroupLink.fromParts('A', 'AAECAwQFBgcICQoLDA0ODw')!.secret, keyBytes, reason: 'base64 without its padding');
      expect(GroupLink.fromParts('A', 'AAECAwQFBgc='), isNull, reason: 'too short');
      expect(GroupLink.fromParts('A', 'not a key'), isNull);
      expect(GroupLink.fromParts('A', ''), isNull);
    });

    test('the key is not in what is printed of it', () {
      final text = '${GroupLink.fromParts('Family', hexKey)}';
      expect(text, 'GroupLink(Family)');
      expect(text, isNot(contains('0001')));
    });
  });

  group('a group on the radio', () {
    ChannelSlot slot(String name, List<int> secret) => ChannelSlot.parse(Uint8List.fromList(channelFrame(1, name, secret: secret)));

    test('is private when its name has no # and its key is not the public group\'s', () {
      expect(slot('Family', keyBytes).isPrivate, isTrue);
      expect(slot('#vandring', keyBytes).isPrivate, isFalse);
      expect(slot('Public', ChannelSlot.publicGroupSecret).isPrivate, isFalse);
      expect(slot('', List.filled(16, 0)).isPrivate, isFalse);
    });

    test('a private one can be handed on: its invitation is its name and key; another has none', () {
      final invitation = slot('Family', keyBytes).invitation!;
      expect(invitation.name, 'Family');
      expect(invitation.secret, keyBytes);
      expect(slot('#vandring', keyBytes).invitation, isNull);
      expect(slot('Public', ChannelSlot.publicGroupSecret).invitation, isNull);
    });

    test('the key is not in what is printed of a slot', () {
      expect('${slot('Family', keyBytes)}', 'ChannelSlot(1, Family)');
    });
  });
}
