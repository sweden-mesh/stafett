import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/firstrun/start_connect.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';

import '../radio/support.dart';
import 'app_state_test.dart' show Radio, bench;

/// How one of the owner's two radios is.
enum Is {
  here(null),
  away(LinkFault.outOfRange),
  noPermission(LinkFault.permissionMissing),
  pinRefused(LinkFault.pairingRefused),
  bluetoothOff(LinkFault.bluetoothOff),
  closed(null),
  cableOut(LinkFault.radioGone);

  const Is(this.fault);
  final LinkFault? fault;

  /// Tried until it is there.
  bool get isAway => this == away || this == cableOut;
  bool get needsPerson => fault?.needsPerson ?? false;
}

/// Counts how often the app opens it.
class CountedLink extends ScriptedLink {
  late Is how;
  int opened = 0;

  /// A Bluetooth link tries by itself after a drop, a cable's does not.
  @override
  bool get reconnectsItself => how != Is.cableOut;

  @override
  Future<void> open() async {
    if (state != LinkState.off) return;
    opened++;
    await super.open();
  }
}

/// How often a radio is opened: at once, and in the first minute.
typedef Tries = (int, int);
const Tries none = (0, 0), once = (1, 1);

/// At once, and then after 1, 2, 5, 10 and 30 s.
const Tries fromNow = (1, 6);

/// Only those of the tries that were left: the ones that were on their way already go on.
const Tries going = (0, 2);

/// Two radios, each of them in every state it can be in (NEWCOMER-APP-106): which are opened, and how often. A radio
/// that refused its PIN or has no permission is opened only when the person asks: the phone would ask them again.
void main() {
  /// For every pair: what [act] leads to, after [before], is what [first] and [other] say.
  Future<void> everyPair({
    required bool dropped,
    void Function(StartConnect starter, AppState app)? before,
    required void Function(StartConnect starter, AppState app) act,
    required Tries Function(Is first) first,
    required Tries Function(Is other, Is first) other,
  }) async {
    for (final one in Is.values) {
      for (final two in Is.values) {
        final links = [CountedLink()..how = one, CountedLink()..how = two], radio = Radio();
        final b = await bench(link: links[0], connect: false);
        links[1].onSend = (f) => f[0] == cmdAppStart ? [selfInfoFrame(name: 'Reserv')..[4] = 0xB0] : radio.answer(f);
        // As the app does at its start with those it remembers.
        await b.app.addRadio(links[1], waits: true);
        final starter = StartConnect(b.app, timer: b.timers.call);
        void refuse() {
          for (final link in links) {
            link.refuseOpen = link.how.fault;
          }
        }

        /// Each wait of the schedule, a minute in all.
        Future<void> minute() async {
          for (final wait in [1, 2, 5, 10, 30, 12]) {
            await b.pass(Duration(seconds: wait));
          }
        }

        if (dropped) {
          starter.start();
          await b.settle();
          expect([for (final link in links) link.state], everyElement(LinkState.connected));
          refuse();
          for (final link in links) {
            link.opened = 0;
            if (link.how.fault case final fault?) link.drop(fault);
            if (link.how == Is.closed) await link.close();
          }
          await b.settle();
        } else {
          refuse();
        }
        if (before != null) {
          before(starter, b.app);
          await b.settle();
          await minute();
        }
        if (before != null || !dropped) {
          for (final link in links) {
            link.opened = 0;
          }
        }
        act(starter, b.app);
        await b.settle();
        final now = [for (final link in links) link.opened];
        await minute();
        expect(
          ((now[0], links[0].opened), (now[1], links[1].opened)),
          (first(one), other(two, one)),
          reason: 'the first ${one.name}, the other ${two.name}',
        );
        starter.stop();
        await b.app.dispose();
      }
    }
  }

  void start(StartConnect starter, AppState _) => starter.start();

  test('the app starts: all are tried, and those that are away until they are there', () async {
    await everyPair(
      dropped: false,
      act: start,
      first: (it) => it.isAway ? fromNow : once,
      other: (it, _) => it.isAway ? fromNow : once,
    );
  });

  test('"Connect" after that: one that waited for the person is tried once, also the other when the first waited', () async {
    await everyPair(
      dropped: false,
      before: start,
      act: start,
      first: (it) => it.isAway ? going : (it.needsPerson ? once : none),
      other: (it, first) => it.isAway ? going : (it.needsPerson && first.needsPerson ? once : none),
    );
  });

  test('a setup is over: only what was away is tried, and what had no permission', () async {
    await everyPair(
      dropped: false,
      before: (starter, app) {
        start(starter, app);
        // The setup takes over.
        Timer.run(starter.stop);
      },
      act: (starter, _) => starter.afterSetup(several: true),
      first: (it) => it.isAway ? fromNow : (it == Is.noPermission ? once : none),
      other: (it, _) => it.isAway ? going : (it == Is.noPermission ? once : none),
    );
  });

  test('the only radio there was when the setup began: the end of it asks for that one again', () async {
    final link = CountedLink()
      ..how = Is.pinRefused
      ..refuseOpen = LinkFault.pairingRefused;
    final b = await bench(link: link, connect: false);
    final starter = StartConnect(b.app, timer: b.timers.call)..start();
    await b.settle();
    starter
      ..stop()
      ..afterSetup(several: false);
    await b.settle();
    expect(link.opened, 2);
    starter.stop();
  });

  test('no setup opens anything while the owner has disconnected', () async {
    final link = CountedLink()..how = Is.here;
    final b = await bench(link: link);
    await b.app.disconnect();
    link.opened = 0;
    final starter = StartConnect(b.app, timer: b.timers.call)..afterSetup(several: true);
    await b.settle();
    expect((link.opened, starter.trying), (0, false));
    starter.stop();
  });

  test('they go off by themselves: a cable is tried from here, a Bluetooth link tries by itself', () async {
    await everyPair(
      dropped: true,
      act: (_, _) {},
      first: (it) => it == Is.cableOut ? fromNow : none,
      // The other one's cable is `OwnRadios`' to ask for, see its test.
      other: (it, _) => none,
    );
  });

  test('"Connect" for one of them, in its row: that one is tried, and only that', () async {
    await everyPair(
      dropped: true,
      before: (_, _) {},
      act: (_, app) => app.reconnect(app.radios.last),
      first: (it) => it == Is.cableOut ? going : none,
      other: (it, _) => switch (it) {
        Is.here => none,
        Is.away || Is.cableOut => fromNow,
        _ => once,
      },
    );
  });
}
