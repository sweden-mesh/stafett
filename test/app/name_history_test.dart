import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/chat.dart';
import 'package:stafett/src/app/name_history.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';
import 'app_state_test.dart';

/// A store that counts the names it is given.
class CountingStore extends MemoryChatStore {
  CountingStore({super.now});

  int names = 0;

  @override
  Future<bool> keepName(String key, String name, DateTime at) {
    names++;
    return super.keepName(key, name, at);
  }
}

List<String> namesOf(Bench b, int seed) => [for (final kept in b.app.names.of(key(seed))) kept.name];

List<int> seeds(List<Contact> people) => [for (final person in people) person.publicKey[0]];

/// A store that is slow to keep a name.
class _SlowNames extends MemoryChatStore {
  @override
  Future<bool> keepName(String key, String name, DateTime at) async {
    await pumpEventQueue(times: 3);
    return super.keepName(key, name, at);
  }
}

void main() {
  test('two radios\' lists can come at once: the names are followed one list at a time', () async {
    var time = phoneTime;
    final store = _SlowNames();
    final names = await NameHistory.load(store, now: () => time = time.add(const Duration(seconds: 1)));
    Contact person(String name) => Contact.parse(Uint8List.fromList(contactFrame(seed: 1, name: name)));
    await names.follow([person('Ada')]);
    await Future.wait([names.follow([person('Ada Lind')]), names.follow([person('Ada Lind')])]);
    expect([for (final kept in names.of(key(1))) kept.name], ['Ada', 'Ada Lind']);
  });

  group('a contact\'s names (NEWCOMER-APP-24)', () {
    test('a rename by advert: the chat\'s title follows, both names are kept, and nothing is announced', () async {
      final radio = Radio();
      final b = await bench(radio: radio);
      await b.receive(directFrame(seed: 1, text: 'hej'));
      final adaId = ConversationId.contactKey(key(1));
      expect(namesOf(b, 1), ['Ada']);
      final before = b.app.names.of(key(1)).single.firstSeen;
      final arrivals = <Object>[];
      final listening = b.app.arrivals.listen(arrivals.add);
      await b.pass(const Duration(days: 2));
      radio.contacts[0] = contactFrame(seed: 1, name: 'Ada Lind');
      await b.hear([0x80, ...key(1)]);
      expect((await b.store.conversation(adaId))!.title, 'Ada Lind');
      expect(namesOf(b, 1), ['Ada', 'Ada Lind']);
      final changed = before.add(const Duration(days: 2));
      expect(b.app.names.of(key(1)).first.lastSeen, changed, reason: 'the day the old name gave way');
      expect(b.app.names.of(key(1)).last.firstSeen, changed);
      expect([for (final kept in b.app.names.earlier(key(1), 'Ada Lind')) kept.name], ['Ada']);
      expect(arrivals, isEmpty, reason: 'a new name is no message');
      expect(b.errors, isEmpty);
      await listening.cancel();
    });

    test('an old group message under the old name still finds the person, with NEWCOMER-APP-20\'s tolerance', () async {
      final radio = Radio()..contacts = [contactFrame(seed: 1, name: 'Gåsen'), contactFrame(seed: 9, name: 'Bo')];
      final b = await bench(radio: radio);
      radio.contacts[0] = contactFrame(seed: 1, name: 'Gåsen 2');
      await b.hear([0x80, ...key(1)]);
      final chat = Chat(b.app, pratId);
      expect(seeds(chat.peopleNamed('Gåsen')), [1]);
      expect(seeds(chat.peopleNamed('Gåsen​ ')), [1], reason: 'a mark apart, an invisible character, a space');
      expect(seeds(chat.peopleNamed('Gåsen 2')), [1]);
      expect(chat.peopleNamed('gåsen'), isEmpty, reason: 'case counts, as before');
      expect(chat.personCloseTo('Gåsen'), isNull, reason: 'it is a name the person had, not a close one');
    });

    test('two keys that swap names: each name means the key that has it now', () async {
      final radio = Radio()..contacts = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 9, name: 'Bo')];
      final b = await bench(radio: radio);
      await b.pass(const Duration(hours: 1));
      radio.contacts = [contactFrame(seed: 1, name: 'Bo'), contactFrame(seed: 9, name: 'Ada')];
      await b.hear([0x80, ...key(1)]);
      await b.hear([0x80, ...key(9)]);
      final chat = Chat(b.app, pratId);
      expect(seeds(chat.peopleNamed('Ada')), [9], reason: 'not merged with the key that had it before');
      expect(seeds(chat.peopleNamed('Bo')), [1]);
      expect(namesOf(b, 1), ['Ada', 'Bo']);
      expect(namesOf(b, 9), ['Bo', 'Ada']);
    });

    test('a name nobody has now finds everyone who had it; the chooser then picks nobody', () async {
      final radio = Radio()..contacts = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 9, name: 'Ada')];
      final b = await bench(radio: radio);
      radio.contacts = [contactFrame(seed: 1, name: 'Ada A'), contactFrame(seed: 9, name: 'Ada B')];
      await b.hear([0x80, ...key(1)]);
      await b.hear([0x80, ...key(9)]);
      expect(seeds(Chat(b.app, pratId).peopleNamed('Ada')), [1, 9]);
    });

    test('a name given back is not kept twice: the one in between becomes the earlier name', () async {
      final radio = Radio();
      final b = await bench(radio: radio);
      for (final name in ['Ada 2', 'Ada']) {
        await b.pass(const Duration(days: 1));
        radio.contacts[0] = contactFrame(seed: 1, name: name);
        await b.hear([0x80, ...key(1)]);
      }
      expect(namesOf(b, 1), ['Ada', 'Ada 2']);
      expect([for (final kept in b.app.names.earlier(key(1), 'Ada')) kept.name], ['Ada 2']);
    });

    test('a name kept with a cut emoji, before they were left out, is not an earlier name', () async {
      final store = MemoryChatStore(now: () => phoneTime);
      final hex = ConversationId.contactKey(key(1)).value.substring(2);
      await store.keepName(hex, 'Ada \uFFFD', phoneTime);
      await store.keepName(hex, 'Adele', phoneTime.add(const Duration(hours: 1)));
      final names = await NameHistory.load(store);
      expect([for (final kept in names.earlier(key(1), 'Ada')) kept.name], ['Adele']);
      expect([for (final kept in names.earlier(key(1), 'Bea')) kept.name], ['Adele', 'Ada \uFFFD'], reason: 'the only trace of it');
      await store.keepName(hex, 'Ada', phoneTime.add(const Duration(days: 1)));
      final later = await NameHistory.load(store);
      expect([for (final kept in later.earlier(key(1), 'Bea')) kept.name], ['Ada', 'Adele'], reason: 'one name, once');
    });

    test('the same names again write nothing, also after a restart; an empty name changes nothing', () async {
      final store = CountingStore(now: () => phoneTime);
      final radio = Radio();
      final b = await bench(radio: radio, store: store);
      expect(store.names, 1);
      b.link.drop();
      await b.settle();
      await b.link.open();
      await b.settle();
      expect(store.names, 1, reason: 'the list read again at the next start has the same name');
      final again = await NameHistory.load(store, now: () => phoneTime);
      await again.follow(b.app.contacts.contacts);
      expect(store.names, 1, reason: 'a new run knows the names kept by the last');
      radio.contacts[0] = contactFrame(seed: 1, name: '');
      await b.hear([0x80, ...key(1)]);
      expect(store.names, 1);
      expect(namesOf(b, 1), ['Ada']);
    });
  });
}
