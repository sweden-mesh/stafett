import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stafett/bridge/shelf.dart';

void main() {
  late Directory folder;
  late Shelf shelf;
  Future<Shelf> open({int most = Shelf.defaultMost}) =>
      Shelf.open(databaseFactoryFfi, '${folder.path}/bridge.db', most: most);

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('bridge');
    shelf = await open();
  });
  tearDown(() async {
    await shelf.close();
    folder.deleteSync(recursive: true);
  });

  List<int> numbers(Pile? batch) => [for (final reading in batch!.readings) reading.n];

  test('readings are kept over a restart, and come oldest first, one run at a time', () async {
    await shelf.keep('a', 1, 'a1');
    await shelf.keep('a', 2, 'a2');
    await shelf.close();
    shelf = await open();
    await shelf.keep('b', 1, 'b1');
    await shelf.keep('a', 3, 'a3');
    final batch = await shelf.oldest(2);
    expect(batch!.run, 'a');
    expect(batch.readings, [(n: 1, body: 'a1'), (n: 2, body: 'a2')]);
    await shelf.forget(batch);
    expect((await shelf.oldest(60))!.run, 'b', reason: 'only what was sent is gone, and the same number of another run is another');
    await shelf.forget((await shelf.oldest(60))!);
    expect(numbers(await shelf.oldest(60)), [3]);
    expect(await shelf.count(), (1, 0));
    await shelf.forget((await shelf.oldest(60))!);
    expect(await shelf.oldest(60), isNull);
    expect(await shelf.count(), (0, 0));
  });

  test('when it is full the oldest reading goes', () async {
    await shelf.close();
    shelf = await open(most: 3);
    for (var n = 1; n <= 5; n++) {
      await shelf.keep('a', n, '$n');
    }
    expect(numbers(await shelf.oldest(60)), [3, 4, 5]);
  });

  test('a refused reading is kept, and is not in the way', () async {
    for (var n = 1; n <= 3; n++) {
      await shelf.keep('a', n, '$n');
    }
    await shelf.setAside('a', 1);
    expect(numbers(await shelf.oldest(60)), [2, 3]);
    expect(await shelf.count(), (2, 1));
    await shelf.keepAnswer(4, 'x');
    await shelf.setAnswerAside(4);
    await shelf.tryAgain();
    expect(numbers(await shelf.oldest(60)), [1, 2, 3]);
    expect((await shelf.oldestAnswer())!.id, 4);
  });

  test('what the radio was given is told once, in order, also after a restart', () async {
    expect(await shelf.ran(), '');
    await shelf.take(7, given: 'gps off');
    await shelf.take(8, given: 'gps on');
    await shelf.close();
    shelf = await open();
    final told = await shelf.ran();
    expect(told, 'gps off; gps on');
    await shelf.take(9, given: 'gps period 0'); // while the reading is taken
    await shelf.keep('a', 1, 'x', ran: told);
    expect(await shelf.ran(), 'gps period 0');
    await shelf.keep('a', 2, 'x', ran: 'gps period 0');
    expect(await shelf.ran(), '');
    expect(await shelf.lastCommand(), 9);
  });

  test('a command that was not given is taken back, and only that one', () async {
    await shelf.take(1, given: 'gps on');
    await shelf.take(2, given: 'gps on');
    await shelf.notGiven('gps on');
    expect(await shelf.ran(), 'gps on');
    await shelf.notGiven('on');
    expect(await shelf.ran(), 'gps on');
    await shelf.notGiven('gps on');
    expect(await shelf.ran(), '');
    await shelf.notGiven('gps on');
    expect((await shelf.ran(), await shelf.lastCommand()), ('', 2));
  });

  test('a reading that told of no command takes none away', () async {
    await shelf.take(1, given: 'gps on');
    await shelf.take(2, given: 'ver');
    await shelf.keep('a', 1, 'x');
    expect(await shelf.ran(), 'gps on; ver');
  });

  test('a command that is not for the radio leaves only its number', () async {
    expect(await shelf.lastCommand(), 0);
    await shelf.take(3);
    expect((await shelf.lastCommand(), await shelf.ran()), (3, ''));
  });

  test('answers come in order, and a refused one is not in the way', () async {
    expect(await shelf.oldestAnswer(), isNull);
    await shelf.keepAnswer(2, 'two');
    await shelf.keepAnswer(1, 'one');
    expect(await shelf.oldestAnswer(), (id: 1, answer: 'one'));
    await shelf.setAnswerAside(1);
    expect(await shelf.oldestAnswer(), (id: 2, answer: 'two'));
    await shelf.forgetAnswer(2);
    expect(await shelf.oldestAnswer(), isNull);
  });
}
