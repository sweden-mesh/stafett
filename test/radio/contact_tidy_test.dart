import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/contact_book.dart';
import 'package:stafett/src/radio/contact_tidy.dart';
import 'package:stafett/src/radio/radio_exception.dart';

import 'support.dart';

const cmdRemoveContact = 15;
const chat = 1, repeater = 2, room = 3, sensor = 4;

Contact contact(int seed, {int type = chat, int modified = 100, int advert = 100, int flags = 0, String? name}) => Contact.parse(
  Uint8List.fromList(contactFrame(seed: seed, type: type, flags: flags, name: name ?? 'N$seed', lastModified: modified, lastAdvert: advert)),
);

bool nobody(Contact _) => false;

List<String> names(List<Contact> contacts) => [for (final c in contacts) c.name];

void main() {
  group('which contacts to remove', () {
    test('the share is 80 % and a pass takes at most 20', () {
      expect(tidyFillPercent, 80);
      expect(tidyMostPerPass, 20);
    });

    test('none at or under the share, one for each over it', () {
      final ten = [for (var i = 0; i < 10; i++) contact(i, modified: 100 + i)];
      expect(contactsToRemove(ten.sublist(0, 8), room: 10, chattedWith: nobody), isEmpty);
      expect(contactsToRemove(ten.sublist(0, 7), room: 10, chattedWith: nobody), isEmpty);
      expect(names(contactsToRemove(ten.sublist(0, 9), room: 10, chattedWith: nobody)), ['N0']);
      expect(names(contactsToRemove(ten, room: 10, chattedWith: nobody)), ['N0', 'N1']);
    });

    test('the share of a room that does not divide evenly is rounded down', () {
      final list = [for (var i = 0; i < 9; i++) contact(i, modified: 100 + i)];
      // 80 % of 11 is 8.8: 8 may stay.
      expect(names(contactsToRemove(list, room: 11, chattedWith: nobody)), ['N0']);
      expect(contactsToRemove(list.sublist(0, 8), room: 11, chattedWith: nobody), isEmpty);
    });

    test('none when the room is not known', () {
      final list = [for (var i = 0; i < 9; i++) contact(i)];
      expect(contactsToRemove(list, room: 0, chattedWith: nobody), isEmpty);
    });

    test('at most 20 in a pass unless another number is given', () {
      final list = [for (var i = 0; i < 100; i++) contact(i, modified: 100 + i)];
      expect(contactsToRemove(list, room: 50, chattedWith: nobody), hasLength(20));
      expect(names(contactsToRemove(list, room: 50, chattedWith: nobody, most: 3)), ['N0', 'N1', 'N2']);
      expect(contactsToRemove(list, room: 100, chattedWith: nobody, most: 30), hasLength(20), reason: 'no more than are over');
    });

    test('repeaters go first, then rooms, sensors and unknown types, then people', () {
      final list = [
        contact(1, type: chat, modified: 1),
        contact(2, type: sensor, modified: 2),
        contact(3, type: repeater, modified: 50),
        contact(4, type: room, modified: 3),
        contact(5, type: 9, modified: 4),
        contact(6, type: repeater, modified: 40),
        contact(7, type: chat, modified: 0),
      ];
      expect(names(contactsToRemove(list, room: 1, chattedWith: nobody)), ['N6', 'N3', 'N2', 'N4', 'N5', 'N7', 'N1']);
      expect(names(contactsToRemove(list, room: 5, chattedWith: nobody)), ['N6', 'N3', 'N2']);
    });

    test('within a kind: the entry changed longest ago, then the older advert, then the earlier place', () {
      final list = [
        contact(1, modified: 30),
        contact(2, modified: 10, advert: 7),
        contact(3, modified: 10, advert: 5),
        contact(4, modified: 20),
        contact(5, modified: 10, advert: 5),
      ];
      expect(names(contactsToRemove(list, room: 1, chattedWith: nobody)), ['N3', 'N5', 'N2', 'N4', 'N1']);
    });

    test('a favourite is never taken, however old', () {
      final list = [
        contact(1, modified: 1, flags: 0x01),
        contact(2, modified: 2, flags: 0x1F, type: repeater),
        contact(3, modified: 3, flags: 0x1E),
        contact(4, modified: 4),
        contact(5, modified: 5),
      ];
      expect(names(contactsToRemove(list, room: 1, chattedWith: nobody)), ['N3', 'N4', 'N5']);
    });

    test('one the owner chatted with is never taken; the next oldest goes instead', () {
      final list = [for (var i = 0; i < 5; i++) contact(i, modified: 100 + i)];
      bool chatted(Contact c) => c.name == 'N0' || c.name == 'N2';
      expect(names(contactsToRemove(list, room: 3, chattedWith: chatted)), ['N1', 'N3', 'N4']);
      expect(names(contactsToRemove(list, room: 5, chattedWith: chatted)), ['N1']);
    });

    test('with everyone protected nothing goes, though the list is over', () {
      final list = [for (var i = 0; i < 5; i++) contact(i, flags: i.isEven ? 1 : 0)];
      expect(contactsToRemove(list, room: 2, chattedWith: (c) => !c.isFavourite), isEmpty);
    });
  });

  group('removing a contact', () {
    Future<(ScriptedLink, ContactBook)> open(List<List<int>> answerToRemove) async {
      final frames = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 9, name: 'Bo')];
      final (link, session) = await started({
        cmdGetContacts: contactList(frames),
        cmdRemoveContact: answerToRemove,
      });
      final book = ContactBook(session);
      await book.refresh();
      return (link, book);
    }

    test('sends command 15 with the whole key, and on OK the contact is out of the list', () async {
      final (link, book) = await open([ok]);
      var changes = 0;
      book.changed.listen((_) => changes++);
      await book.remove(book.contacts.first);
      expect(link.sent.last, [cmdRemoveContact, ...key(1)]);
      expect(names(book.contacts), ['Bo']);
      await pumpEventQueue();
      expect(changes, 1);
    });

    test('a radio that refuses throws, and the list stays', () async {
      final (_, book) = await open([[1, 2]]);
      await expectLater(book.remove(book.contacts.first), throwsA(isA<RadioRefused>()));
      expect(names(book.contacts), ['Ada', 'Bo']);
    });

    test('a list that was full has room again after a removal', () async {
      final (link, book) = await open([ok]);
      link.fromRadio([0x90]);
      await pumpEventQueue();
      expect(book.isFull, isTrue);
      await book.remove(book.contacts.last);
      expect(book.isFull, isFalse);
    });
  });
}
