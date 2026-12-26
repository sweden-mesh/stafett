import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/kept_contacts.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';

Contact person(int seed, String name, {int heard = 1700000000, int modified = 1700000100, int flags = 0, int pathLength = 0xFF, List<int> path = const [], int lat = 0}) =>
    Contact.parse(Uint8List.fromList(contactFrame(
      seed: seed, name: name, lastAdvert: heard, lastModified: modified, flags: flags, pathLength: pathLength, path: path, lat: lat,
    )));

/// The public keys of two radios of the owner.
final one = 'a1' * 32, two = 'b2' * 32;

/// A store that counts what it is asked to write, and fails while [full].
class CountingStore extends MemoryChatStore {
  final List<(int, int)> writes = [];
  bool full = false;

  @override
  Future<void> keepContacts(String radio, {required List<KeptContact> put, required List<String> gone}) async {
    // As a real write: the next piece of work gets its turn meanwhile.
    await Future<void>.delayed(Duration.zero);
    if (full) throw StateError('no space left');
    writes.add((put.length, gone.length));
    await super.keepContacts(radio, put: put, gone: gone);
  }
}

void main() {
  late CountingStore store;
  late KeptContacts kept;
  setUp(() async {
    store = CountingStore();
    kept = await KeptContacts.load(store);
  });

  List<String> names([List<Contact> own = const []]) => [for (final contact in kept.withThoseOf(own)) contact.name];

  test('those of a radio that is away are there beside the own ones, and after a restart', () async {
    final ada = person(1, 'Ada'), bo = person(2, 'Bo'), cia = person(3, 'Cia');
    await kept.follow(one, [cia, ada]);
    await kept.follow(two, [bo, ada]);
    expect(names([bo, ada]), ['Bo', 'Ada', 'Cia'], reason: 'the own ones first, in the radio\'s order, each once');
    expect(names(), ['Ada', 'Bo', 'Cia'], reason: 'by key');
    kept = await KeptContacts.load(store);
    expect(names([bo, ada]), ['Bo', 'Ada', 'Cia']);
    expect(names(), ['Ada', 'Bo', 'Cia'], reason: 'by key');
  });

  test('another radio\'s contact has no path and no flags, and keeps what its adverts say', () async {
    await kept.follow(one, [person(1, 'Ada', flags: 1, pathLength: 1, path: [7], lat: 57780000)]);
    final ada = kept.withThoseOf(const []).single;
    expect((ada.hasPath, ada.outPath.length, ada.flags), (false, 0, 0));
    expect((ada.name, ada.type, ada.latitude, ada.lastAdvert, ada.lastModified), ('Ada', ContactType.chat, 57.78, 1700000000, 1700000100));
    expect(ada.publicKey, person(1, 'Ada').publicKey);
  });

  test('the newest advert\'s words count for all, with the own radio\'s path and flags', () async {
    final old = person(1, 'Ada', flags: 1, pathLength: 1, path: [7]);
    await kept.follow(one, [old]);
    await kept.follow(two, [person(1, 'Ada-2', heard: 1700000500)]);
    final ada = kept.withThoseOf([old]).single;
    expect((ada.name, ada.flags, ada.outPath.single), ('Ada-2', 1, 7));
    // The first radio's list again does not bring the old name back, nor write anything.
    store.writes.clear();
    expect(await kept.follow(one, [old]), isFalse);
    expect(names(), ['Ada-2']);
    expect(store.writes, isEmpty);
  });

  test('of the same advert, the one heard later counts', () async {
    await kept.follow(one, [person(1, 'Ada', modified: 5)]);
    await kept.follow(two, [person(1, 'Ada', modified: 9)]);
    expect(kept.withThoseOf(const []).single.lastModified, 9);
    await kept.follow(one, [person(1, 'Ada', modified: 7)]);
    expect(kept.withThoseOf(const []).single.lastModified, 9);
  });

  test('one that nobody held any more is as the next radio says, also when its clock was put back', () async {
    final ada = person(1, 'Ada', heard: 1900000000);
    await store.keepConversation(ConversationId.contact(ada), title: 'Ada');
    await kept.follow(one, [ada]);
    await kept.follow(one, const []);
    await kept.follow(one, [person(1, 'Ada-2')]);
    expect(names(), ['Ada-2']);
  });

  test('a radio left alone with an older name does not bring it back, until it hears a newer advert', () async {
    await kept.follow(one, [person(1, 'Ada')]);
    await kept.follow(two, [person(1, 'Ada-2', heard: 1700000500)]);
    await kept.follow(two, const []);
    expect(await kept.follow(one, [person(1, 'Ada', modified: 1700009999)]), isFalse);
    expect(names(), ['Ada-2']);
    await kept.follow(one, [person(1, 'Ada-3', heard: 1700000900)]);
    expect(names(), ['Ada-3']);
  });

  test('a radio alone with a contact is right about it, also with no new advert', () async {
    await kept.follow(one, [person(1, 'Ada')]);
    await kept.follow(one, [person(1, 'Ada', modified: 3)]);
    expect(kept.withThoseOf(const []).single.lastModified, 3);
  });

  test('one no radio holds is gone, one the other still holds is not', () async {
    final ada = person(1, 'Ada'), bo = person(2, 'Bo');
    await kept.follow(one, [ada, bo]);
    await kept.follow(two, [ada]);
    expect(await kept.follow(one, const []), isTrue);
    expect(names(), ['Ada']);
    await kept.follow(two, const []);
    expect(names(), isEmpty);
    expect(await store.keptContacts(), isEmpty);
  });

  test('one no radio holds, with a conversation, is kept but not listed as known', () async {
    final ada = person(1, 'Ada');
    await store.keepConversation(ConversationId.contact(ada), title: 'Ada');
    await kept.follow(one, [ada]);
    await kept.follow(one, const []);
    expect((await store.keptContacts()).single.radios, isEmpty);
    expect(names(), isEmpty);
    await kept.follow(two, [ada]);
    expect(names(), ['Ada']);
  });

  test('only what changed is written', () async {
    final many = [for (var i = 1; i <= 6; i++) person(i * 32, 'P$i')];
    await kept.follow(one, many);
    expect(await kept.follow(one, many), isFalse);
    await kept.follow(one, [...many.skip(1), person(32, 'P1', heard: 1700000900)]);
    await kept.follow(one, many.skip(2).toList());
    expect(store.writes, [(6, 0), (1, 0), (0, 2)]);
  });

  test('two radios at the same moment both count', () async {
    final ada = person(1, 'Ada');
    await Future.wait([kept.follow(one, [ada]), kept.follow(two, [ada])]);
    expect(await kept.follow(one, const []), isTrue);
    expect(names(), ['Ada']);
  });

  test('a full phone is told of, changes nothing, and the next time it is written', () async {
    store.full = true;
    await expectLater(kept.follow(one, [person(1, 'Ada')]), throwsStateError);
    expect(names(), isEmpty);
    store.full = false;
    expect(await kept.follow(one, [person(1, 'Ada')]), isTrue);
    expect(names(), ['Ada']);
  });
}
