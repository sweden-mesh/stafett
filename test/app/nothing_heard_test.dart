import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/nothing_heard.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/scope/scope_engine.dart';

AppStatus status({LinkState link = LinkState.connected, String? name = 'Karin', int heard = 0, LinkFault? fault}) => AppStatus(
  link: link,
  fault: fault,
  radioName: name,
  scope: const ScopeChoice(null, ScopeSource.none),
  repeatersHeard: heard,
);

void main() {
  late DateTime now;
  late NothingHeard nothing;

  setUp(() {
    now = DateTime(2026, 12, 3, 12);
    nothing = NothingHeard(now: () => now);
  });

  void pass(Duration span) => now = now.add(span);

  test('it is time after 10 minutes connected with no other radio heard, and not a second before', () {
    expect(NothingHeard.after, const Duration(minutes: 10));
    expect(nothing.isTime, isFalse);
    expect(nothing.untilTime, isNull, reason: 'nothing is waited for before the first look');
    nothing.look(status());
    expect(nothing.isTime, isFalse);
    expect(nothing.untilTime, const Duration(minutes: 10));
    pass(const Duration(minutes: 9, seconds: 59));
    expect(nothing.isTime, isFalse);
    expect(nothing.untilTime, const Duration(seconds: 1));
    pass(const Duration(seconds: 1));
    expect(nothing.isTime, isTrue);
    expect(nothing.untilTime, isNull);
    pass(const Duration(hours: 3));
    nothing.look(status());
    expect(nothing.isTime, isTrue, reason: 'it stays, and a look at the same status does not start the wait again');
  });

  test('a look at the same status during the wait does not start it again', () {
    nothing.look(status());
    pass(const Duration(minutes: 6));
    nothing.look(status());
    expect(nothing.untilTime, const Duration(minutes: 4));
    pass(const Duration(minutes: 4));
    expect(nothing.isTime, isTrue);
  });

  test('a radio heard ends it at once, and the wait is whole again when none is counted any more', () {
    nothing.look(status());
    pass(const Duration(minutes: 11));
    expect(nothing.isTime, isTrue);
    nothing.look(status(heard: 1));
    expect(nothing.isTime, isFalse);
    expect(nothing.untilTime, isNull);
    pass(const Duration(minutes: 30));
    expect(nothing.isTime, isFalse, reason: 'a radio is counted: no time alone brings the sentence back');
    nothing.look(status());
    expect(nothing.isTime, isFalse);
    pass(const Duration(minutes: 10));
    expect(nothing.isTime, isTrue);
  });

  test('only a radio that is connected and has answered waits', () {
    for (final other in [
      status(link: LinkState.connecting, name: null),
      status(link: LinkState.connected, name: null),
      status(link: LinkState.off, name: null),
      status(link: LinkState.off, name: null, fault: LinkFault.outOfRange),
      // A name left over from before the link went: the link decides.
      status(link: LinkState.off),
      status(link: LinkState.connecting),
    ]) {
      final one = NothingHeard(now: () => now)..look(other);
      pass(const Duration(hours: 1));
      expect(one.isTime, isFalse, reason: '$other');
      expect(one.untilTime, isNull, reason: '$other');
    }
  });

  test('a link that drops ends it, and the 10 minutes start when the radio is back', () {
    nothing.look(status());
    pass(const Duration(minutes: 9));
    nothing.look(status(link: LinkState.off, name: null, fault: LinkFault.outOfRange));
    pass(const Duration(minutes: 5));
    expect(nothing.isTime, isFalse);
    nothing.look(status());
    expect(nothing.untilTime, const Duration(minutes: 10));
    pass(const Duration(minutes: 9));
    expect(nothing.isTime, isFalse);
    pass(const Duration(minutes: 1));
    expect(nothing.isTime, isTrue);
  });

  test('a clock that was set back starts the wait from the new time, and does not hold it up', () {
    nothing.look(status());
    now = now.subtract(const Duration(hours: 2));
    expect(nothing.isTime, isFalse);
    nothing.look(status());
    expect(nothing.untilTime, const Duration(minutes: 10));
    pass(const Duration(minutes: 10));
    expect(nothing.isTime, isTrue);
  });
}
