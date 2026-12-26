import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/main_radio.dart';

Duration s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

void main() {
  const order = ['ficka', 'bil', 'hem'];

  ({String? main, Duration? askAgain}) at(num now, Map<String, num> since, {String? current, List<String> order = order}) =>
      mainRadio(order: order, connectedSince: since.map((id, t) => MapEntry(id, s(t))), now: s(now), current: current);

  test('no radio, or none connected: none is the main one, and nothing to wait for', () {
    expect(at(5, {}, order: []), (main: null, askAgain: null));
    expect(at(5, {}), (main: null, askAgain: null));
    expect(at(5, {}, current: 'ficka'), (main: null, askAgain: null));
  });

  test('with none in use the first connected one in the order is taken at once, not the one connected first', () {
    expect(at(100, {'hem': 1, 'bil': 99.9}), (main: 'bil', askAgain: null));
  });

  test('the main radio goes: the next connected one takes over at once', () {
    expect(at(100, {'bil': 99, 'hem': 1}, current: 'ficka'), (main: 'bil', askAgain: null));
  });

  test('when the one in use goes, one that came back a moment ago is taken without the wait', () {
    expect(at(100, {'ficka': 99, 'hem': 1}, current: 'bil'), (main: 'ficka', askAgain: null));
  });

  test('one that comes back takes over when it has been connected for 10 seconds, not a moment before', () {
    expect(at(50, {'ficka': 50, 'bil': 1}, current: 'bil'), (main: 'bil', askAgain: s(60)));
    expect(at(59.999, {'ficka': 50, 'bil': 1}, current: 'bil'), (main: 'bil', askAgain: s(60)));
    expect(at(60, {'ficka': 50, 'bil': 1}, current: 'bil'), (main: 'ficka', askAgain: null));
  });

  test('one after the main radio in the order changes nothing, however long it has been connected', () {
    expect(at(500, {'ficka': 499, 'bil': 1}, current: 'ficka'), (main: 'ficka', askAgain: null));
  });

  test('two before the one in use: the one that has waited is taken, and the first of all when its wait is up', () {
    expect(at(100, {'ficka': 97, 'bil': 85, 'hem': 1}, current: 'hem'), (main: 'bil', askAgain: s(107)));
    expect(at(107, {'ficka': 97, 'bil': 85, 'hem': 1}, current: 'bil'), (main: 'ficka', askAgain: null));
  });

  test('two that both wait: the time to ask again is the earliest, whichever comes first in the order', () {
    expect(at(100, {'ficka': 97, 'bil': 95, 'hem': 1}, current: 'hem'), (main: 'hem', askAgain: s(105)));
    expect(at(100, {'ficka': 95, 'bil': 97, 'hem': 1}, current: 'hem'), (main: 'hem', askAgain: s(105)));
  });

  test('the owner moves a radio that has long been connected to the top: it is the main one at once', () {
    expect(at(100, {'ficka': 1, 'bil': 1}, current: 'ficka', order: ['bil', 'ficka']), (main: 'bil', askAgain: null));
  });

  test('a radio the owner took away is not the main one, though still connected and in use', () {
    expect(at(100, {'ficka': 1, 'bil': 99}, current: 'ficka', order: ['bil']), (main: 'bil', askAgain: null));
    expect(at(100, {'ficka': 1}, current: 'ficka', order: ['bil']), (main: null, askAgain: null));
  });

  test('the wait can be another, also none', () {
    ({String? main, Duration? askAgain}) withHold(Duration hold) =>
        mainRadio(order: order, connectedSince: {'ficka': s(98), 'bil': s(1)}, now: s(100), current: 'bil', hold: hold);
    expect(withHold(s(3)), (main: 'bil', askAgain: s(101)));
    expect(withHold(Duration.zero), (main: 'ficka', askAgain: null));
  });

  test('a day of links that come and go: asked only at changes and at the time given, it is right at every second', () {
    final random = Random(9);
    final since = <String, Duration>{};
    String? main;
    Duration? askAgain;
    var switches = 0, asked = 0;
    for (var second = 0; second < 86400; second++) {
      final now = s(second);
      var changed = false;
      for (final id in order) {
        // Long and short spells: the short ones are under the 10 seconds as often as over them.
        if (random.nextInt(since.containsKey(id) ? 40 : 25) != 0) continue;
        since.containsKey(id) ? since.remove(id) : since[id] = now;
        changed = true;
      }
      final before = main;
      if (changed || askAgain == now) {
        asked++;
        (:main, :askAgain) = mainRadio(order: order, connectedSince: since, now: now, current: main);
      }
      expect(askAgain == null || askAgain > now, isTrue, reason: 'asked again at once, for ever, at $second');
      if (since.isEmpty) {
        expect(main, isNull);
        continue;
      }
      expect(since, contains(main), reason: 'the main radio is connected at $second');
      for (final earlier in order.takeWhile((id) => id != main)) {
        final up = since[earlier];
        expect(up == null || now - up < s(10), isTrue, reason: '$earlier has waited its 10 seconds at $second');
      }
      if (main != before && before != null && since.containsKey(before)) {
        switches++;
        expect(now - since[main]!, greaterThanOrEqualTo(s(10)), reason: 'took over from one still there at $second');
      }
    }
    expect(switches, greaterThan(100), reason: 'the day had real take-overs');
    expect(asked, lessThan(20000));
  });
}
