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
      expect(statusWords(status(LinkState.off), hasRadio: false), const StatusWords('No radio yet.'));
      expect(
        statusWords(status(LinkState.off), hasRadio: false, canPair: true),
        const StatusWords('No radio yet. Tap to pair one.', tap: StatusTap.pairing),
      );
      expect(
        statusWords(status(LinkState.off), hasRadio: false, canOpenRadio: true),
        const StatusWords('No radio yet.'),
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

    test('connected: the repeaters heard, none, one and several', () {
      StatusWords at(int n) => statusWords(status(LinkState.connected, name: 'Kanot-7', repeaters: n), hasRadio: true);
      expect(at(0), const StatusWords('Connected. No repeaters heard yet.'));
      expect(at(1), const StatusWords('Connected. 1 repeater heard.'));
      expect(at(2), const StatusWords('Connected. 2 repeaters heard.'));
      expect(at(12), const StatusWords('Connected. 12 repeaters heard.'));
    });

    test('the region is never said, whatever the scope', () {
      for (final scope in const [ScopeChoice('se', ScopeSource.country), ScopeChoice('jkp', ScopeSource.learned), ScopeChoice('se', ScopeSource.chosen)]) {
        final words = statusWords(status(LinkState.connected, name: 'Kanot-7', repeaters: 3, scope: scope), hasRadio: true).words;
        expect(words, 'Connected. 3 repeaters heard.');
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
        LinkFault.staleBond: 'Pairing was lost.',
        LinkFault.pairingRefused: 'Pairing was lost.',
        LinkFault.permissionMissing: 'Stafett may not use Bluetooth.',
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

    test('no line ends in an exclamation mark or is longer than fits one line', () {
      final lines = [
        for (final link in LinkState.values)
          for (final fault in [null, ...LinkFault.values])
            statusWords(status(link, fault: fault, name: 'SE-XXX-Hill-1A2B', repeaters: 120), hasRadio: true, canOpenRadio: true).words,
        statusWords(status(LinkState.off), hasRadio: false, canPair: true).words,
      ];
      for (final line in lines) {
        expect(line.contains('!'), isFalse, reason: line);
        expect(line.length, lessThanOrEqualTo(44), reason: line);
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
    final now = DateTime(2026, 12, 3, 12);

    test('today: the time, by the phone\'s 24 or 12 hour setting', () {
      expect(Strings.listTime(DateTime(2026, 12, 3, 8, 5), now, use24Hour: true), '08:05');
      expect(Strings.listTime(DateTime(2026, 12, 3, 0, 0), now, use24Hour: true), '00:00');
      expect(Strings.listTime(DateTime(2026, 12, 3, 8, 5), now, use24Hour: false), '8:05 am');
      expect(Strings.listTime(DateTime(2026, 12, 3, 0, 30), now, use24Hour: false), '12:30 am');
      expect(Strings.listTime(DateTime(2026, 12, 3, 12, 0), now, use24Hour: false), '12:00 pm');
      expect(Strings.listTime(DateTime(2026, 12, 3, 23, 59), now, use24Hour: false), '11:59 pm');
    });

    test('another day this year: the day and the month', () {
      expect(Strings.listTime(DateTime(2026, 12, 2, 23, 59), now, use24Hour: true), '2 Dec');
      expect(Strings.listTime(DateTime(2026, 11, 3, 12), now, use24Hour: true), '3 Nov');
      expect(Strings.listTime(DateTime(2026, 1, 31), now, use24Hour: false), '31 Jan');
    });

    test('another year: the year too, also on the same day and month', () {
      expect(Strings.listTime(DateTime(2025, 12, 3, 12), now, use24Hour: true), '3 Dec 2025');
    });
  });

  test('the count of unread messages is said in words for a screen reader', () {
    expect(Strings.unread(1), '1 unread message');
    expect(Strings.unread(2), '2 unread messages');
  });
}
