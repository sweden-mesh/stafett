import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/contact_tidier.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/contact_book.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';

const cmdRemoveContact = 15;

class Bench {
  Bench(this.link, this.book, this.store, this.tidier);

  final ScriptedLink link;
  final ContactBook book;
  final MemoryChatStore store;
  final ContactTidier tidier;

  /// The first key byte of each contact a remove command named.
  List<int> get asked => [for (final f in link.sent.where((f) => f[0] == cmdRemoveContact)) f[1]];
  List<String> get names => [for (final c in book.contacts) c.name];
}

/// Ten contacts, seeds 1, 9, 17 ..., the first the oldest, on a radio with room for [room].
/// [onRemove] answers each remove command.
Future<Bench> bench({int room = 10, int? most, Iterable<List<int>> Function(Uint8List frame)? onRemove, int repeaterAt = -1}) async {
  final frames = [
    for (var i = 0; i < 10; i++)
      contactFrame(seed: 1 + i * 8, name: 'Nr $i', lastModified: 1700000000 + i, type: i == repeaterAt ? 2 : 1),
  ];
  final start = radio({
    cmdDeviceQuery: [deviceInfoFrame(halfContacts: room ~/ 2)],
    cmdGetContacts: contactList(frames),
  });
  final link = ScriptedLink();
  link.onSend = (f) => f[0] == cmdRemoveContact ? (onRemove?.call(f) ?? [ok]) : start(f);
  await link.open();
  final session = sessionOn(link);
  await session.start();
  final book = ContactBook(session);
  await book.refresh();
  final store = MemoryChatStore();
  return Bench(link, book, store, most == null ? ContactTidier(book, store) : ContactTidier(book, store, most: most));
}

ConversationId idOf(int seed) => ConversationId.contactKey(key(seed));

void main() {
  test('takes away what is over the share, oldest first, one command each, and says how many', () async {
    final b = await bench();
    expect(await b.tidier.pass(), 2);
    expect(b.asked, [1, 9]);
    expect(b.link.sent.last, [cmdRemoveContact, ...key(9)]);
    expect(b.names, [for (var i = 2; i < 10; i++) 'Nr $i']);
    expect(await b.tidier.pass(), 0, reason: 'at the share now');
    expect(b.asked, hasLength(2));
  });

  test('repeaters go before people', () async {
    final b = await bench(repeaterAt: 7);
    await b.tidier.pass();
    expect(b.asked, [57, 1]);
  });

  test('a contact with a stored conversation is never taken away', () async {
    final b = await bench();
    await b.store.keepConversation(idOf(1), title: 'Nr 0');
    await b.store.keepConversation(idOf(17), title: 'Nr 2');
    expect(await b.tidier.pass(), 2);
    expect(b.asked, [9, 25]);
  });

  test('nor one that an unknown sender\'s conversation may belong to', () async {
    final b = await bench();
    await b.store.keepConversation(ConversationId.unknownSender(key(9).sublist(0, 6)), title: '?');
    await b.tidier.pass();
    expect(b.asked, [1, 17]);
  });

  test('a channel\'s conversation protects nobody', () async {
    final b = await bench();
    await b.store.keepConversation(ConversationId.parse('c:0102030405060708'), title: '#prat');
    await b.tidier.pass();
    expect(b.asked, [1, 9]);
  });

  test('a conversation that begins during the pass still protects its contact', () async {
    late final Bench b;
    b = await bench(
      room: 8,
      onRemove: (f) {
        // While the first command is on its way, a message from the next one in line is stored.
        if (f[1] == 1) b.store.keepConversation(idOf(9), title: 'Nr 1');
        return [ok];
      },
    );
    expect(await b.tidier.pass(), 3);
    expect(b.asked, [1, 17, 25], reason: 'four were named, the second is skipped and not replaced');
    expect(b.names, contains('Nr 1'));
  });

  test('so does one of an unknown sender that begins during the pass', () async {
    late final Bench b;
    b = await bench(
      room: 8,
      onRemove: (f) {
        if (f[1] == 1) b.store.keepConversation(ConversationId.unknownSender(key(9).sublist(0, 6)), title: 'okänd');
        return [ok];
      },
    );
    expect(await b.tidier.pass(), 3);
    expect(b.asked, [1, 17, 25]);
  });

  test('a pass takes at most the number given, 20 when none is', () async {
    final b = await bench(room: 2, most: 3);
    expect(await b.tidier.pass(), 3);
    expect(b.asked, [1, 9, 17]);
    expect((await bench()).tidier.most, 20);
  });

  test('a refusal ends the pass: nothing more is sent, and what was taken stays taken', () async {
    final b = await bench(room: 5, onRemove: (f) => f[1] == 9 ? [[1, 2]] : [ok]);
    expect(await b.tidier.pass(), 1);
    expect(b.asked, [1, 9]);
    expect(b.names, hasLength(9));
    expect(b.names, isNot(contains('Nr 0')));
  });

  test('a radio that does not answer ends the pass', () async {
    final b = await bench(room: 5, onRemove: (f) => const []);
    expect(await b.tidier.pass(), 0);
    expect(b.asked, [1]);
    expect(b.names, hasLength(10));
  });

  test('one pass at a time: who asks during a pass gets that pass\'s end', () async {
    final b = await bench();
    final first = b.tidier.pass();
    final second = b.tidier.pass();
    expect(await first, 2);
    expect(await second, 2);
    expect(b.asked, [1, 9]);
    expect(await b.tidier.pass(), 0, reason: 'and a new pass can start afterwards');
  });

  test('a radio whose room is not known is left alone', () async {
    final b = await bench(room: 0);
    expect(await b.tidier.pass(), 0);
    expect(b.asked, isEmpty);
  });
}
