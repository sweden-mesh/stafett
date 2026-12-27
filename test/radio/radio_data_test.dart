import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/connector/meshcore_protocol.dart' show contactNameOffset;
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/contact_book.dart';
import 'package:stafett/src/radio/device_info.dart' show wholeName;
import 'package:stafett/src/radio/inbox.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/radio/radio_session.dart';

import 'support.dart';

Uint8List bytes(List<int> b) => Uint8List.fromList(b);

/// The command codes sent after the three of the start.
List<int> sentAfterStart(ScriptedLink link) => link.sent.skip(3).map((f) => f[0]).toList();

/// A link whose writes never end while [hangs] is true.
class _HangingLink extends ScriptedLink {
  bool hangs = false;

  @override
  Future<void> send(Uint8List frame) => hangs ? Completer<void>().future : super.send(frame);
}

void main() {
  group('an answer of several frames', () {
    test('is every collected frame up to and with the one that ends it, in order', () async {
      final (link, session) = await started();
      link.onSend = (_) => [[2, 0], [9], [3, 1], [3, 2], [4, 9], [3, 3]];
      final frames = await session.requestMany(bytes([4]), collect: {2, 3}, end: {4});
      expect(frames, [[2, 0], [3, 1], [3, 2], [4, 9]]);
    });

    test('keeps every other command back until its last frame came', () async {
      final (link, session) = await started();
      link.onSend = (_) => const [];
      final many = session.requestMany(bytes([4]), collect: {3}, end: {4});
      final one = session.request(bytes([20]), expect: {3});
      await pumpEventQueue();
      link.fromRadio([3, 1]);
      await pumpEventQueue();
      expect(sentAfterStart(link), [4], reason: 'the second command waits, and does not take a collected frame');
      link.fromRadio([4]);
      expect(await many, [[3, 1], [4]]);
      await pumpEventQueue();
      expect(sentAfterStart(link), [4, 20]);
      link.fromRadio([3, 7]);
      expect(await one, [3, 7]);
    });

    test('counts its timeout from the last frame that came, not from the command', () async {
      final (link, session) = await started();
      link.onSend = (_) => const [];
      final many = session.requestMany(bytes([4]), collect: {3}, end: {4});
      for (var i = 0; i < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        link.fromRadio([3, i]);
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
      link.fromRadio([4]);
      expect((await many).length, 4, reason: '100 ms in all, with a timeout of 40');
    });

    test('times out when the frames stop coming', () async {
      final (link, session) = await started();
      link.onSend = (_) => [[3, 1]];
      await expectLater(session.requestMany(bytes([4]), collect: {3}, end: {4}), throwsA(isA<RadioTimeout>()));
    });

    test('fails on the error frame, also after some frames came', () async {
      final (link, session) = await started();
      link.onSend = (_) => [[3, 1], [1, 4]];
      await expectLater(
        session.requestMany(bytes([4]), collect: {3}, end: {4}),
        throwsA(isA<RadioRefused>().having((e) => e.errorCode, 'errorCode', 4)),
      );
    });

    test('is refused before start', () async {
      final link = ScriptedLink();
      await link.open();
      await expectLater(
        sessionOn(link).requestMany(bytes([4]), collect: {3}, end: {4}),
        throwsA(isA<RadioNotStarted>()),
      );
      expect(link.sent, isEmpty);
    });
  });

  test('the session says each start that succeeded, once, and not one that failed', () async {
    final link = ScriptedLink()..onSend = radio();
    await link.open();
    final session = sessionOn(link);
    var starts = 0;
    session.starts.listen((_) => starts++);
    await session.start();
    await pumpEventQueue();
    expect(starts, 1);
    link.onSend = (_) => [[1, 1]];
    await expectLater(session.start(), throwsA(isA<RadioRefused>()));
    await pumpEventQueue();
    expect(starts, 1);
  });

  group('a contact frame', () {
    test('gives every field from its place', () {
      final c = Contact.parse(bytes(contactFrame(
        seed: 7, type: 2, flags: 0x11, pathLength: 3, path: [0xA1, 0xA2, 0xA3], name: 'Björn',
        lastAdvert: 1700000001, lat: 57782614, lon: -14161900, lastModified: 1700000002,
      )));
      expect(c.publicKey, key(7));
      expect(c.typeCode, 2);
      expect(c.type, ContactType.repeater);
      expect(c.flags, 0x11);
      expect(c.isFavourite, isTrue);
      expect(c.outPathLength, 3);
      expect(c.hasPath, isTrue);
      expect(c.hops, 3);
      expect(c.outPath, [0xA1, 0xA2, 0xA3]);
      expect(c.name, 'Björn');
      expect(c.lastAdvert, 1700000001);
      expect(c.latitude, closeTo(57.782614, 1e-9));
      expect(c.longitude, closeTo(-14.1619, 1e-9));
      expect(c.lastModified, 1700000002);
    });

    test('was last heard by the radio\'s clock, and by its own only when the radio\'s cannot be right', () {
      const now = 1798115600;
      int? heard(int advert, int modified) {
        final contact = Contact.parse(bytes(contactFrame(lastAdvert: advert, lastModified: modified)));
        final at = contact.lastHeard(DateTime.fromMillisecondsSinceEpoch(now * 1000));
        return at == null ? null : at.millisecondsSinceEpoch ~/ 1000;
      }

      expect(heard(1717200000, 1798115000), 1798115000, reason: 'a repeater that started again in 2024');
      expect(heard(3218000000, 1798115000), 1798115000, reason: 'one that is in 2071');
      expect(heard(1798115000, 1715770351), 1798115000, reason: 'heard before an app had set the radio\'s clock');
      expect(heard(1798115000, 1893456000), 1798115000, reason: 'a radio that is in 2030');
      expect(heard(3218000000, 1893456000), isNull, reason: 'neither can be right');
      expect(heard(now - 60, now - 30 * 86400), now - 30 * 86400, reason: 'silent for 30 days, its own clock 30 days ahead');
      expect(heard(now - 60, 1735689600), 1735689600, reason: 'the first second of 2025 is a clock that was set');
      expect(heard(now - 60, 1735689599), now - 60, reason: 'the second before is one that was not');
      expect(heard(1717200000, 1715770351), 1717200000, reason: 'neither was set: the later of them');
      expect(heard(1798114000, 0), 1798114000, reason: 'a radio that kept no time of its own');
      expect(heard(3218000000, 0), isNull, reason: 'no time at all is not 1970');
      expect(heard(1717200000, now + 60), now + 60, reason: 'a minute ahead is no wrong clock');
      expect(heard(1717200000, now + 61), 1717200000);
      expect(heard(0, 1798115000), isNull, reason: 'put in by hand, never heard');
    });

    test('a name keeps nothing of a last emoji the radio cut', () {
      const name = 'SE-JKG-Forserum-Norra-Mob 27';
      const wizard = [0xF0, 0x9F, 0xA7, 0x99];
      for (var left = 0; left < 4; left++) {
        final frame = contactFrame(name: name)..setRange(contactNameOffset + 28, contactNameOffset + 28 + left, wizard);
        expect(Contact.parse(bytes(frame)).name, name, reason: '$left of 4 bytes');
      }
      expect(wholeName('Ada \u{1F9D9}'), 'Ada \u{1F9D9}', reason: 'a whole one stays');
      expect(wholeName('A\uFFFDda'), 'A\uFFFDda', reason: 'only the end can be cut');
      expect(wholeName('\u{1F9D9}\u200D\uFFFD'), '\u{1F9D9}', reason: 'the joiner before a cut half goes too');
      expect(wholeName(''), '');
      expect(wholeName('\uFFFD'), '\uFFFD', reason: 'a name is never emptied');
    });

    test('with path length 0xFF has no path and no hop count', () {
      final c = Contact.parse(bytes(contactFrame(flags: 0x1E)));
      expect(c.hasPath, isFalse);
      expect(c.hops, isNull);
      expect(c.outPath, isEmpty);
      expect(c.isFavourite, isFalse, reason: 'only the lowest flag bit says favourite');
    });

    test('with no hops has a path, of no bytes: the contact is a neighbour', () {
      final c = Contact.parse(bytes(contactFrame(pathLength: 0)));
      expect(c.hasPath, isTrue);
      expect(c.hops, 0);
      expect(c.outPath, isEmpty);
    });

    test('with two bytes per hop gives hops from the low six bits and twice the bytes', () {
      final c = Contact.parse(bytes(contactFrame(pathLength: 0x42, path: [1, 2, 3, 4])));
      expect(c.hops, 2);
      expect(c.outPath, [1, 2, 3, 4]);
    });

    test('with a path length that says more than 64 bytes gives the 64 there are', () {
      expect(Contact.parse(bytes(contactFrame(pathLength: 0x7F))).outPath.length, 64);
    });

    test('names each type, and calls an unknown one other', () {
      ContactType of(int t) => Contact.parse(bytes(contactFrame(type: t))).type;
      expect([of(1), of(2), of(3), of(4), of(0), of(9)], [
        ContactType.chat, ContactType.repeater, ContactType.room, ContactType.sensor, ContactType.other, ContactType.other,
      ]);
    });

    test('one byte too short is refused; a longer one is read', () {
      final frame = contactFrame(name: 'Ada');
      expect(
        () => Contact.parse(bytes(frame.sublist(0, 147))),
        throwsA(isA<RadioBadFrame>().having((e) => e.needed, 'needed', 148)),
      );
      expect(Contact.parse(bytes([...frame, 1, 2])).name, 'Ada');
    });

    test('gives a key and a path that cannot be changed', () {
      final c = Contact.parse(bytes(contactFrame(pathLength: 1, path: [5])));
      expect(() => c.publicKey[0] = 0, throwsUnsupportedError);
      expect(() => c.outPath[0] = 0, throwsUnsupportedError);
    });

    test('is the same contact only for the same whole key', () {
      final c = Contact.parse(bytes(contactFrame(seed: 1)));
      expect(c.hasKey(key(1)), isTrue);
      expect(c.hasKey(key(1)..[31] = 0), isFalse);
      expect(c.hasKey(key(1).sublist(0, 6)), isFalse);
    });
  });

  group('the contact book', () {
    final ada = contactFrame(seed: 1, name: 'Ada');
    final berg = contactFrame(seed: 2, type: 2, name: 'Berget');
    final cesar = contactFrame(seed: 3, name: 'Cesar');
    final rum = contactFrame(seed: 4, type: 3, name: 'Rummet');
    final givare = contactFrame(seed: 5, type: 4, name: 'Givaren');

    Future<(ScriptedLink, ContactBook, List<int>)> bookWith(List<List<int>> contacts, {int halfContacts = 175}) async {
      final (link, session) = await started({
        cmdDeviceQuery: [deviceInfoFrame(halfContacts: halfContacts)],
        cmdGetContacts: contactList(contacts, newest: 1700000777),
      });
      final book = ContactBook(session);
      final changes = <int>[];
      book.changed.listen((_) => changes.add(book.contacts.length));
      await book.refresh();
      await pumpEventQueue();
      return (link, book, changes);
    }

    List<String> names(List<Contact> list) => list.map((c) => c.name).toList();

    test('a mark is set on the contact as it is when its turn comes, and not on one that is gone', () async {
      final (link, book, _) = await bookWith([ada, cesar]);
      final [first, last] = book.contacts;
      final newer = contactFrame(seed: 1, name: 'Ada', flags: 0x02, pathLength: 1, path: [0x4C]);
      link.onSend = (f) => f[0] == cmdContactByKey ? [newer] : [[0]];
      link.fromRadio([0x81, ...key(1)]);
      link.fromRadio([0x8F, ...key(3)]);
      await pumpEventQueue();
      await book.markFavourite(first, on: true);
      await book.markFavourite(last, on: true);
      await book.markFavourite(first, on: true);
      final sent = link.sent.where((f) => f[0] == 9);
      expect(sent, hasLength(1));
      expect((sent.single[34], sent.single[35]), (0x03, 1));
      expect(names(book.contacts), ['Ada']);
    });

    group('given a contact of another radio', () {
      Contact of(List<int> frame) => Contact.parse(Uint8List.fromList(frame));
      Iterable<Uint8List> given(ScriptedLink link) => link.sent.where((f) => f[0] == 9);

      test('keeps the one it has, with its way and marks', () async {
        final own = contactFrame(seed: 1, name: 'Ada', flags: 0x01, pathLength: 1, path: [0x4C]);
        final (link, book, _) = await bookWith([own]);
        await book.give(of(contactFrame(seed: 1, name: 'Ada-2', lastAdvert: 1900000000)));
        expect(given(link), isEmpty);
        expect((book.contacts.single.name, book.contacts.single.flags, book.contacts.single.hops), ('Ada', 1, 1));
      });

      test('takes a new one without way or marks, and is full with the last it has room for', () async {
        final (link, book, _) = await bookWith([ada, berg, cesar], halfContacts: 2);
        link.onSend = (_) => [[0]];
        await book.give(of(contactFrame(seed: 9, name: 'Bo', flags: 0x01, pathLength: 1, path: [0x4C])));
        expect((given(link).single[34], given(link).single[35]), (0, 0xFF));
        expect((book.contacts.last.name, book.contacts.last.flags, book.contacts.last.hasPath), ('Bo', 0, false));
        expect(book.isFull, isTrue);
        await expectLater(book.give(of(contactFrame(seed: 8, name: 'Eva'))), throwsA(isA<RadioNoRoom>()));
        expect(given(link), hasLength(1), reason: 'a full radio is not asked');
        await book.give(of(contactFrame(seed: 9, name: 'Bo')));
      });

      test('reads its list first, once, when the radio made room by dropping somebody', () async {
        final (link, book, _) = await bookWith([ada, cesar], halfContacts: 2);
        // It dropped Ada for Eva, and has not told of Eva yet.
        link.onSend = (f) => f[0] == cmdGetContacts ? contactList([cesar, contactFrame(seed: 8, name: 'Eva')]) : [[0]];
        link.fromRadio([0x8F, ...key(1)]);
        await pumpEventQueue();
        link.sent.clear();
        await book.give(of(contactFrame(seed: 9, name: 'Bo')));
        await book.give(of(contactFrame(seed: 7, name: 'Moa')));
        expect(link.sent.map((f) => f[0]), [cmdGetContacts, 9, 9]);
        expect(names(book.contacts), ['Cesar', 'Eva', 'Bo', 'Moa']);
      });

      test('and when it told of the one that went while the list was being read', () async {
        final (link, book, _) = await bookWith([ada, cesar], halfContacts: 1);
        link.onSend = (_) => const [];
        final reading = book.refresh();
        await pumpEventQueue();
        link.fromRadio([0x8F, ...key(1)]);
        // Ada was in the list already when she went, for Eva.
        for (final frame in contactList([ada, cesar])) {
          link.fromRadio(frame);
        }
        await reading;
        await pumpEventQueue();
        expect(names(book.contacts), ['Cesar']);
        link.onSend = (f) => f[0] == cmdGetContacts ? contactList([cesar, contactFrame(seed: 8, name: 'Eva')]) : [[0]];
        await expectLater(book.give(of(contactFrame(seed: 9, name: 'Bo'))), throwsA(isA<RadioNoRoom>()));
        expect(given(link), isEmpty);
      });

      test('and when it told of one that could not be read: it can be full by now', () async {
        final (link, book, _) = await bookWith([ada], halfContacts: 1);
        link.onSend = (f) => f[0] == cmdGetContacts ? contactList([ada, contactFrame(seed: 8, name: 'Eva')]) : [[3, 1]];
        link.fromRadio([0x80, ...key(8)]);
        await pumpEventQueue();
        expect(book.hasRoom, isTrue, reason: 'as far as is known');
        await expectLater(book.give(of(contactFrame(seed: 9, name: 'Bo'))), throwsA(isA<RadioNoRoom>()));
        expect(given(link), isEmpty);
        expect(names(book.contacts), ['Ada', 'Eva']);
      });

      test('says nothing when it is answered after the end', () async {
        final (link, book, _) = await bookWith([ada]);
        link.onSend = (_) => const [];
        final giving = book.give(of(cesar));
        await pumpEventQueue();
        await book.dispose();
        link.fromRadio([0]);
        await giving;
      });

      test('that it refuses is not in the list', () async {
        final (link, book, _) = await bookWith([ada]);
        link.onSend = (_) => [[1, 3]];
        await expectLater(book.give(of(cesar)), throwsA(isA<RadioRefused>()));
        expect(names(book.contacts), ['Ada']);
      });

      test('reads its list first when it was started again: another phone can have added them', () async {
        final (link, book, _) = await bookWith([ada]);
        final theirs = contactFrame(seed: 3, name: 'Cesar', pathLength: 1, path: [0x4C]);
        link.onSend = radio({
          cmdDeviceQuery: [deviceInfoFrame()],
          cmdGetContacts: contactList([ada, theirs]),
        });
        await book.session.start();
        link.sent.clear();
        await book.give(of(cesar));
        expect(link.sent.map((f) => f[0]), [cmdGetContacts]);
        expect(book.contacts.last.hops, 1);
      });
    });

    test('reads the whole list in the radio\'s order, and shows people apart from repeaters and the rest', () async {
      final (link, book, changes) = await bookWith([ada, berg, cesar, rum, givare]);
      expect(link.sent.last, [cmdGetContacts]);
      expect(names(book.contacts), ['Ada', 'Berget', 'Cesar', 'Rummet', 'Givaren']);
      expect(names(book.people), ['Ada', 'Cesar']);
      expect(names(book.repeaters), ['Berget']);
      expect(names(book.others), ['Rummet', 'Givaren']);
      expect(book.lastModified, 1700000777);
      expect(book.isFull, isFalse);
      expect(changes, [5], reason: 'one change for the whole reading');
    });

    test('gives lists that cannot be changed', () async {
      final (_, book, _) = await bookWith([ada, berg]);
      expect(() => book.contacts.clear(), throwsUnsupportedError);
      expect(() => book.people.clear(), throwsUnsupportedError);
      expect(() => book.repeaters.clear(), throwsUnsupportedError);
      expect(() => book.others.clear(), throwsUnsupportedError);
    });

    test('reads an empty list as no contacts, and says it changed', () async {
      final (_, book, changes) = await bookWith([]);
      expect(book.contacts, isEmpty);
      expect(book.people, isEmpty);
      expect(changes, [0]);
    });

    test('keeps the list it had when a contact frame is too short', () async {
      final (link, book, changes) = await bookWith([ada]);
      link.onSend = (_) => contactList([berg, cesar.sublist(0, 100)]);
      await expectLater(book.refresh(), throwsA(isA<RadioBadFrame>()));
      expect(names(book.contacts), ['Ada']);
      expect(changes, [1]);
    });

    test('refuses an end frame without its time, and keeps the list it had', () async {
      final (link, book, _) = await bookWith([ada]);
      link.onSend = (_) => [[2, 0, 0, 0, 0], berg, [4, 1, 2, 3]];
      await expectLater(book.refresh(), throwsA(isA<RadioBadFrame>().having((e) => e.needed, 'needed', 5)));
      expect(names(book.contacts), ['Ada']);
    });

    test('is full when the list read is as long as the radio can hold', () async {
      final (_, book, _) = await bookWith([ada, berg], halfContacts: 1);
      expect(book.isFull, isTrue);
      final (_, roomy, _) = await bookWith([ada], halfContacts: 1);
      expect(roomy.isFull, isFalse);
    });

    test('reads one contact again when it advertised (0x80), and puts it in the same place', () async {
      final (link, book, changes) = await bookWith([ada, berg, cesar]);
      link.onSend = (f) => [contactFrame(seed: 2, type: 2, name: 'Berget 2', pathLength: 1, path: [9])];
      link.fromRadio([0x80, ...key(2)]);
      await pumpEventQueue();
      expect(link.sent.last, [cmdContactByKey, ...key(2)]);
      expect(names(book.contacts), ['Ada', 'Berget 2', 'Cesar']);
      expect(book.contacts[1].outPath, [9]);
      expect(changes, [3, 3]);
    });

    test('adds a contact the radio kept just now (0x80 for a key not in the list) at the end', () async {
      final (link, book, changes) = await bookWith([ada]);
      link.onSend = (f) => [cesar];
      link.fromRadio([0x80, ...key(3)]);
      await pumpEventQueue();
      expect(names(book.contacts), ['Ada', 'Cesar']);
      expect(changes, [1, 2]);
    });

    test('reads one contact again when its path changed (0x81)', () async {
      final (link, book, _) = await bookWith([ada, berg]);
      link.onSend = (f) => [contactFrame(seed: 1, name: 'Ada', pathLength: 2, path: [7, 8])];
      link.fromRadio([0x81, ...key(1)]);
      await pumpEventQueue();
      expect(link.sent.last, [cmdContactByKey, ...key(1)]);
      expect(book.contacts[0].hops, 2);
      expect(names(book.contacts), ['Ada', 'Berget']);
    });

    test('takes out a contact the radio no longer knows when it is read again', () async {
      final (link, book, changes) = await bookWith([ada, berg]);
      link.onSend = (f) => [[1, 2]];
      link.fromRadio([0x80, ...key(1)]);
      await pumpEventQueue();
      expect(names(book.contacts), ['Berget']);
      expect(changes, [2, 1]);
    });

    test('takes out a contact the radio dropped (0x8F), and asks the radio nothing', () async {
      final (link, book, changes) = await bookWith([ada, berg, cesar]);
      final sent = link.sent.length;
      link.fromRadio([0x8F, ...key(2)]);
      await pumpEventQueue();
      expect(names(book.contacts), ['Ada', 'Cesar']);
      expect(changes, [3, 2]);
      expect(link.sent.length, sent);
    });

    test('says nothing changed when the dropped contact was not in the list', () async {
      final (link, book, changes) = await bookWith([ada]);
      link.fromRadio([0x8F, ...key(9)]);
      await pumpEventQueue();
      expect(names(book.contacts), ['Ada']);
      expect(changes, [1]);
    });

    test('is full after the contacts-full push (0x90), says so once, and has room again after a drop', () async {
      final (link, book, changes) = await bookWith([ada, berg]);
      final sent = link.sent.length;
      link.fromRadio([0x90]);
      link.fromRadio([0x90]);
      await pumpEventQueue();
      expect(book.isFull, isTrue);
      expect(names(book.contacts), ['Ada', 'Berget']);
      expect(changes, [2, 2]);
      expect(link.sent.length, sent, reason: 'the push holds all there is to know');
      link.fromRadio([0x8F, ...key(9)]);
      await pumpEventQueue();
      expect(book.isFull, isFalse);
      expect(changes, [2, 2, 2], reason: 'full or not is a change too');
    });

    test('passes on a node heard and not kept (0x8A), and does not put it in the list', () async {
      final (link, book, changes) = await bookWith([ada]);
      final heard = <Contact>[];
      book.heard.listen(heard.add);
      final sent = link.sent.length;
      link.fromRadio(contactFrame(code: 0x8A, seed: 6, type: 2, name: 'Okänd'));
      await pumpEventQueue();
      expect(heard.single.name, 'Okänd');
      expect(heard.single.type, ContactType.repeater);
      expect(heard.single.publicKey, key(6));
      expect(names(book.contacts), ['Ada']);
      expect(changes, [1]);
      expect(link.sent.length, sent);
    });

    test('gives the radio a person it heard and did not keep (0x8A of a chat radio), and lists them when it says OK', () async {
      final (link, book, changes) = await bookWith([ada]);
      final heard = <Contact>[];
      book.heard.listen(heard.add);
      final pushed = contactFrame(code: 0x8A, seed: 6, name: 'Vännen', lat: 57782614);
      link.onSend = (f) => [ok];
      link.fromRadio(pushed);
      await pumpEventQueue();
      expect(link.sent.last, [9, ...pushed.sublist(1)], reason: 'command 9 with the 147 bytes the push held');
      expect(names(book.contacts), ['Ada', 'Vännen']);
      expect(names(book.people), ['Ada', 'Vännen']);
      expect(book.contacts.last.publicKey, key(6));
      expect(heard.single.name, 'Vännen');
      expect(changes, [1, 2]);
    });

    test('keeps a person out of the list when the radio refuses to keep them (no room)', () async {
      final (link, book, changes) = await bookWith([ada]);
      link.onSend = (f) => [
        [1, 3],
      ];
      link.fromRadio(contactFrame(code: 0x8A, seed: 6, name: 'Vännen'));
      await pumpEventQueue();
      expect(link.sent.last[0], 9);
      expect(names(book.contacts), ['Ada']);
      expect(changes, [1]);
      link.onSend = (_) => contactList([berg]);
      await book.refresh();
      expect(names(book.contacts), ['Berget'], reason: 'the refusal does not block what comes after');
    });

    test('ignores pushes too short to hold what they should', () async {
      final (link, book, changes) = await bookWith([ada]);
      final heard = <Contact>[];
      book.heard.listen(heard.add);
      final sent = link.sent.length;
      link.fromRadio([0x80, ...key(1).sublist(0, 31)]);
      link.fromRadio([0x81]);
      link.fromRadio([0x8F, ...key(1).sublist(0, 31)]);
      link.fromRadio(contactFrame(code: 0x8A).sublist(0, 147));
      link.fromRadio([0x88, 1, 2, 3]);
      await pumpEventQueue();
      expect(names(book.contacts), ['Ada']);
      expect(changes, [1]);
      expect(heard, isEmpty);
      expect(link.sent.length, sent);
    });

    test('applies a drop that came while the list was being read after the reading, so the contact stays gone', () async {
      final (link, book, _) = await bookWith([ada]);
      link.onSend = (_) => [[2, 2, 0, 0, 0], ada, berg, [0x8F, ...key(1)], [4, 0, 0, 0, 0]];
      await book.refresh();
      await pumpEventQueue();
      expect(names(book.contacts), ['Berget']);
    });

    test('reads a contact whose advert came while the list was being read only after the last frame', () async {
      final (link, book, _) = await bookWith([]);
      link.onSend = (_) => const [];
      final reading = book.refresh();
      await pumpEventQueue();
      link.fromRadio([2, 1, 0, 0, 0]);
      link.fromRadio([0x80, ...key(3)]);
      link.fromRadio(ada);
      await pumpEventQueue();
      expect(link.sent.last, [cmdGetContacts], reason: 'nothing is sent into the middle of the list');
      link.onSend = (_) => [cesar];
      link.fromRadio([4, 0, 0, 0, 0]);
      await reading;
      await pumpEventQueue();
      expect(link.sent.last, [cmdContactByKey, ...key(3)]);
      expect(names(book.contacts), ['Ada', 'Cesar']);
    });

    test('stays as it was, without an error, when the radio does not answer a reading set off by a push', () async {
      final (link, book, changes) = await bookWith([ada]);
      link.onSend = (_) => const [];
      link.fromRadio([0x80, ...key(1)]);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(names(book.contacts), ['Ada']);
      expect(changes, [1]);
      link.onSend = (_) => contactList([berg]);
      await book.refresh();
      expect(names(book.contacts), ['Berget'], reason: 'the failure does not block what comes after');
    });

    test('that is put away hears no more pushes', () async {
      final (link, book, _) = await bookWith([ada, berg]);
      await book.dispose();
      link.fromRadio([0x8F, ...key(1)]);
      await pumpEventQueue();
      expect(names(book.contacts), ['Ada', 'Berget']);
    });

    test('names a contact without its key', () {
      expect(Contact.parse(bytes(ada)).toString(), 'Contact(Ada, chat)');
    });
  });

  group('the channel list', () {
    final secret = List<int>.generate(16, (i) => 0xC0 + i);

    Future<(ScriptedLink, ChannelList)> channels(int count, Iterable<List<int>> Function(int index) slot) async {
      final (link, session) = await started({
        cmdDeviceQuery: [deviceInfoFrame(channels: count)],
      });
      link.onSend = (f) => f[0] == cmdGetChannel ? slot(f[1]) : const [];
      return (link, ChannelList(session));
    }

    test('reads every slot from 0 to the number the radio has, empty ones too, and shows which are in use', () async {
      final (link, list) = await channels(4, (i) => [
        switch (i) {
          0 => channelFrame(0, 'Public', secret: secret),
          2 => channelFrame(2, '#test-se-jkp', secret: secret),
          _ => channelFrame(i, ''),
        },
      ]);
      var changes = 0;
      list.changed.listen((_) => changes++);
      await list.read();
      await pumpEventQueue();
      expect(link.sent.skip(3), [[cmdGetChannel, 0], [cmdGetChannel, 1], [cmdGetChannel, 2], [cmdGetChannel, 3]]);
      expect(list.slots.map((s) => s.index), [0, 1, 2, 3]);
      expect(list.slots.map((s) => s.name), ['Public', '', '#test-se-jkp', '']);
      expect(list.slots.map((s) => s.isEmpty), [false, true, false, true]);
      expect(list.inUse.map((s) => s.index), [0, 2]);
      expect(changes, 1);
      expect(() => list.slots.clear(), throwsUnsupportedError);
      expect(() => list.inUse.clear(), throwsUnsupportedError);
    });

    test('takes a slot\'s name up to its zero byte and not the leftovers after it', () {
      expect(ChannelSlot.parse(bytes(channelFrame(5, 'Ab', secret: secret))).name, 'Ab');
      expect(ChannelSlot.parse(bytes(channelFrame(5, 'Ab', secret: secret))).index, 5);
    });

    test('calls a slot empty only when it has no name and a secret of only zeros', () {
      bool empty(String name, List<int> s) => ChannelSlot.parse(bytes(channelFrame(0, name, secret: s))).isEmpty;
      final zeros = List.filled(16, 0);
      expect(empty('', zeros), isTrue);
      expect(empty('Namn', zeros), isFalse);
      expect(empty('', secret), isFalse);
      expect(empty('', [...List.filled(15, 0), 1]), isFalse, reason: 'the last byte of the secret counts');
      expect(empty('', [1, ...List.filled(15, 0)]), isFalse, reason: 'the first byte of the secret counts');
    });

    test('does not show the secret when a slot is printed', () {
      final slot = ChannelSlot.parse(bytes(channelFrame(1, 'Hemlig', secret: secret)));
      expect(slot.toString(), 'ChannelSlot(1, Hemlig)');
      expect(ChannelSlot.parse(bytes(channelFrame(3, ''))).toString(), 'ChannelSlot(3, empty)');
    });

    test('refuses a slot frame one byte too short, reads a longer one, and keeps the slots it had', () async {
      expect(
        () => ChannelSlot.parse(bytes(channelFrame(0, 'A').sublist(0, 49))),
        throwsA(isA<RadioBadFrame>().having((e) => e.needed, 'needed', 50)),
      );
      expect(ChannelSlot.parse(bytes([...channelFrame(0, 'A'), 9])).name, 'A');
      final (link, list) = await channels(2, (i) => [channelFrame(i, 'K$i', secret: secret)]);
      await list.read();
      link.onSend = (f) => [channelFrame(f[1], 'X').sublist(0, 49)];
      await expectLater(list.read(), throwsA(isA<RadioBadFrame>()));
      expect(list.slots.map((s) => s.name), ['K0', 'K1']);
    });

    test('stops without an error at the first slot the radio says it does not have', () async {
      final (link, list) = await channels(8, (i) => i < 3 ? [channelFrame(i, 'K$i', secret: secret)] : [[1, 2]]);
      await list.read();
      expect(list.slots.map((s) => s.name), ['K0', 'K1', 'K2']);
      expect(sentAfterStart(link).length, 4, reason: 'no slot is asked for after the one not found');
    });

    test('fails on any other refusal, and keeps the slots it had', () async {
      final (link, list) = await channels(2, (i) => [channelFrame(i, 'K$i', secret: secret)]);
      await list.read();
      link.onSend = (f) => f[1] == 0 ? [channelFrame(0, 'Ny', secret: secret)] : [[1, 4]];
      await expectLater(list.read(), throwsA(isA<RadioRefused>().having((e) => e.errorCode, 'errorCode', 4)));
      expect(list.slots.map((s) => s.name), ['K0', 'K1']);
    });

    test('reads no slots from a radio that has none, and is refused before start', () async {
      final (link, list) = await channels(0, (i) => [channelFrame(i, 'K')]);
      await list.read();
      expect(list.slots, isEmpty);
      expect(sentAfterStart(link), isEmpty);
      final off = ScriptedLink();
      await off.open();
      await expectLater(ChannelList(sessionOn(off)).read(), throwsA(isA<RadioNotStarted>()));
    });
  });

  group('reading, joining and leaving, asked for at the same time,', () {
    final secret = List<int>.generate(16, (i) => 0xC0 + i);

    /// A list read from a radio that keeps what is written to its [count] slots, with the group Ett in
    /// slot 0. What it is asked from then on is in `link.sent`.
    Future<(ScriptedLink, ChannelList, Map<int, List<int>>)> held({int count = 4}) async {
      final (link, session) = await started({
        cmdDeviceQuery: [deviceInfoFrame(channels: count)],
      });
      final onRadio = {for (var i = 0; i < count; i++) i: i == 0 ? channelFrame(0, 'Ett', secret: secret) : channelFrame(i, '')};
      link.onSend = (f) {
        if (f[0] == cmdGetChannel) return [onRadio[f[1]]!];
        final name = f.sublist(2, 34).takeWhile((b) => b != 0).toList();
        onRadio[f[1]] = channelFrame(f[1], String.fromCharCodes(name), secret: f.sublist(34, 50));
        return [ok];
      };
      final list = ChannelList(session);
      await list.read();
      link.sent.clear();
      return (link, list, onRadio);
    }

    Iterable<int> written(ScriptedLink link) => link.sent.where((f) => f[0] == cmdSetChannel).map((f) => f[1]);

    test('a group joined during a reading is in the list after it', () async {
      final (_, list, _) = await held();
      final reading = list.read();
      await list.joinHashtag('#ny');
      await reading;
      expect(list.inUse.map((s) => s.name), ['Ett', '#ny']);
    });

    test('a reading asked for during a join does not hide the new group', () async {
      final (_, list, _) = await held();
      final joining = list.joinHashtag('#ny');
      await list.read();
      await joining;
      expect(list.inUse.map((s) => s.name), ['Ett', '#ny']);
    });

    test('a group left during a reading is not in the list after it', () async {
      final (link, list, _) = await held();
      final answers = link.onSend!;
      Future<void>? leaving;
      // Asked for when the reading has the group's slot already.
      link.onSend = (f) {
        if (f[0] == cmdGetChannel && f[1] == 1) leaving ??= list.leave(list.inUse.single);
        return answers(f);
      };
      await list.read();
      await leaving!;
      expect(list.inUse, isEmpty);
    });

    test('with no radio there, a group in the list can be neither joined nor left', () async {
      final (link, list, _) = await held();
      final group = await list.joinHashtag('#ny');
      link.drop();
      await pumpEventQueue();
      await expectLater(list.joinHashtag('#ny'), throwsA(isA<RadioNotStarted>()));
      await expectLater(list.leave(group), throwsA(isA<RadioNotStarted>()));
      expect(list.inUse.map((s) => s.name), ['Ett', '#ny']);
    });

    test('two joins take a slot each, in the order they were asked for', () async {
      final (link, list, onRadio) = await held();
      final slots = await Future.wait([list.joinHashtag('#ny'), list.joinHashtag('#till')]);
      expect(slots.map((s) => (s.index, s.name)), [(1, '#ny'), (2, '#till')]);
      expect(written(link), [1, 2]);
      expect(list.inUse.map((s) => s.name), ['Ett', '#ny', '#till']);
      expect(onRadio.values.map((f) => ChannelSlot.parse(bytes(f)).name), ['Ett', '#ny', '#till', '']);
    });

    test('a group is not let go of while something is being sent to its slot, and has none after that', () async {
      final (link, list, _) = await held();
      final group = list.inUse.single;
      final gate = Completer<void>();
      final slots = <int?>[];
      Future<void> send(int? slot) {
        slots.add(slot);
        return gate.future;
      }

      final sending = list.atSlot(group, send);
      final leaving = list.leave(group);
      final after = list.atSlot(group, send);
      await pumpEventQueue();
      expect(slots, [0]);
      expect(written(link), isEmpty);
      gate.complete();
      await Future.wait([sending, leaving, after]);
      expect(slots, [0, null]);
      expect(written(link), [0]);
    });

    test('nothing is sent when the radio was started again while its slots were read', () async {
      final (link, list, _) = await held();
      final group = list.inUse.single;
      final answers = link.onSend!;
      final start = radio({
        cmdDeviceQuery: [deviceInfoFrame(channels: 4)],
      });
      link.onSend = (f) => f[0] == cmdGetChannel || f[0] == cmdSetChannel ? answers(f) : start(f);
      await list.session.start();
      expect(list.isCurrent, isFalse);
      var sent = 0;
      Future<void>? again;
      link.onSend = (f) {
        if (f[0] != cmdGetChannel) return start(f);
        again ??= list.session.start();
        return answers(f);
      };
      await expectLater(list.atSlot(group, (_) async => sent++), throwsA(isA<RadioNotStarted>()));
      await again;
      expect(sent, 0);
      link.onSend = answers;
      await list.atSlot(group, (_) async => sent++);
      expect(sent, 1, reason: 'the next one reads them anew');
    });

    test('a message belongs to the channel its slot had when it came, wherever that is now', () async {
      final (_, list, onRadio) = await held();
      final ett = list.inUse.single, then = list.seen(0), frame = onRadio[0]!;
      expect(list.channelOf(0, then)?.id, ett.id);
      await list.leave(ett);
      expect(list.channelOf(0, then), isNull);
      final ny = await list.joinHashtag('#ny');
      expect(ny.index, 0);
      expect(list.channelOf(0, then), isNull);
      expect(list.channelOf(0, list.seen(0))?.name, '#ny');
      onRadio[3] = [frame.first, 3, ...frame.skip(2)];
      await list.read();
      expect(list.channelOf(0, then)?.index, 3);
    });

    test('a message from a slot not known is of the channel read later, and of none when the app gave it one since', () async {
      final (link, list, onRadio) = await held();
      final empty = list.seen(1);
      expect(list.channelOf(1, empty), isNull);
      onRadio[1] = channelFrame(1, 'Annan', secret: List.filled(16, 7));
      await list.read();
      expect(list.channelOf(1, empty)?.name, 'Annan');
      final next = list.seen(2);
      expect((await list.joinHashtag('#ny')).index, 2);
      expect(list.channelOf(2, next), isNull);
    });

    test('a message that came through one radio is not read by the slots of another', () async {
      final (link, list, _) = await held();
      final answers = link.onSend!;
      Future<void> start(int first) {
        final other = radio({
          cmdDeviceQuery: [deviceInfoFrame(channels: 4)],
          cmdAppStart: [selfInfoFrame()..[4] = first],
        });
        link.onSend = (f) => f[0] == cmdGetChannel ? answers(f) : other(f);
        return list.session.start();
      }

      await start(0xEE);
      final came = list.seen(0);
      await start(0x11);
      expect(list.channelOf(0, came), isNull, reason: 'before the slots are read');
      await list.read();
      expect(list.channelOf(0, came), isNull, reason: 'after');
      expect(list.channelOf(0, list.seen(0))?.name, 'Ett');
      await start(0xEE);
      await list.read();
      expect(list.channelOf(0, came)?.name, 'Ett', reason: 'its own radio again');
    });

    test('the waiting messages are taken while the slot is empty, and only when a slot is written', () async {
      final (link, list, _) = await held();
      final asked = <List<int>>[];
      list.takeWaiting = () async => asked.add(written(link).toList());
      await list.joinHashtag('#ny');
      expect(asked, [<int>[]]);
      await list.joinHashtag('#ny');
      expect(asked, hasLength(1));
    });

    test('two joins of the same group write it once', () async {
      final (link, list, _) = await held();
      final slots = await Future.wait([list.joinHashtag('#ny'), list.joinHashtag('#ny')]);
      expect(slots.map((s) => s.index), [1, 1]);
      expect(written(link), [1]);
    });

    test('the second of two joins finds the radio full when the first took the last slot', () async {
      final (link, list, _) = await held(count: 2);
      final first = list.joinHashtag('#ny');
      await expectLater(list.joinHashtag('#till'), throwsA(isA<RadioNoRoom>()));
      expect((await first).index, 1);
      expect(written(link), [1]);
    });

    test('a slot that was written and could not be read back is not given to the next group', () async {
      final (link, list, _) = await held();
      final answers = link.onSend!;
      link.onSend = (f) => f[0] == cmdGetChannel ? [[1, 4]] : answers(f);
      await expectLater(list.joinHashtag('#ny'), throwsA(isA<RadioRefused>()));
      expect(list.isCurrent, isFalse);
      link.onSend = answers;
      expect((await list.joinHashtag('#till')).index, 2);
      expect(list.inUse.map((s) => s.name), ['Ett', '#ny', '#till']);
    });

    test('one that fails does not stop the next', () async {
      final (link, list, _) = await held();
      final answers = link.onSend!;
      var first = true;
      link.onSend = (f) {
        if (!first) return answers(f);
        first = false;
        return [[1, 4]];
      };
      final reading = expectLater(list.read(), throwsA(isA<RadioRefused>()));
      expect((await list.joinHashtag('#ny')).index, 1);
      await reading;
    });

    /// What a join ends as that waits for a reading whose last write hangs, when the link goes and the
    /// radio whose key starts with [next] is started before the write is given up. Null starts none.
    Future<(Object, _HangingLink)> waitedThrough(int? next) async {
      Map<int, List<List<int>>> answers(int first) => {
        cmdDeviceQuery: [deviceInfoFrame(channels: 2)],
        cmdAppStart: [selfInfoFrame()..[4] = first],
      };
      final link = _HangingLink()..onSend = radio(answers(0xA0));
      await link.open();
      final session = sessionOn(link);
      await session.start();
      final list = ChannelList(session);
      link.hangs = true;
      final reading = expectLater(list.read(), throwsA(isA<RadioLinkLost>()));
      final joining = list.joinHashtag('#ny').then<Object>((slot) => slot, onError: (Object e) => e);
      await pumpEventQueue();
      link
        ..hangs = false
        ..drop();
      if (next != null) {
        final start = radio(answers(next));
        link.onSend = (f) => f[0] == cmdSetChannel ? [ok] : f[0] == cmdGetChannel ? [channelFrame(f[1], '')] : start(f);
        await link.open();
        await session.start();
      }
      await reading;
      return (await joining, link);
    }

    test('one that waited when the link went writes nothing to the radio started next', () async {
      for (final next in [0xA0, 0xB0]) {
        final (end, link) = await waitedThrough(next);
        expect(end, isA<RadioNotStarted>());
        expect(written(link), isEmpty);
      }
    });

    test('one that waited until no radio was there fails', () async {
      final (end, link) = await waitedThrough(null);
      expect(end, isA<RadioNotStarted>());
      expect(written(link), isEmpty);
    });
  });

  /// A started radio with one slot, and the clock its session keeps. [broken]: it refuses to say what it has.
  Future<({ScriptedLink link, RadioSession session, ChannelList list, FakeTimers timers, List<bool> broken})> refusing() async {
    final timers = FakeTimers(), broken = [true];
    final answers = radio({
      cmdDeviceQuery: [deviceInfoFrame(channels: 1)],
    });
    final link = ScriptedLink();
    link.onSend = (f) => switch (f[0]) {
      cmdGetChannel => [broken[0] ? [1, 4] : channelFrame(0, '')],
      cmdSetChannel => [ok],
      _ => answers(f),
    };
    await link.open();
    final session = RadioSession(link, now: () => phoneTime, newTimer: timers.call);
    await session.start();
    return (link: link, session: session, list: ChannelList(session), timers: timers, broken: broken);
  }

  int asked(ScriptedLink link) => link.sent.where((f) => f[0] == cmdGetChannel).length;

  Future<void> pass(FakeTimers timers, Duration span) async {
    timers.elapse(span);
    await pumpEventQueue();
  }

  group('a channel list that could not be read', () {
    test('is read again by itself after 10 seconds, then after twice as long each time, five minutes at most', () async {
      final t = await refusing();
      await expectLater(t.list.read(), throwsA(isA<RadioRefused>()));
      // Asked for once more by somebody else: that makes the wait no longer.
      await expectLater(t.list.read(), throwsA(isA<RadioRefused>()));
      var count = 2;
      for (final wait in [10, 20, 40, 80, 160, 300, 300]) {
        await pass(t.timers, Duration(seconds: wait - 1));
        expect(asked(t.link), count, reason: 'not before $wait s');
        await pass(t.timers, const Duration(seconds: 1));
        expect(asked(t.link), ++count, reason: 'after $wait s');
      }
      t.broken[0] = false;
      await pass(t.timers, const Duration(minutes: 5));
      expect((t.list.isCurrent, asked(t.link), t.timers.pending), (true, count + 1, 0));
      // The next fault starts from 10 seconds again.
      t.broken[0] = true;
      await expectLater(t.list.joinHashtag('#ny'), throwsA(isA<RadioRefused>()));
      expect(t.list.isCurrent, isFalse, reason: 'written, and not read back');
      t.broken[0] = false;
      await pass(t.timers, const Duration(seconds: 10));
      expect(t.list.isCurrent, isTrue);
    });

    test('is not read twice when somebody else read it first, nor while no radio is started, nor after the list is closed', () async {
      final t = await refusing();
      await expectLater(t.list.read(), throwsA(isA<RadioRefused>()));
      t.broken[0] = false;
      await t.list.read();
      expect((asked(t.link), t.timers.pending), (2, 0));

      final gone = await refusing();
      await expectLater(gone.list.read(), throwsA(isA<RadioRefused>()));
      gone.link.drop();
      await pumpEventQueue();
      await pass(gone.timers, const Duration(hours: 1));
      expect((asked(gone.link), gone.timers.pending), (1, 0));
      await expectLater(gone.list.read(), throwsA(isA<RadioNotStarted>()));
      expect(gone.timers.pending, 0);

      final closed = await refusing();
      await expectLater(closed.list.read(), throwsA(isA<RadioRefused>()));
      await closed.list.dispose();
      expect(closed.timers.pending, 0);
      await expectLater(closed.list.read(), throwsA(isA<RadioRefused>()));
      expect(closed.timers.pending, 0);
    });
  });

  group('a channel list that is read again by itself', () {
    test('begins from 10 seconds after a new start, and the wait from before it asks nothing', () async {
      final t = await refusing();
      await expectLater(t.list.read(), throwsA(isA<RadioRefused>()));
      for (final wait in [10, 20, 40]) {
        await pass(t.timers, Duration(seconds: wait));
      }
      expect(asked(t.link), 4);
      t.link.drop();
      await pumpEventQueue();
      await t.link.open();
      await t.session.start();
      // The 80 seconds from before the drop: whoever started the radio reads it.
      await pass(t.timers, const Duration(seconds: 80));
      expect(asked(t.link), 4);
      await expectLater(t.list.read(), throwsA(isA<RadioRefused>()));
      await pass(t.timers, const Duration(seconds: 10));
      expect(asked(t.link), 6);
    });

    test('does not read once more when somebody else is reading it just then', () async {
      final t = await refusing();
      await expectLater(t.list.read(), throwsA(isA<RadioRefused>()));
      t.broken[0] = false;
      final other = t.list.read();
      t.timers.elapse(const Duration(seconds: 10));
      await other;
      await pumpEventQueue();
      expect((asked(t.link), t.list.isCurrent), (2, true));
    });
  });

  group('the channel list after another radio was started', () {
    final a = List<int>.generate(16, (i) => 0xC0 + i), b = List<int>.generate(16, (i) => 0x30 + i);

    /// A list read from a radio with the group Ett in slot 0, whose link then goes and comes back with
    /// the radio whose key starts with [first] (0xA0 is the same one) and the group Två there.
    Future<(ScriptedLink, ChannelList)> changed(int first) async {
      final (link, session) = await started({
        cmdDeviceQuery: [deviceInfoFrame(channels: 2)],
      });
      final list = ChannelList(session);
      link.onSend = (f) => [f[1] == 0 ? channelFrame(0, 'Ett', secret: a) : channelFrame(f[1], '')];
      await list.read();
      link.drop();
      await pumpEventQueue();
      expect(list.inUse.single.name, 'Ett', reason: 'shown while no radio is there');
      final self = selfInfoFrame();
      self[4] = first;
      link.onSend = radio({
        cmdDeviceQuery: [deviceInfoFrame(channels: 2)],
        cmdAppStart: [self],
      });
      await link.open();
      await session.start();
      link.sent.clear();
      final slots = {0: channelFrame(0, 'Två', secret: b), 1: channelFrame(1, '')};
      link.onSend = (f) {
        if (f[0] == cmdGetChannel) return [slots[f[1]]!];
        slots[f[1]] = channelFrame(f[1], 'Ny', secret: f.sublist(34, 50));
        return [ok];
      };
      return (link, list);
    }

    test('is empty until its own slots are read, and they are what it has then', () async {
      final (_, list) = await changed(0xB0);
      expect(list.slots, isEmpty);
      expect(list.inUse, isEmpty);
      await list.read();
      expect(list.inUse.single.name, 'Två');
    });

    test('a failed reading leaves it empty, not with the other radio\'s groups', () async {
      final (link, list) = await changed(0xB0);
      link.onSend = (_) => [[1, 4]];
      await expectLater(list.read(), throwsA(isA<RadioRefused>()));
      expect(list.slots, isEmpty);
    });

    test('joining reads its slots first: the group there is not written over', () async {
      final (link, list) = await changed(0xB0);
      final joined = await list.joinHashtag('#ny');
      expect(joined.index, 1);
      expect(link.sent.where((f) => f[0] == cmdSetChannel).map((f) => f[1]), [1]);
      expect(list.inUse.map((s) => s.name), ['Två', 'Ny']);
    });

    test('joining on the same radio, back again, reads its slots first: another phone can have filled one', () async {
      final (link, list) = await changed(0xA0);
      expect(list.isCurrent, isFalse);
      expect((await list.joinHashtag('#ny')).index, 1);
      expect(link.sent.where((f) => f[0] == cmdSetChannel).map((f) => f[1]), [1]);
      expect(list.inUse.map((s) => s.name), ['Två', 'Ny']);
      expect(list.isCurrent, isTrue);
    });

    test('leaving a group that was read from the other radio empties nothing', () async {
      final (link, list) = await changed(0xB0);
      await list.leave(ChannelSlot.parse(bytes(channelFrame(0, 'Ett', secret: a))));
      expect(link.sent.where((f) => f[0] == cmdSetChannel), isEmpty);
    });

    test('nor does it on the same radio, back again, when another phone gave the slot to another group', () async {
      final (link, list) = await changed(0xA0);
      await list.leave(list.inUse.single);
      expect(link.sent.where((f) => f[0] == cmdSetChannel), isEmpty);
      expect(list.inUse.single.name, 'Två');
    });

    test('the same radio, back again, keeps its list until it is read anew', () async {
      final (_, list) = await changed(0xA0);
      expect(list.inUse.single.name, 'Ett');
    });
  });

  group('a message frame', () {
    test('of a direct message with signal gives every field from its place', () {
      final m = IncomingMessage.parse(bytes(directFrame(snr: 0xF6, seed: 9, pathLength: 0x42, time: 1700000201, text: 'hallå där')));
      expect(m, isA<DirectMessage>());
      m as DirectMessage;
      expect(m.snr, -2.5);
      expect(m.senderKeyPrefix, key(9).sublist(0, 6));
      expect(m.pathLength, 0x42);
      expect(m.hops, 2);
      expect(m.textType, 0);
      expect(m.isPlain, isTrue);
      expect(m.senderTime, 1700000201);
      expect(m.text, 'hallå där');
      expect(() => m.senderKeyPrefix[0] = 0, throwsUnsupportedError);
    });

    test('of a direct message in the old form has the same fields three bytes earlier, and no signal', () {
      final m = IncomingMessage.parse(bytes(directFrame(v3: false, seed: 9, pathLength: 1, time: 1700000202, text: 'gammal')));
      m as DirectMessage;
      expect(m.snr, isNull);
      expect(m.senderKeyPrefix, key(9).sublist(0, 6));
      expect(m.hops, 1);
      expect(m.textType, 0);
      expect(m.senderTime, 1700000202);
      expect(m.text, 'gammal');
    });

    test('with path length 0xFF came by a direct route and has no hop count', () {
      expect(IncomingMessage.parse(bytes(directFrame())).hops, isNull);
      expect(IncomingMessage.parse(bytes(channelMessageFrame())).hops, isNull);
      expect(IncomingMessage.parse(bytes(directFrame(pathLength: 0))).hops, 0);
    });

    test('of a signed message has its text after the four bytes of the signer\'s key', () {
      final m = IncomingMessage.parse(bytes(directFrame(type: 2, extra: [0x41, 0x42, 0x43, 0x44], text: 'signerad')));
      expect(m.textType, 2);
      expect(m.isPlain, isFalse);
      expect(m.text, 'signerad');
    });

    test('of a direct message with no text is read as an empty text', () {
      expect(IncomingMessage.parse(bytes(directFrame(text: ''))).text, '');
    });

    test('of a channel message with signal gives every field, and the name apart from the words', () {
      final m = IncomingMessage.parse(bytes(channelMessageFrame(snr: 20, channel: 3, pathLength: 4, time: 1700000301, text: 'Björn: hej alla')));
      expect(m, isA<ChannelMessage>());
      m as ChannelMessage;
      expect(m.snr, 5.0);
      expect(m.channelIndex, 3);
      expect(m.pathLength, 4);
      expect(m.hops, 4);
      expect(m.textType, 0);
      expect(m.senderTime, 1700000301);
      expect(m.senderName, 'Björn');
      expect(m.text, 'hej alla');
    });

    test('of a channel message in the old form has the same fields three bytes earlier, and no signal', () {
      final m = IncomingMessage.parse(bytes(channelMessageFrame(v3: false, channel: 2, pathLength: 1, type: 0, time: 1700000302)));
      m as ChannelMessage;
      expect(m.snr, isNull);
      expect(m.channelIndex, 2);
      expect(m.hops, 1);
      expect(m.senderTime, 1700000302);
      expect(m.senderName, 'Ada');
      expect(m.text, 'hej');
    });

    test('of a channel message that says its path follows has type, time and text after the path', () {
      final m = IncomingMessage.parse(bytes(channelMessageFrame(flags: 1, pathLength: 0x42, path: [1, 2, 3, 4], type: 0, time: 1700000303)));
      m as ChannelMessage;
      expect(m.hops, 2);
      expect(m.textType, 0);
      expect(m.senderTime, 1700000303);
      expect(m.senderName, 'Ada');
      expect(m.text, 'hej');
      final direct = IncomingMessage.parse(bytes(channelMessageFrame(flags: 1, pathLength: 0xFF, time: 1700000304)));
      expect(direct.senderTime, 1700000304, reason: 'a direct route has no path bytes, whatever the bit says');
      final old = IncomingMessage.parse(bytes(channelMessageFrame(v3: false, channel: 1, pathLength: 0, time: 1700000305)));
      expect(old.senderTime, 1700000305, reason: 'the old form has no such bit: its byte 2 is the path length');
    });

    test('of a channel message ends its text at a zero byte', () {
      final m = IncomingMessage.parse(bytes([...channelMessageFrame(text: 'Ada: hej'), 0, 0x41]));
      expect(m.text, 'hej');
    });

    test('one byte too short is refused with the typed failure, in each form', () {
      void refused(List<int> frame, int needed) => expect(
        () => IncomingMessage.parse(bytes(frame)),
        throwsA(isA<RadioBadFrame>().having((e) => e.needed, 'needed', needed)),
        reason: '$frame',
      );
      refused(directFrame(text: '').sublist(0, 15), 16);
      refused(directFrame(v3: false, text: '').sublist(0, 12), 13);
      refused(directFrame(type: 2, extra: [1, 2, 3], text: ''), 20);
      refused(channelMessageFrame(text: '').sublist(0, 10), 11);
      refused(channelMessageFrame(v3: false, text: '').sublist(0, 7), 8);
      refused(channelMessageFrame(flags: 1, pathLength: 2, path: [1], text: ''), 13);
      refused([16], 16);
      refused([17], 11);
      refused(directFrame().sublist(0, 11), 16);
      refused(directFrame(v3: false).sublist(0, 8), 13);
      refused(channelMessageFrame().sublist(0, 5), 11);
      refused(channelMessageFrame(v3: false).sublist(0, 2), 8);
      refused(channelMessageFrame(flags: 1).sublist(0, 5), 11);
      expect(IncomingMessage.parse(bytes(directFrame(text: ''))).text, '', reason: 'the shortest that is whole');
      expect(IncomingMessage.parse(bytes(channelMessageFrame(text: ''))).text, '');
    });

    test('that is not a message, or is empty, is refused with the typed failure', () {
      expect(() => IncomingMessage.parse(bytes([10])), throwsA(isA<RadioBadFrame>()));
      expect(() => IncomingMessage.parse(bytes([])), throwsA(isA<RadioBadFrame>()));
    });

    test('does not show its text when printed', () {
      expect(IncomingMessage.parse(bytes(directFrame(text: 'hemligt'))).toString(), 'DirectMessage(7 letters)');
      expect(IncomingMessage.parse(bytes(channelMessageFrame(channel: 2, text: 'A: hemligt'))).toString(), 'ChannelMessage(channel 2, 7 letters)');
    });
  });

  test('the name on a channel text ends at the first colon; a text that breaks the rule has no name and is kept whole', () {
    const split = IncomingMessage.splitSender;
    expect(split('Ada: hej'), ('Ada', 'hej'));
    expect(split('Ada:hej'), ('Ada', 'hej'), reason: 'the space is not needed');
    expect(split('Ada \uFFFD: hej\uFFFD'), ('Ada', 'hej\uFFFD'), reason: 'a cut last emoji goes from the name, and only there');
    expect(split('Ada:  hej'), ('Ada', ' hej'), reason: 'only one space is dropped');
    expect(split('Ada: kl 10:30'), ('Ada', 'kl 10:30'), reason: 'the first colon');
    expect(split('ingen avsändare'), (null, 'ingen avsändare'));
    expect(split(': hej'), (null, ': hej'), reason: 'a name has at least one letter');
    expect(split('Ada:'), (null, 'Ada:'), reason: 'a colon at the end is not a name\'s');
    expect(split('[bot] Ada: hej'), (null, '[bot] Ada: hej'), reason: 'no square brackets in a name');
    expect(split('bot] x: hej'), (null, 'bot] x: hej'));
    expect(split('${'a' * 49}: hej'), ('a' * 49, 'hej'));
    expect(split('${'a' * 50}: hej'), (null, '${'a' * 50}: hej'), reason: 'a name is under 50 letters');
    expect(split(''), (null, ''));
  });

  group('the inbox', () {
    /// A radio with [queue] waiting; each "next message" takes one, then "no more messages".
    Future<(ScriptedLink, Inbox, List<IncomingMessage>, List<List<int>>)> inboxWith(
      List<List<int>> waiting, {
      void Function(String text)? onCli,
    }) async {
      final queue = [...waiting];
      final link = ScriptedLink();
      final start = radio();
      link.onSend = (f) => f[0] == cmdNextMessage ? [queue.isEmpty ? noMoreMessages : queue.removeAt(0)] : start(f);
      await link.open();
      final session = sessionOn(link);
      final inbox = Inbox(session);
      final got = <IncomingMessage>[];
      inbox.messages.listen(got.add);
      if (onCli != null) inbox.cliReplies.listen((m) => onCli(m.text));
      await session.start();
      await pumpEventQueue();
      return (link, inbox, got, queue);
    }

    test('takes what waits once at the start, in the radio\'s order, and stops at "no more messages"', () async {
      final (link, _, got, _) = await inboxWith([
        directFrame(text: 'ett'),
        channelMessageFrame(text: 'Ada: två'),
        directFrame(v3: false, text: 'tre'),
      ]);
      expect(got.map((m) => m.text), ['ett', 'två', 'tre']);
      expect(got.map((m) => m.runtimeType), [DirectMessage, ChannelMessage, DirectMessage]);
      expect(sentAfterStart(link), [cmdNextMessage, cmdNextMessage, cmdNextMessage, cmdNextMessage]);
      expect(link.sent.last, [cmdNextMessage]);
    });

    test('told to wait at the start, it leaves the messages in the radio until it is released, once', () async {
      final (link, inbox, got, queue) = await inboxWith([]);
      var wait = true;
      inbox.waitAtStart = () => wait;
      queue.add(directFrame(text: 'ett'));
      link.sent.clear();
      await inbox.session.start();
      link.fromRadio([0x83]);
      await pumpEventQueue();
      expect(link.sent.where((f) => f[0] == cmdNextMessage), isEmpty);
      inbox.release();
      inbox.release();
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['ett']);
      expect(link.sent.where((f) => f[0] == cmdNextMessage), hasLength(2), reason: 'the message, and "no more"');
      queue.add(directFrame(text: 'två'));
      link.fromRadio([0x83]);
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['ett', 'två']);
      await inbox.session.start();         // never released: the link closed before
      await pumpEventQueue();
      wait = false;
      queue.add(directFrame(text: 'tre'));
      await inbox.session.start();
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['ett', 'två', 'tre'], reason: 'asked at every start');
    });

    test('one who asks for the messages gets them also while it waits', () async {
      final (_, inbox, got, queue) = await inboxWith([]);
      inbox.waitAtStart = () => true;
      queue.add(directFrame(text: 'ett'));
      await inbox.session.start();
      await inbox.drain();
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['ett']);
    });

    test('asks once at the start of a radio with nothing waiting, and gives nothing', () async {
      final (link, inbox, got, _) = await inboxWith([]);
      expect(got, isEmpty);
      expect(sentAfterStart(link), [cmdNextMessage]);
      expect(inbox.dropped, 0);
      expect(inbox.malformed, 0);
    });

    test('takes what waits when the radio says messages are waiting (0x83), and not at any other push', () async {
      final (link, _, got, queue) = await inboxWith([]);
      queue.addAll([directFrame(text: 'ny'), channelMessageFrame(text: 'Ada: nyare')]);
      link.fromRadio([0x88, 1]);
      await pumpEventQueue();
      expect(got, isEmpty);
      link.fromRadio([0x83]);
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['ny', 'nyare']);
      expect(sentAfterStart(link).length, 4);
    });

    test('counts and drops messages that are not plain text, and goes on to the next', () async {
      final (_, inbox, got, _) = await inboxWith([
        directFrame(type: 1, text: 'cli svar'),
        directFrame(text: 'vanlig'),
        directFrame(type: 2, extra: [1, 2, 3, 4], text: 'signerad'),
        directFrame(type: 3, text: 'kommando'),
        channelMessageFrame(type: 1, text: 'Ada: data'),
        channelMessageFrame(text: 'Ada: sist'),
      ]);
      expect(got.map((m) => m.text), ['vanlig', 'sist']);
      // A direct CLI data message is a repeater's answer: it goes to cliReplies, not counted.
      expect(inbox.dropped, 3);
      expect(inbox.malformed, 0);
    });

    test('a direct message of the CLI data type goes out on cliReplies only', () async {
      final replies = <String>[];
      final (_, inbox, got, _) = await inboxWith([directFrame(type: 1, text: 'cli svar'), directFrame(text: 'vanlig')], onCli: replies.add);
      expect(got.map((m) => m.text), ['vanlig']);
      expect(replies, ['cli svar']);
      expect(inbox.dropped, 0);
    });

    test('counts a message frame too short to read, and goes on to the next', () async {
      final (_, inbox, got, _) = await inboxWith([
        directFrame(text: '').sublist(0, 10),
        directFrame(text: 'hel'),
      ]);
      expect(got.map((m) => m.text), ['hel']);
      expect(inbox.malformed, 1);
      expect(inbox.dropped, 0);
    });

    test('runs one drain at a time: a push during a drain makes it ask once more after "no more messages"', () async {
      final (link, inbox, got, _) = await inboxWith([]);
      link.onSend = (_) => const [];
      final first = inbox.drain();
      await pumpEventQueue();
      link.fromRadio([0x83]);
      link.fromRadio([0x83]);
      final second = inbox.drain();
      await pumpEventQueue();
      expect(sentAfterStart(link).length, 2, reason: 'the start\'s and one more: no second drain beside the first');
      link.fromRadio(directFrame(text: 'a'));
      await pumpEventQueue();
      link.fromRadio(noMoreMessages);
      await pumpEventQueue();
      expect(sentAfterStart(link).length, 4, reason: 'asked once more, for what the pushes were about');
      link.fromRadio(directFrame(text: 'b'));
      await pumpEventQueue();
      link.fromRadio(noMoreMessages);
      await first;
      await second;
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['a', 'b']);
      expect(sentAfterStart(link).length, 5, reason: 'and not a third round');
    });

    test('does not take another command\'s answer, and no other command takes a message', () async {
      final (link, inbox, got, _) = await inboxWith([]);
      link.onSend = (_) => const [];
      final drained = inbox.drain();
      final other = inbox.session.request(Uint8List.fromList([20]), expect: {12, 16});
      await pumpEventQueue();
      expect(sentAfterStart(link), [cmdNextMessage, cmdNextMessage], reason: 'the other command waits its turn');
      link.fromRadio([12, 1]);
      link.fromRadio(directFrame(text: 'till inkorgen'));
      await pumpEventQueue();
      expect(sentAfterStart(link), [cmdNextMessage, cmdNextMessage, 20]);
      link.fromRadio([12, 2]);
      expect(await other, [12, 2]);
      await pumpEventQueue();
      link.fromRadio(noMoreMessages);
      await drained;
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['till inkorgen']);
    });

    test('a push between "next message" and its answer is not the answer', () async {
      final (link, _, got, queue) = await inboxWith([]);
      queue.add(directFrame(text: 'efter'));
      final sync = link.onSend!;
      link.onSend = (f) => [[0x88, 16, 16], ...sync(f)];
      link.fromRadio([0x83]);
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['efter']);
    });

    test('fails a drain that was asked for when the radio fails, and passes on what came before', () async {
      final (link, inbox, got, _) = await inboxWith([]);
      var asked = 0;
      link.onSend = (_) => asked++ == 0 ? [directFrame(text: 'först')] : [[1, 4]];
      await expectLater(inbox.drain(), throwsA(isA<RadioRefused>()));
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['först']);
    });

    test('stays quiet when the radio fails a drain set off by a push, and drains again at the next push', () async {
      final (link, _, got, queue) = await inboxWith([]);
      final sync = link.onSend!;
      link.onSend = (_) => [[1, 4]];
      link.fromRadio([0x83]);
      await pumpEventQueue();
      queue.add(directFrame(text: 'senare'));
      link.onSend = sync;
      link.fromRadio([0x83]);
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['senare']);
    });

    test('drains again after the link was lost and the session started anew', () async {
      final (link, inbox, got, queue) = await inboxWith([directFrame(text: 'ett')]);
      link.drop();
      await pumpEventQueue();
      await expectLater(inbox.drain(), throwsA(isA<RadioNotStarted>()));
      queue.add(directFrame(text: 'två'));
      await link.open();
      await inbox.session.start();
      await pumpEventQueue();
      expect(got.map((m) => m.text), ['ett', 'två']);
    });

    test('that is put away hears no more pushes', () async {
      final (link, inbox, _, _) = await inboxWith([]);
      final sent = link.sent.length;
      await inbox.dispose();
      link.fromRadio([0x83]);
      await pumpEventQueue();
      expect(link.sent.length, sent);
    });
  });
}
