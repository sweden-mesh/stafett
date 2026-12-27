import 'dart:async';

import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/own_radios.dart';
import 'package:stafett/src/link/ble_radio.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';
import 'package:stafett/src/ui/screens/repeater_advanced.dart';
import 'package:stafett/src/ui/stafett_shell.dart';
import 'package:stafett/src/ui/strings.dart';

import '../app/app_state_test.dart' show Radio;
import '../radio/support.dart';
import 'first_run_support.dart';
import 'my_radio_service_test.dart' show changed, kept, text;
import 'my_radio_test.dart' show openMyRadio, openRadio, words;
import 'repeater_advanced_test.dart' show openAdvanced;
import 'repeater_card_test.dart' show CardRig;
import 'repeater_controls_test.dart' show openControls, tapVisible;
import 'repeater_guidelines_test.dart' show openChecked;
import 'repeater_lou_test.dart' show openLou;
import 'support.dart';

const spare = KeptRadio(RadioKind.bluetooth, otherId, name: otherName);

/// A phone that cannot save which radios are the owner's while [full].
class FullPhone extends MemoryChatStore {
  bool full = false;

  /// Only the name of the owner's radio cannot be saved.
  bool noName = false;

  /// Only that a question was asked cannot be saved.
  bool noNotes = false;

  @override
  Future<void> putSetting(String key, String? value) async =>
      full && key == KeptRadio.settingKey || noName && key == 'radio.own-name' || noNotes && key.startsWith('name.asked')
          ? throw StateError('full') : await super.putSetting(key, value);
}

/// A radio whose connection takes until [ending] to end.
class SlowToEnd extends AnsweringDevice {
  SlowToEnd(super.calls, super.radio);

  Completer<void>? ending;

  @override
  Future<void> disconnect() async {
    await ending?.future;
    await super.disconnect();
  }
}

/// The screens with a second radio connected (NEWCOMER-APP-9q): what is done to one is done to that one.
void main() {
  setUpAll(loadFonts);

  /// The other radio on Bluetooth ([otherId]), with a key of its own.
  AnsweringDevice other(Rig rig) => (rig.ble.devices[otherId] ??=
      AnsweringDevice(rig.ble.calls, SetupRadio()..key = [0xB0, ...publicKey.skip(1)]..name = 'Spare')) as AnsweringDevice;

  /// The pairing over the app: for one more, or in the place of [instead].
  Future<void> openPairing(WidgetTester tester, Rig rig, {OwnRadio? instead}) async {
    tester.state<NavigatorState>(find.descendant(of: find.byType(StafettShell), matching: find.byType(Navigator)).first).push(
      MaterialPageRoute<void>(builder: (_) => FirstRunScreen(app: rig.app, own: rig.own, firstRun: rig.firstRun, instead: instead)),
    ).ignore();
    await closed(tester);
  }

  /// The app with the remembered radio connected, and the pairing opened over it.
  Future<Rig> setUpOneMore(WidgetTester tester, {bool advert = false, void Function(Rig)? before}) async {
    final rig = await openRig(tester, kept: kept, advert: advert);
    before?.call(rig);
    await showShell(tester, rig);
    await openPairing(tester, rig);
    return rig;
  }

  /// The other radio is one of the owner's too, and connected.
  Future<void> oneMoreOnBluetooth(WidgetTester tester, Rig rig) async {
    await tester.runAsync(() async {
      final place = await rig.own.begin(spare);
      await rig.app.connect(radio: place.parts);
      await rig.own.keep(place);
    });
    await settle(tester);
  }

  /// "Settings", and its page "Radio".
  Future<void> openRadioPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 2600);
    await tester.pump();
    await tester.tap(find.byKey(const Key('status-line')));
    await closed(tester);
    await openRadio(tester);
  }

  /// "Search for radios" in "Settings", with the radio away, as the shell opens it.
  Future<void> openPairingFromShell(WidgetTester tester, Rig rig) async {
    await tester.runAsync(() async {
      rig.box.connectError = const BleFailure(BleFailureKind.link, code: 8);
      rig.box.drop(8);
      await pumpEventQueue();
    });
    await settle(tester);
    await searchFromStatus(tester);
    rig.box.connectError = null;
  }

  group('setting up one more', () {
    testWidgets('its name, its settings and its advert go to it, and nothing to the one in use', (tester) async {
      final rig = await setUpOneMore(tester, advert: true, before: (rig) {
        final radio = other(rig).radio;
        radio
          ..name = radio.factoryName
          ..frequencyKhz = 910525
          ..spreadingFactor = 7;
      });
      final before = rig.box.frames.length;
      seeTwo(rig);
      await settle(tester);
      expect(find.text(boxName), findsNothing, reason: 'it is the owner\'s already');
      await tester.tap(find.text(otherName));
      await settle(tester);
      expect(find.text('What should people call you?'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('name')), 'Reserv');
      await tester.pump();
      await press(tester, 'Continue');
      expect(find.text('Your radio is set for another area'), findsOneWidget);
      await press(tester, 'Set it for Sweden');
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      final radio = other(rig).radio;
      expect((radio.name, radio.frequencyKhz, radio.spreadingFactor), ('Reserv', 869618, 8));
      expect(other(rig).frames.where((f) => f[0] == cmdSelfAdvert), hasLength(1));
      expect((rig.radio.name, rig.radio.frequencyKhz), ('Ida Lund', 869618));
      expect({for (final f in rig.box.frames.skip(before)) f[0]}.intersection({cmdSetName, cmdSetRadio, cmdSelfAdvert}), isEmpty);
      expect(rig.own.inUse.kept, kept);
      expect(await rig.store.loadKeptRadios(), [kept, spare]);
      expect((rig.box.connected, rig.app.status.radiosHere), (true, 2));
    });

    testWidgets('one that does not answer: the fault, and the one in use is untouched', (tester) async {
      final rig = await setUpOneMore(tester, before: (rig) => other(rig).radio.rest.silent = true);
      seeTwo(rig);
      await settle(tester);
      await tester.tap(find.text(otherName));
      await settle(tester);
      expect(rig.own.all, hasLength(2));
      await tester.runAsync(() async => rig.timers.elapse(const Duration(seconds: 60)));
      await settle(tester);
      // The start's own limit runs on the real clock.
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 6)));
      await settle(tester);
      expect(find.text(strings.faultSilentTitle), findsOneWidget);
      expect((rig.own.all.length, rig.app.status.isStarted, rig.box.connected), (1, true, true));
      expect(await rig.store.loadKeptRadios(), [kept]);
    });

    testWidgets('a cable whose radio is the owner\'s already is not in the list', (tester) async {
      final rig = await setUpOneMore(tester, before: (rig) => rig.usbPorts = [usbPort]);
      final cable = find.byKey(const Key('usb-$usbPort'));
      expect(cable, findsOneWidget);
      await tester.tap(cable);
      await closed(tester);
      expect((await rig.store.loadKeptRadios()).map((radio) => radio.kind), [RadioKind.bluetooth, RadioKind.usb]);
      await tester.tap(find.byKey(const Key('status-line')));
      await closed(tester);
      await tester.pageBack();
      await closed(tester);
      await openPairing(tester, rig);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      expect(cable, findsNothing);
    });

    testWidgets('in the place of one, that one is in the list and the other is not', (tester) async {
      final rig = await openRig(tester, kept: kept);
      other(rig);
      await showShell(tester, rig);
      await tester.runAsync(() async {
        final place = await rig.own.begin(spare);
        await rig.app.connect(radio: place.parts);
        await rig.own.keep(place);
      });
      await openPairing(tester, rig, instead: rig.own.inUse);
      seeTwo(rig);
      await settle(tester);
      expect((find.text(boxName).evaluate().length, find.text(otherName).evaluate().length), (1, 0));
    });
  });

  testWidgets('"Use another radio" lets go of the one in use; the other stays connected and sends', (tester) async {
    final rig = await openRig(tester, kept: kept);
    other(rig);
    await openMyRadio(tester, rig);
    await tester.runAsync(() async {
      final place = await rig.own.begin(spare);
      await rig.app.connect(radio: place.parts);
      await rig.own.keep(place);
    });
    await settle(tester);
    await openRadio(tester);
    await press(tester, 'Use another radio');
    await press(tester, 'Forget this radio');
    await closed(tester);
    expect(find.byType(FirstRunScreen), findsOneWidget);
    expect((rig.box.connected, other(rig).connected), (false, true));
    expect((rig.own.all.single.kept, rig.app.status.isStarted, rig.app.status.radioName), (spare, true, 'Spare'));
    expect(await rig.store.loadKeptRadios(), [spare]);
  });

  testWidgets('"Search" and "Use another radio" are about the radio "Settings" speaks of, not the one in use last', (tester) async {
    final rig = await openRig(tester, kept: kept);
    other(rig);
    await showShell(tester, rig);
    await oneMoreOnBluetooth(tester, rig);
    await tester.runAsync(() async {
      rig.box.connectError = const BleFailure(BleFailureKind.pairing);
      rig.box.drop(8);
      await pumpEventQueue();
    });
    await settle(tester);
    expect(rig.own.inUse.kept, spare);
    await tester.runAsync(() async {
      other(rig).connectError = const BleFailure(BleFailureKind.link, code: 8);
      other(rig).drop(8);
      await pumpEventQueue();
      rig.timers.elapse(const Duration(seconds: 1));
      await pumpEventQueue();
    });
    await settle(tester);
    expect((rig.own.inUse.kept, rig.own.shown.kept), (spare, kept), reason: 'the first waits for the person');
    await tester.tap(find.byKey(const Key('status-line')));
    await closed(tester);
    expect(words(tester, 'radio-name'), boxName, reason: 'the name is that of the radio the page speaks of');
    await tester.pageBack();
    await closed(tester);
    await searchFromStatus(tester);
    seeTwo(rig);
    await settle(tester);
    expect((find.text(boxName).evaluate().length, find.text(otherName).evaluate().length), (1, 0));
    await tester.pageBack();
    await closed(tester);
    await openRadioPage(tester);
    await press(tester, 'Use another radio');
    await press(tester, 'Forget this radio');
    await closed(tester);
    expect(await rig.store.loadKeptRadios(), [spare]);
  });

  testWidgets('"Use another radio" on a full phone: the radio is kept, is tried again, and the button works', (tester) async {
    final store = FullPhone();
    final rig = (await tester.runAsync(() => Rig.open(kept: kept, store: store)))!;
    rig.box.connectError = const BleFailure(BleFailureKind.link, code: 8);
    await showShell(tester, rig);
    await openRadioPage(tester);
    store.full = true;
    await press(tester, 'Use another radio');
    final errors = <Object>[];
    await runZonedGuarded(() async => press(tester, 'Forget this radio'), (error, _) => errors.add(error));
    expect(errors, [isStateError]);
    expect(rig.own.all.single.kept, kept);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Forget this radio')).enabled, isTrue);
    rig.box.connectError = null;
    await tester.runAsync(() async {
      rig.timers.elapse(const Duration(seconds: 31));
      await pumpEventQueue();
    });
    await settle(tester);
    expect(rig.app.status.link, LinkState.connected);
  });

  testWidgets('"Forget this radio" is about the radio the question named, also when another one goes meanwhile', (tester) async {
    final rig = await openRig(tester, kept: kept);
    other(rig);
    await showShell(tester, rig);
    await oneMoreOnBluetooth(tester, rig);
    await openRadioPage(tester);
    await press(tester, 'Use another radio');
    final question = find.text('Use another radio instead of ${rig.app.status.radioName}');
    expect(question, findsOneWidget);
    await tester.runAsync(() async {
      rig.box.connectError = const BleFailure(BleFailureKind.pairing);
      rig.box.drop(8);
      await pumpEventQueue();
    });
    await settle(tester);
    expect(rig.own.shown.kept, spare, reason: 'the page speaks of the other one now');
    expect(question, findsOneWidget);
    await press(tester, 'Forget this radio');
    await closed(tester);
    expect(await rig.store.loadKeptRadios(), [spare]);
    expect(await rig.store.loadOwnName(), 'Spare');
  });

  testWidgets('"Use another radio" opens the pairing also when the name cannot be written', (tester) async {
    final store = FullPhone();
    final rig = (await tester.runAsync(() => Rig.open(kept: kept, store: store)))!;
    await showShell(tester, rig);
    await openRadioPage(tester);
    store.noName = true;
    await press(tester, 'Use another radio');
    expect(find.textContaining('instead of'), findsNothing);
    await press(tester, 'Forget this radio');
    await closed(tester);
    expect(find.byType(FirstRunScreen), findsOneWidget);
    expect(rig.own.hasRadio, isFalse);
  });

  testWidgets('"Forget this radio" lets go of none that took the place of the one the question named', (tester) async {
    final rig = await openRig(tester, kept: kept);
    other(rig);
    await showShell(tester, rig);
    await openRadioPage(tester);
    await press(tester, 'Use another radio');
    await tester.runAsync(() async {
      final place = await rig.own.begin(spare, instead: rig.own.inUse);
      await rig.app.connect(radio: place.parts);
      await rig.own.keep(place);
    });
    await settle(tester);
    await press(tester, 'Forget this radio');
    await closed(tester);
    expect(await rig.store.loadKeptRadios(), [spare]);
    expect(find.text('Forget this radio'), findsNothing, reason: 'it is asked anew');
  });

  testWidgets('"Forget this radio" and then back to the chats, before it is let go of: the chats stay under the pairing', (tester) async {
    final rig = await openRig(tester, kept: kept);
    await showShell(tester, rig);
    await openRadioPage(tester);
    await press(tester, 'Use another radio');
    final navigator = tester.state<NavigatorState>(find.descendant(of: find.byType(StafettShell), matching: find.byType(Navigator)).first);
    await tester.tap(find.text('Forget this radio'));
    navigator.popUntil((route) => route.isFirst);
    await closed(tester);
    expect(find.byType(FirstRunScreen), findsOneWidget);
    navigator.pop();
    await closed(tester);
    expect(find.text('Connect your radio').hitTestable(), findsWidgets);
  });

  for (final (button, gives) in [('Continue', 'Reserv'), ('Skip for now', null)]) {
    testWidgets('a setup on a full phone goes on after the name, with "$button"', (tester) async {
      final store = FullPhone()..noNotes = true;
      final rig = (await tester.runAsync(() => Rig.open(kept: kept, store: store)))!;
      final radio = other(rig).radio;
      radio.name = radio.factoryName;
      await showShell(tester, rig);
      await openPairing(tester, rig);
      seeTwo(rig);
      await settle(tester);
      await tester.tap(find.text(otherName));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('name')), 'Reserv');
      await tester.pump();
      await press(tester, button);
      await closed(tester);
      expect(find.byType(FirstRunScreen), findsNothing);
      expect(radio.name, gives ?? radio.factoryName);
    });
  }

  testWidgets('a pairing opened from the chats while the old radio is still let go of stays', (tester) async {
    final rig = await openRig(tester, kept: spare);
    final slow = SlowToEnd(rig.ble.calls, SetupRadio());
    rig.ble.devices[otherId] = slow;
    await showShell(tester, rig);
    await openRadioPage(tester);
    await press(tester, 'Use another radio');
    slow.ending = Completer<void>();
    await press(tester, 'Forget this radio');
    final navigator = tester.state<NavigatorState>(find.descendant(of: find.byType(StafettShell), matching: find.byType(Navigator)).first);
    navigator.popUntil((route) => route.isFirst);
    await closed(tester);
    expect(find.byType(FirstRunScreen), findsNothing);
    await tester.tap(find.text('Connect your radio').hitTestable().first);
    await closed(tester);
    expect(find.byType(FirstRunScreen), findsOneWidget);
    slow.ending!.complete();
    await closed(tester);
    expect(find.byType(FirstRunScreen), findsOneWidget);
  });

  testWidgets('a pairing left in the middle of the change of radio: the one from before is tried again', (tester) async {
    final rig = await openRig(tester, kept: kept);
    await showShell(tester, rig);
    await openPairingFromShell(tester, rig);
    await tester.runAsync(() => rig.link.choose(null));
    await tester.pageBack();
    await closed(tester);
    await tester.runAsync(() async {
      final place = await rig.own.begin(spare, instead: rig.own.inUse);
      await rig.own.giveBack(place);
      rig.timers.elapse(const Duration(seconds: 31));
      await pumpEventQueue();
    });
    await settle(tester);
    expect((rig.own.inUse.kept, rig.app.status.link), (kept, LinkState.connected));
  });

  testWidgets('two taps on a radio in the list pick it once', (tester) async {
    final rig = await setUpOneMore(tester, before: other);
    final before = rig.ble.calls.length;
    seeTwo(rig);
    await settle(tester);
    await tester.tap(find.text(otherName));
    await tester.tap(find.text(otherName), warnIfMissed: false);
    await settle(tester);
    expect((rig.own.all.length, rig.ble.calls.skip(before).where((call) => call == 'connect').length), (2, 1));
  });

  /// The radio in use goes while its answer is awaited, and another takes over at once: the page says that the
  /// radio was out of reach, not that the repeater did not answer.
  group('a change of radio while a repeater is asked:', () {
    const out = 'The radio is out of reach. Try again when it is connected.';

    /// A second radio, connected, and the repeater silent from now on.
    Future<void> oneMore(WidgetTester tester, CardRig card) async {
      final radio = Radio();
      final link = ScriptedLink()..onSend = (f) => f[0] == cmdAppStart ? [selfInfoFrame()..[4] = 0xB0] : radio.answer(f);
      await tester.runAsync(() async {
        await card.rig.app.addRadio(link);
        await link.open();
        await pumpEventQueue();
      });
      await settle(tester);
      expect(card.rig.app.status.radiosHere, 2);
      card.far.silent = true;
    }

    Future<void> change(WidgetTester tester, CardRig card) async {
      final first = card.rig.app.radioInUse;
      card.rig.box.drop(8);
      await changed(tester);
      expect(identical(card.rig.app.radioInUse, first), isFalse);
      expect(card.rig.app.status.link, LinkState.connected);
    }

    testWidgets('the status', (tester) async {
      final card = await openControls(tester);
      await oneMore(tester, card);
      await tapVisible(tester, find.byKey(const Key('status-refresh')));
      await change(tester, card);
      expect(text(tester, 'status-no-answer'), out);
    });

    testWidgets('the neighbours', (tester) async {
      final card = await openControls(tester);
      await tapVisible(tester, find.byKey(const Key('neighbours')));
      await oneMore(tester, card);
      await tapVisible(tester, find.byKey(const Key('neighbours-refresh')));
      await change(tester, card);
      expect(text(tester, 'neighbours-no-answer'), out);
    });

    testWidgets('a setting', (tester) async {
      final card = await openControls(tester);
      await oneMore(tester, card);
      await tapVisible(tester, find.byKey(const Key('ctl-advert')));
      await tester.tap(find.text('Every 23 h').last);
      await changed(tester);
      await change(tester, card);
      expect(find.text(out), findsOneWidget);
    });

    testWidgets('the password', (tester) async {
      final card = await openControls(tester);
      await oneMore(tester, card);
      await tapVisible(tester, find.byKey(const Key('ctl-password')));
      await tester.enterText(find.byKey(const Key('password-new')), 'nytt lösen');
      await tester.enterText(find.byKey(const Key('password-again')), 'nytt lösen');
      await tester.pump();
      await tester.tap(find.byKey(const Key('password-change')));
      await changed(tester);
      await change(tester, card);
      expect(find.text(out), findsOneWidget);
    });

    testWidgets('an advanced setting', (tester) async {
      final card = await openAdvanced(tester);
      await oneMore(tester, card);
      await tester.ensureVisible(find.byKey(const Key('adv-flood.max.unscoped')));
      await tester.enterText(find.byKey(const Key('adv-flood.max.unscoped')), '12');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await changed(tester);
      await change(tester, card);
      expect(find.text(out), findsOneWidget);
    });

    testWidgets('the command line', (tester) async {
      final card = await openAdvanced(tester);
      await oneMore(tester, card);
      await tapVisible(tester, find.byKey(const Key('adv-command-line')));
      expect(find.byType(CommandLineScreen), findsOneWidget);
      await tester.enterText(find.byKey(const Key('cli-line')), 'ver');
      await tester.pump();
      await tapVisible(tester, find.byKey(const Key('cli-send')));
      await change(tester, card);
      expect(find.text(out), findsOneWidget);
    });

    testWidgets('a lou setting', (tester) async {
      final card = await openLou(tester);
      await oneMore(tester, card);
      await tapVisible(tester, find.byKey(const Key('lou-autoreply')));
      await change(tester, card);
      expect(find.text(out), findsOneWidget);
    });

    testWidgets('a fix after the national guidelines', (tester) async {
      final card = await openChecked(tester);
      await oneMore(tester, card);
      await tapVisible(tester, find.byKey(const Key('gl-default_region-fix')));
      await tester.tap(find.byKey(const Key('gl-send-it')));
      await changed(tester);
      await change(tester, card);
      expect(find.text(out), findsOneWidget);
    });
  });
}
