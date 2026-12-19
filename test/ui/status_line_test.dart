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
  group('the header\'s tint', () {
    test('red with no radio chosen, and while the chosen one is not connected, with or without a fault', () {
      expect(headerTint(status(LinkState.connected), hasRadio: false), HeaderTint.off);
      expect(headerTint(status(LinkState.off), hasRadio: true), HeaderTint.off);
      expect(headerTint(status(LinkState.off, fault: LinkFault.bluetoothOff), hasRadio: true), HeaderTint.off);
    });

    test('yellow while connecting, also once the link is up and the radio has not answered yet', () {
      expect(headerTint(status(LinkState.connecting), hasRadio: true), HeaderTint.connecting);
      expect(headerTint(status(LinkState.connected), hasRadio: true), HeaderTint.connecting);
    });

    test('green once the radio has answered', () {
      expect(headerTint(status(LinkState.connected, name: 'Kanot-7'), hasRadio: true), HeaderTint.connected);
    });
  });

  group('the state as a sentence, for "Settings" and the notification', () {
    test('connecting, before the radio has said its name and after', () {
      expect(statusWords(status(LinkState.connecting)), const StatusWords('Connecting…'));
      expect(statusWords(status(LinkState.connected)), const StatusWords('Connecting…'));
      expect(statusWords(status(LinkState.connecting, name: '')), const StatusWords('Connecting…'));
      expect(statusWords(status(LinkState.connecting, name: 'Kanot-7')), const StatusWords('Connecting to Kanot-7…'));
    });

    test('connected: the radios heard passing messages on, none, one and several', () {
      StatusWords at(int n) => statusWords(status(LinkState.connected, name: 'Kanot-7', repeaters: n));
      expect(at(0), const StatusWords('Connected. Waiting to hear other radios.'));
      expect(at(1), const StatusWords('Connected. 1 radio nearby passes messages on.'));
      expect(at(2), const StatusWords('Connected. 2 radios nearby pass messages on.'));
      expect(at(12), const StatusWords('Connected. 12 radios nearby pass messages on.'));
    });

    test('closed on purpose is no fault', () {
      expect(statusWords(status(LinkState.off)), const StatusWords('Not connected.'));
    });

    test('every fault has a sentence, and one on what to do', () {
      const words = {
        LinkFault.outOfRange: 'Radio out of reach. Trying again.',
        LinkFault.radioGone: 'Radio out of reach. Trying again.',
        LinkFault.other: 'Radio out of reach. Trying again.',
        LinkFault.bluetoothOff: 'Bluetooth is off.',
        LinkFault.staleBond: 'The radio must be connected again.',
        LinkFault.pairingRefused: 'The radio must be connected again.',
        LinkFault.permissionMissing: 'Stafett cannot use Bluetooth.',
      };
      expect(words.keys.toSet(), LinkFault.values.toSet());
      words.forEach((fault, said) {
        expect(statusWords(status(LinkState.off, fault: fault)), StatusWords(said, isFault: true), reason: fault.name);
        expect(linkTodo(status(LinkState.off, fault: fault)), isNotEmpty, reason: fault.name);
      });
      expect(linkTodo(status(LinkState.off)), isNull, reason: 'closed on purpose: nothing to do');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.outOfRange)), 'Switch it on and hold it near your phone.');
      expect(linkTodo(status(LinkState.off, fault: LinkFault.bluetoothOff)), 'Switch Bluetooth on to reach your radio.');
    });

    test('status words are equal by both parts', () {
      const a = StatusWords('x', isFault: true);
      expect(a, const StatusWords('x', isFault: true));
      expect(a.hashCode, const StatusWords('x', isFault: true).hashCode);
      expect(a, isNot(const StatusWords('y', isFault: true)));
      expect(a, isNot(const StatusWords('x')));
      expect(a.toString(), 'StatusWords(x, fault)');
    });
  });

  group('the header\'s one short line', () {
    HeaderWords head(AppStatus s, {bool hasRadio = true, bool canPair = false, bool canOpenRadio = false}) =>
        headerWords(s, hasRadio: hasRadio, canPair: canPair, canOpenRadio: canOpenRadio);

    test('no radio chosen: a tap opens the pairing when there is one', () {
      expect(head(status(LinkState.off), hasRadio: false), const HeaderWords('No radio connected'));
      expect(head(status(LinkState.off), hasRadio: false, canPair: true), const HeaderWords('No radio connected', tap: StatusTap.pairing));
      expect(
        head(status(LinkState.off), hasRadio: false, canOpenRadio: true),
        const HeaderWords('No radio connected'),
        reason: '"Settings" is nothing to open without a radio',
      );
    });

    test('connecting never says the radio\'s name: a name may be 31 bytes long', () {
      expect(head(status(LinkState.connecting)), const HeaderWords('Connecting…'));
      expect(head(status(LinkState.connected)), const HeaderWords('Connecting…'), reason: 'connected, and not started yet');
      expect(head(status(LinkState.connecting, name: 'Ann-Charlotte Bergman Sundqvist')), const HeaderWords('Connecting…'));
    });

    test('connected: alone while no other radio is heard, else with the count of radios nearby', () {
      HeaderWords at(int n) => head(status(LinkState.connected, name: 'Kanot-7', repeaters: n));
      expect(at(0), const HeaderWords('Connected'));
      expect(at(1), const HeaderWords('Connected · 1 radio nearby'));
      expect(at(2), const HeaderWords('Connected · 2 radios nearby'));
      expect(at(120), const HeaderWords('Connected · 120 radios nearby'));
    });

    test('closed on purpose is no fault', () {
      expect(head(status(LinkState.off)), const HeaderWords('Not connected'));
    });

    test('out of reach, for every fault the app retries by itself: a fault, and no "Tap to fix"', () {
      for (final fault in [LinkFault.outOfRange, LinkFault.radioGone, LinkFault.other]) {
        expect(
          head(status(LinkState.off, fault: fault), canOpenRadio: true),
          const HeaderWords('Radio out of reach', isFault: true, tap: StatusTap.radio),
          reason: fault.name,
        );
      }
    });

    test('a fault the person has to mend, with "Tap to fix" only when there is something to open', () {
      const words = {
        LinkFault.bluetoothOff: 'Bluetooth is off',
        LinkFault.staleBond: 'Connect the radio again',
        LinkFault.pairingRefused: 'Connect the radio again',
        LinkFault.permissionMissing: 'Bluetooth is not allowed',
      };
      words.forEach((fault, said) {
        final plain = head(status(LinkState.off, fault: fault));
        expect(plain, HeaderWords(said, isFault: true), reason: fault.name);
        expect(plain.withMore, said);
        final open = head(status(LinkState.off, fault: fault), canOpenRadio: true);
        expect(open, HeaderWords(said, more: 'Tap to fix', isFault: true, tap: StatusTap.radio), reason: fault.name);
        expect(open.withMore, '$said · Tap to fix');
      });
    });

    test('every fault has a line', () {
      for (final fault in LinkFault.values) {
        final said = head(status(LinkState.off, fault: fault));
        expect(said.isFault, isTrue, reason: fault.name);
        expect(said.words, isNotEmpty);
      }
    });

    test('with "Settings" to open, every line with a radio opens it', () {
      for (final s in [status(LinkState.connecting), status(LinkState.connected, name: 'R'), status(LinkState.off), status(LinkState.off, fault: LinkFault.radioGone)]) {
        expect(head(s, canOpenRadio: true).tap, StatusTap.radio);
        expect(head(s, canPair: true).tap, StatusTap.nothing);
      }
    });

    test('no line says a radio person\'s word, the region or the radio\'s name, has a full stop or an exclamation mark, or is longer than 30 letters', () {
      final lines = [
        for (final link in LinkState.values)
          for (final fault in [null, ...LinkFault.values])
            for (final n in [0, 1, 3, 120])
              for (final scope in const [ScopeChoice(null, ScopeSource.none), ScopeChoice('jkp', ScopeSource.learned)])
                head(status(link, fault: fault, name: 'SE-XXX-Hill-1A2B', repeaters: n, scope: scope), canOpenRadio: true),
        head(status(LinkState.off), hasRadio: false, canPair: true),
      ];
      for (final line in lines) {
        final said = line.withMore;
        expect(said.contains(RegExp(r'[.!]')), isFalse, reason: said);
        expect(said.toLowerCase().contains(RegExp('repeater|jkp|hill|region')), isFalse, reason: said);
        expect(line.words.length, lessThanOrEqualTo(30), reason: said);
        expect(said.length, lessThanOrEqualTo(37), reason: said);
      }
    });

    test('header words are equal by all four parts', () {
      const a = HeaderWords('x', more: 'm', isFault: true, tap: StatusTap.radio);
      expect(a, const HeaderWords('x', more: 'm', isFault: true, tap: StatusTap.radio));
      expect(a.hashCode, const HeaderWords('x', more: 'm', isFault: true, tap: StatusTap.radio).hashCode);
      expect(a, isNot(const HeaderWords('y', more: 'm', isFault: true, tap: StatusTap.radio)));
      expect(a, isNot(const HeaderWords('x', isFault: true, tap: StatusTap.radio)));
      expect(a, isNot(const HeaderWords('x', more: 'm', tap: StatusTap.radio)));
      expect(a, isNot(const HeaderWords('x', more: 'm', isFault: true)));
      expect(a.toString(), 'HeaderWords(x · m, fault, radio)');
    });
  });

  group('the one band under the header', () {
    HeaderBand? band({
      bool hasRadio = true,
      bool canPair = true,
      bool isFault = false,
      bool reportWaiting = false,
      bool nothingHeard = false,
      Set<HeaderBand> hidden = const {},
    }) => headerBand(hasRadio: hasRadio, canPair: canPair, isFault: isFault, reportWaiting: reportWaiting, nothingHeard: nothingHeard, hidden: hidden);

    test('all is well: none', () {
      expect(band(), isNull);
      expect(band(hasRadio: false, canPair: false), isNull, reason: 'nothing opens the pairing');
    });

    test('each thing alone gives its band', () {
      expect(band(hasRadio: false), HeaderBand.connect);
      expect(band(isFault: true), HeaderBand.search);
      expect(band(reportWaiting: true), HeaderBand.report);
      expect(band(nothingHeard: true), HeaderBand.noRadios);
    });

    test('one at a time, the most pressing first: connecting, then the report, then the hint', () {
      expect(band(hasRadio: false, reportWaiting: true), HeaderBand.connect);
      expect(band(isFault: true, reportWaiting: true, nothingHeard: true), HeaderBand.search);
      expect(band(reportWaiting: true, nothingHeard: true), HeaderBand.report);
    });

    test('a closed band makes room for the next', () {
      expect(band(isFault: true, reportWaiting: true, hidden: {HeaderBand.search}), HeaderBand.report);
      expect(band(isFault: true, hidden: {HeaderBand.search}), isNull);
      expect(band(nothingHeard: true, hidden: {HeaderBand.noRadios}), isNull);
      expect(band(isFault: true, nothingHeard: true, hidden: {HeaderBand.search}), HeaderBand.noRadios);
    });

    test('the way to connect a radio cannot be closed, and the report goes only with an answer', () {
      expect(band(hasRadio: false, hidden: HeaderBand.values.toSet()), HeaderBand.connect);
      expect(band(reportWaiting: true, hidden: HeaderBand.values.toSet()), HeaderBand.report);
    });

    test('with nothing that opens the pairing, a fault has no band: there is no search to offer', () {
      expect(band(canPair: false, isFault: true), isNull);
      expect(band(hasRadio: false, canPair: false, reportWaiting: true), HeaderBand.report);
    });

    test('with no radio chosen there is no hint about other radios', () {
      expect(band(hasRadio: false, canPair: false, nothingHeard: true), isNull);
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
