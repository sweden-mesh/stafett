import 'dart:math';

import 'server.dart';
import 'shelf.dart';

/// Hands over to our server what waits on one radio's shelf. One for each radio, for as long as the
/// app runs, so that its shelf is never emptied from two places at once.
class Sender {
  Sender(this.shelf, this.server, {this.onCount});

  final Shelf shelf;
  final GpsServer server;

  /// Told when [waiting] or [refused] may be new.
  void Function()? onCount;

  /// So many readings are set aside before the server gets a rest.
  static const int mostAside = 3;

  int waiting = 0;
  int refused = 0;
  Future<bool>? _sending;

  Future<void> count() async {
    final (left, aside) = await shelf.count();
    waiting = left;
    refused = aside;
    onCount?.call();
  }

  /// Hands over all that waits, answers first. False when the server could not take it now, or refused
  /// so many that more is wrong than a reading. A call
  /// while one is running gets that one's end.
  Future<bool> send() => _sending ??= _send().whenComplete(() => _sending = null);

  /// How many readings go in the next part.
  int _most = GpsServer.most;

  Future<bool> _send() async {
    while (true) {
      final answer = await shelf.oldestAnswer();
      if (answer == null) break;
      switch (await server.sendAnswer(answer.id, answer.answer)) {
        case Taken.yes:
          await shelf.forgetAnswer(answer.id);
        case Taken.never:
          await shelf.setAnswerAside(answer.id);
        case Taken.later:
          return false;
      }
    }
    // One reading that the server refuses makes it refuse all it came with: then half as many, down
    // to that one, which is set aside.
    var aside = 0;
    while (true) {
      final batch = await shelf.oldest(_most);
      if (batch == null) return true;
      switch (await server.sendReadings(batch.run, [for (final reading in batch.readings) reading.body])) {
        case Taken.yes:
          await shelf.forget(batch);
          _most = min(_most * 2, GpsServer.most);
        case Taken.never when batch.readings.length == 1:
          await shelf.setAside(batch.run, batch.readings.single.n);
          if (++aside == mostAside) {
            await count();
            return false;
          }
        case Taken.never:
          _most = batch.readings.length ~/ 2;
        case Taken.later:
          // On a slow connection the server hangs up before a large part is over.
          _most = max(1, batch.readings.length ~/ 2);
          return false;
      }
      await count();
    }
  }
}
