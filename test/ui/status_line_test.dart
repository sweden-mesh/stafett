import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/ui/status_line.dart';
import 'package:stafett/src/ui/strings.dart';

AppStatus status(LinkState link, {LinkFault? fault, String? name, int repeaters = 0, ScopeChoice? scope}) => AppStatus(
  link: link,
  fault: fault,
  radioName: name,
  scope: scope ?? const ScopeChoice(null, ScopeSource.none),
  repeatersHeard: repeaters,
);

void main() {
  group('the status line', () {
    test('no radio chosen', () {
      expect(statusWords(status(LinkState.off), hasRadio: false), const StatusWords('No radio connected.'));
      expect(
        statusWords(status(LinkState.off), hasRadio: false, canPair: true),
        const StatusWords('No radio connected. Tap to connect one.', tap: StatusTap.pairing),
      );
      expect(
        statusWords(status(LinkState.off), hasRadio: false, canOpenRadio: true),
        const StatusWords('No radio connected.'),
        reason: '"My radio" is nothing to open without a radio',
      );
    });

    test('connecting, before the radio has said its name and after', () {
      expect(statusWords(status(LinkState.connecting), hasRadio: true), const StatusWords('Connecting…'));
      expect(statusWords(status(LinkState.connected), hasRadio: true), const StatusWords('Connecting…'));
      expect(statusWords(status(LinkState.connecting, name: ''), hasRadio: true), const StatusWords('Connecting…'));
      expect(
        statusWords(status(LinkState.connecting, name: 'Kanot-7'), hasRadio: true),
        const StatusWords('Connecting to Kanot-7…'),
      );
    });

    test('connected: the radios heard passing messages on, none, one and several', () {
      StatusWords at(int n) => statusWords(status(LinkState.connected, name: 'Kanot-7', repeaters: n), hasRadio: true);
      expect(at(0), const StatusWords('Connected. Waiting to hear other radios.'));
      expect(at(1), const StatusWords('Connected. 1 radio nearby passes messages on.'));
      expect(at(2), const StatusWords('Connected. 2 radios nearby pass messages on.'));
      expect(at(12), const StatusWords('Connected. 12 radios nearby pass messages on.'));
    });

    test('no line with a radio says "repeater": the word is for the Advanced part', () {
      for (final link in LinkState.values) {
        for (final fault in [null, ...LinkFault.values]) {
          for (final n in [0, 1, 3]) {
            final words = statusWords(status(link, fault: fault, name: 'Kanot-7', repeaters: n), hasRadio: true, canOpenRadio: true).words;
            expect(words.toLowerCase().contains('repeater'), isFalse, reason: words);
          }
        }
      }
    });

    test('the region is never said, whatever the scope', () {
      for (final scope in const [ScopeChoice('se', ScopeSource.country), ScopeChoice('jkp', ScopeSource.learned), ScopeChoice('se', ScopeSource.chosen)]) {
        final words = statusWords(status(LinkState.connected, name: 'Kanot-7', repeaters: 3, scope: scope), hasRadio: true).words;
        expect(words, 'Connected. 3 radios nearby pass messages on.');
      }
    });

    test('closed on purpose is no fault', () {
      expect(statusWords(status(LinkState.off), hasRadio: true), const StatusWords('Not connected.'));
    });

    test('out of reach, for every fault the app retries by itself', () {
      for (final fault in [LinkFault.outOfRange, LinkFault.radioGone, LinkFault.other]) {
        expect(
          statusWords(status(LinkState.off, fault: fault), hasRadio: true),
          const StatusWords('Radio out of reach. Trying again.', isFault: true),
          reason: fault.name,
        );
      }
    });

    test('a fault the person has to mend, with "Tap to fix." only when there is something to open', () {
      const words = {
        LinkFault.bluetoothOff: 'Bluetooth is off.',
        LinkFault.staleBond: 'The radio must be connected again.',
        LinkFault.pairingRefused: 'The radio must be connected again.',
        LinkFault.permissionMissing: 'Stafett cannot use Bluetooth.',
      };
      words.forEach((fault, said) {
        expect(statusWords(status(LinkState.off, fault: fault), hasRadio: true), StatusWords(said, isFault: true), reason: fault.name);
        expect(
          statusWords(status(LinkState.off, fault: fault), hasRadio: true, canOpenRadio: true),
          StatusWords('$said Tap to fix.', isFault: true, tap: StatusTap.radio),
          reason: fault.name,
        );
      });
    });

    test('every fault has a line', () {
      for (final fault in LinkFault.values) {
        final said = statusWords(status(LinkState.off, fault: fault), hasRadio: true);
        expect(said.isFault, isTrue, reason: fault.name);
        expect(said.words, isNotEmpty);
      }
    });

    test('with "My radio" to open, every line with a radio opens it', () {
      for (final s in [status(LinkState.connecting), status(LinkState.connected, name: 'R'), status(LinkState.off), status(LinkState.off, fault: LinkFault.radioGone)]) {
        expect(statusWords(s, hasRadio: true, canOpenRadio: true).tap, StatusTap.radio);
        expect(statusWords(s, hasRadio: true, canPair: true).tap, StatusTap.nothing);
      }
    });

    test('no line has an exclamation mark or is longer than 46 letters: two lines of the header at most', () {
      final lines = [
        for (final link in LinkState.values)
          for (final fault in [null, ...LinkFault.values])
            statusWords(status(link, fault: fault, name: 'SE-XXX-Hill-1A2B', repeaters: 120), hasRadio: true, canOpenRadio: true).words,
        statusWords(status(LinkState.off), hasRadio: false, canPair: true).words,
      ];
      for (final line in lines) {
        expect(line.contains('!'), isFalse, reason: line);
        expect(line.length, lessThanOrEqualTo(46), reason: line);
      }
    });

    test('status words are equal by all three parts', () {
      const a = StatusWords('x', isFault: true, tap: StatusTap.radio);
      expect(a, const StatusWords('x', isFault: true, tap: StatusTap.radio));
      expect(a.hashCode, const StatusWords('x', isFault: true, tap: StatusTap.radio).hashCode);
      expect(a, isNot(const StatusWords('y', isFault: true, tap: StatusTap.radio)));
      expect(a, isNot(const StatusWords('x', tap: StatusTap.radio)));
      expect(a, isNot(const StatusWords('x', isFault: true)));
      expect(a.toString(), 'StatusWords(x, fault, radio)');
    });
  });

  group('the time in the list', () {
    // A Thursday.
    final now = DateTime(2026, 12, 3, 12);
    String at(DateTime at, {bool use24Hour = true}) => strings.listTime(at, now, use24Hour: use24Hour);

    test('today: the time, by the phone\'s 24 or 12 hour setting', () {
      expect(at(DateTime(2026, 12, 3, 8, 5)), '08:05');
      expect(at(DateTime(2026, 12, 3, 0, 0)), '00:00');
      expect(at(DateTime(2026, 12, 3, 23, 59)), '23:59', reason: 'later today is still today');
      expect(at(DateTime(2026, 12, 3, 8, 5), use24Hour: false), '8:05 am');
      expect(at(DateTime(2026, 12, 3, 0, 30), use24Hour: false), '12:30 am');
      expect(at(DateTime(2026, 12, 3, 12, 0), use24Hour: false), '12:00 pm');
      expect(at(DateTime(2026, 12, 3, 23, 59), use24Hour: false), '11:59 pm');
    });

    test('the day before, from its first minute to its last: "Yesterday"', () {
      expect(at(DateTime(2026, 12, 2, 23, 59)), 'Yesterday');
      expect(at(DateTime(2026, 12, 2, 0, 0)), 'Yesterday');
      expect(strings.listTime(DateTime(2026, 11, 30, 23), DateTime(2026, 12, 1, 0, 5), use24Hour: true), 'Yesterday', reason: 'across a month');
    });

    test('two to six days before: the weekday', () {
      expect(at(DateTime(2026, 12, 1, 23, 59)), 'Tuesday');
      expect(at(DateTime(2026, 12, 1, 0, 0)), 'Tuesday');
      expect(at(DateTime(2026, 11, 30, 12)), 'Monday');
      expect(at(DateTime(2026, 11, 29, 12)), 'Sunday');
      expect(at(DateTime(2026, 11, 28, 9)), 'Saturday');
      expect(at(DateTime(2026, 11, 27, 0, 0)), 'Friday', reason: 'six days before is the last with a weekday');
    });

    test('a week before or more: the day and the month, so that no weekday is taken for the one just past', () {
      expect(at(DateTime(2026, 11, 26, 23, 59)), '26 Nov');
      expect(at(DateTime(2026, 11, 3, 12)), '3 Nov');
      expect(at(DateTime(2026, 1, 31), use24Hour: false), '31 Jan');
    });

    test('another year: the year too, also on the same day and month', () {
      expect(at(DateTime(2025, 12, 3, 12)), '3 Dec 2025');
      expect(strings.listTime(DateTime(2026, 12, 31, 22), DateTime(2027, 1, 1, 9), use24Hour: true), 'Yesterday', reason: 'the night before is yesterday in any year');
      expect(strings.listTime(DateTime(2026, 12, 20), DateTime(2027, 1, 1, 9), use24Hour: true), '20 Dec 2026');
    });

    test('a day after today, from a clock that was wrong, is a date and never a weekday', () {
      expect(at(DateTime(2026, 12, 4, 0, 0)), '4 Dec');
      expect(at(DateTime(2026, 12, 6, 12)), '6 Dec');
      expect(at(DateTime(2027, 1, 2)), '2 Jan 2027');
    });

    test('a day is counted by the calendar, also in a week when the clocks change', () {
      // In zones with summer time the Sunday is 23 or 25 hours long; elsewhere this is a plain week.
      expect(strings.listTime(DateTime(2026, 3, 28, 23, 30), DateTime(2026, 3, 30, 0, 30), use24Hour: true), 'Saturday');
      expect(strings.listTime(DateTime(2026, 10, 24, 0, 30), DateTime(2026, 10, 25, 23, 30), use24Hour: true), 'Yesterday');
    });
  });

  test('the unread badge says the count, and "99+" above 99', () {
    expect(strings.unreadBadge(1), '1');
    expect(strings.unreadBadge(99), '99');
    expect(strings.unreadBadge(100), '99+');
  });

  test('the count of unread messages is said in words for a screen reader', () {
    expect(strings.unread(1), '1 unread message');
    expect(strings.unread(2), '2 unread messages');
  });
}
