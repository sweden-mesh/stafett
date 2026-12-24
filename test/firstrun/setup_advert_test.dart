import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/setup_advert.dart';
import 'package:stafett/src/firstrun/start_connect.dart';
import 'package:stafett/src/link/ble_link.dart';
import 'package:stafett/src/link/chosen_link.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show setScope;
import 'support.dart';

/// The app on a scripted link to [radio], started. No radio is behind it.
class Setup {
  Setup(this.link, this.radio, this.timers, this.app);

  final ScriptedLink link;
  final SetupRadio radio;
  final FakeTimers timers;
  final AppState app;

  static Future<Setup> open({String? country = 'SE', SetupRadio? radio, bool connect = true, MemoryChatStore? store}) async {
    final timers = FakeTimers();
    radio ??= SetupRadio();
    final link = ScriptedLink()..onSend = radio.answer;
    final app = await AppState.open(
      link,
      store ?? MemoryChatStore(),
      now: () => phoneTime.add(timers.time),
      newTimer: timers.call,
      countryCode: country,
    );
    final setup = Setup(link, radio, timers, app);
    if (connect) {
      expect(await app.connect(), isTrue);
      await setup.settle();
    }
    return setup;
  }

  Future<void> settle() async {
    await pumpEventQueue();
    await app.settled;
    await pumpEventQueue();
  }

  /// The scope and advert commands the app sent, oldest first.
  List<Uint8List> get onAir => link.sent.where((f) => f[0] == cmdSetScope || f[0] == cmdSelfAdvert).toList();

  int get adverts => link.sent.where((f) => f[0] == cmdSelfAdvert).length;
}

const on = SetupAdvert(enabled: true);

void main() {
  group('the setup advert', () {
    test('is not sent while the switch is off, and nothing is remembered', () async {
      final s = await Setup.open();
      expect(await const SetupAdvert(enabled: false).send(s.app, countryCode: 'SE'), AdvertOutcome.switchedOff);
      await s.settle();
      expect(s.adverts, 0);
      expect(await s.app.store.advertSent(s.radio.key), isFalse);
    });

    test('is one flood advert, sent while the radio holds the country\'s scope', () async {
      final s = await Setup.open();
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.sent);
      await s.settle();
      expect(s.onAir, [
        setScope('se'),
        [cmdSelfAdvert, 1],
      ], reason: 'the radio is asked right before, and holds it already; command 7 with 1 is a flood');
      final asked = s.link.sent.lastIndexWhere((f) => f[0] == cmdGetScope), sent = s.link.sent.indexWhere((f) => f[0] == cmdSelfAdvert);
      expect(asked, sent - 1);
      expect(await s.app.store.advertSent(s.radio.key), isTrue);
    });

    test('takes a country\'s scope from the presets file: Norway\'s goes out with no', () async {
      expect(SetupAdvert.scopeFor('NO'), 'no');
      final s = await Setup.open(country: 'NO');
      expect(await on.send(s.app, countryCode: 'NO'), AdvertOutcome.sent);
      await s.settle();
      expect(s.onAir.last, [cmdSelfAdvert, 1]);
      expect(s.onAir.where((f) => f[0] == cmdSetScope).last, setScope('no'));
    });

    test('goes out with no scope where the country table has none', () async {
      for (final country in [null, 'US', 'DE']) {
        final s = await Setup.open(country: country, radio: SetupRadio()..scope = 'old');
        expect(SetupAdvert.scopeFor(country), isNull);
        expect(await on.send(s.app, countryCode: country), AdvertOutcome.sent);
        await s.settle();
        expect(s.onAir, [
          [cmdSetScope],
          [cmdSelfAdvert, 1],
        ], reason: 'the scope the radio came with is cleared at the start');
        expect(s.radio.scope, isNull);
      }
    });

    test('takes the country\'s scope, not the one in use, and gives the radio that one back', () async {
      final s = await Setup.open();
      s.app.scope.chooseScope('se-jkp');
      await s.settle();
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.sent);
      await s.settle();
      expect(s.onAir, [
        setScope('se'),
        setScope('se-jkp'),
        setScope('se'),
        [cmdSelfAdvert, 1],
        setScope('se-jkp'),
      ]);
      expect(s.radio.scope, 'se-jkp');
    });

    test('with the owner sending unscoped, the advert still carries the country\'s scope', () async {
      final s = await Setup.open();
      s.app.scope.chooseNoScope();
      await s.settle();
      await on.send(s.app, countryCode: 'SE');
      await s.settle();
      expect(s.onAir.sublist(2), [
        setScope('se'),
        [cmdSelfAdvert, 1],
        [cmdSetScope],
      ]);
    });

    test('is sent once per radio', () async {
      final s = await Setup.open();
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.sent);
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.sentBefore);
      await s.settle();
      expect(s.adverts, 1);
    });

    test('another radio on the same phone gets its own', () async {
      final store = MemoryChatStore();
      await store.markAdvertSent(key(1));
      final s = await Setup.open();
      await s.app.store.markAdvertSent(key(1));
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.sent);
      expect(s.adverts, 1);
    });

    test('is not sent when the radio does not take the scope, and may be tried again', () async {
      final s = await Setup.open(country: 'SE', radio: SetupRadio()..refuseScope = true);
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.failed);
      await s.settle();
      expect(s.adverts, 0);
      expect(await s.app.store.advertSent(s.radio.key), isFalse);
      s.radio.refuseScope = false;
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.sent);
      expect(s.adverts, 1);
    });

    test('a radio that refuses the advert is not remembered as done', () async {
      final s = await Setup.open(radio: SetupRadio()..refuseAdvert = true);
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.failed);
      expect(await s.app.store.advertSent(s.radio.key), isFalse);
      s.radio.refuseAdvert = false;
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.sent);
      expect(s.adverts, 2);
    });

    test('nothing is sent to a radio that is not started', () async {
      final s = await Setup.open(connect: false);
      expect(await on.send(s.app, countryCode: 'SE'), AdvertOutcome.failed);
      expect(s.link.sent, isEmpty);
    });
  });

  group('the chosen link', () {
    test('with no radio it is off, has no fault, and cannot be opened or sent on', () async {
      final link = ChosenLink();
      expect(link.hasRadio, isFalse);
      expect(link.state, LinkState.off);
      expect(link.fault, isNull);
      await expectLater(link.open(), throwsA(isA<LinkException>()));
      await expectLater(link.send(Uint8List(1)), throwsA(isA<LinkException>()));
      await link.close();
    });

    test('is the chosen radio\'s link: state, fault, frames both ways', () async {
      final link = ChosenLink();
      final inner = ScriptedLink();
      final states = <LinkState>[];
      final frames = <List<int>>[];
      link.states.listen(states.add);
      link.frames.listen(frames.add);
      await link.choose(inner);
      expect(link.hasRadio, isTrue);
      expect(link.chosen, same(inner));
      await link.open();
      expect(link.state, LinkState.connected);
      await link.send(Uint8List.fromList([22, 3]));
      expect(inner.sent, [
        [22, 3],
      ]);
      inner.fromRadio([13, 1]);
      inner.drop(LinkFault.outOfRange);
      await pumpEventQueue();
      expect(frames, [
        [13, 1],
      ]);
      expect(states, [LinkState.connecting, LinkState.connected, LinkState.off]);
      expect(link.fault, LinkFault.outOfRange);
    });

    test('choosing another radio closes the first and says "off" once', () async {
      final link = ChosenLink();
      final first = ScriptedLink();
      final second = ScriptedLink();
      await link.choose(first);
      await link.open();
      final states = <LinkState>[];
      link.states.listen(states.add);
      await link.choose(second);
      expect(first.state, LinkState.off);
      expect(link.state, LinkState.off);
      expect(link.chosen, same(second));
      first.fromRadio([13]);
      await pumpEventQueue();
      expect(states, [LinkState.off]);
      await link.close();
      await link.choose(null);
      expect(link.hasRadio, isFalse);
    });

    test('a radio whose link is already up says so when it is chosen', () async {
      final link = ChosenLink();
      final inner = ScriptedLink();
      await inner.open();
      final states = <LinkState>[];
      link.states.listen(states.add);
      await link.choose(inner);
      expect(states, [LinkState.connected]);
    });
  });

  group('connecting at the start', () {
    Future<(Setup, StartConnect)> away(LinkFault fault) async {
      final s = await Setup.open(connect: false);
      s.link.refuseOpen = fault;
      return (s, StartConnect(s.app, timer: s.timers.call));
    }

    test('a radio that is away is tried again after 1, 2, 5, 10, 30 and 30 seconds', () async {
      final (s, starter) = await away(LinkFault.outOfRange);
      var opens = 0;
      s.link.states.listen((state) => opens += state == LinkState.connecting ? 1 : 0);
      starter.start();
      await pumpEventQueue();
      expect(opens, 1);
      expect(starter.trying, isTrue);
      expect(StartConnect(s.app).delays, BleLink.reconnectDelays);
      var tries = 1;
      for (final wait in [1, 2, 5, 10, 30, 30]) {
        s.timers.elapse(Duration(seconds: wait) - const Duration(milliseconds: 1));
        await pumpEventQueue();
        expect(opens, tries, reason: 'not before $wait s');
        s.timers.elapse(const Duration(milliseconds: 1));
        await pumpEventQueue();
        expect(opens, ++tries, reason: 'after $wait s');
      }
    });

    test('the tries end when the radio answers', () async {
      final (s, starter) = await away(LinkFault.radioGone);
      starter.start();
      await pumpEventQueue();
      s.link.refuseOpen = null;
      s.timers.elapse(const Duration(seconds: 1));
      await s.settle();
      expect(s.app.status.isStarted, isTrue);
      expect(starter.trying, isFalse);
    });

    test('a fault the person has to act on ends the tries', () async {
      for (final fault in [LinkFault.bluetoothOff, LinkFault.permissionMissing, LinkFault.staleBond, LinkFault.pairingRefused]) {
        final (s, starter) = await away(fault);
        starter.start();
        await pumpEventQueue();
        expect(starter.trying, isFalse, reason: fault.name);
        s.timers.elapse(const Duration(minutes: 5));
        expect(s.timers.pending, lessThanOrEqualTo(1), reason: 'only the scope\'s own tick waits');
      }
    });

    test('any other fault is tried again', () async {
      final (s, starter) = await away(LinkFault.other);
      starter.start();
      await pumpEventQueue();
      expect(starter.trying, isTrue);
      starter.stop();
    });

    test('stop ends them at once, and a second start while trying changes nothing', () async {
      final (s, starter) = await away(LinkFault.outOfRange);
      var opens = 0;
      s.link.states.listen((state) => opens += state == LinkState.connecting ? 1 : 0);
      starter.start();
      starter.start();
      await pumpEventQueue();
      expect(opens, 1);
      starter.stop();
      expect(starter.trying, isFalse);
      s.timers.elapse(const Duration(minutes: 5));
      await pumpEventQueue();
      expect(opens, 1);
      starter.start();
      await pumpEventQueue();
      expect(opens, 2, reason: 'and it can be started again');
      starter.stop();
    });
  });
}
