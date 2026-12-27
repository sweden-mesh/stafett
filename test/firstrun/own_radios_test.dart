import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/connector/meshcore_protocol.dart' show pushCodeNewAdvert;
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/own_radios.dart';
import 'package:stafett/src/firstrun/start_connect.dart';
import 'package:stafett/src/link/chosen_link.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/radio/radio_session.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../app/app_state_test.dart' show Radio, pratId, cmdAddUpdateContact;
import '../radio/support.dart';

const pocket = KeptRadio(RadioKind.bluetooth, 'AA:01', name: 'Fickan');
const box = KeptRadio(RadioKind.bluetooth, 'AA:02', name: 'Lådan');
const cable = KeptRadio(RadioKind.usb, 'usb-1', name: 'Kabeln');

/// A radio that says it has a public key beginning with [first] and knows [people] (seed and name).
class Device {
  Device(this.first, Map<int, String> people, {ScriptedLink? link}) : link = link ?? ScriptedLink() {
    radio.contacts = [for (final MapEntry(:key, :value) in people.entries) contactFrame(seed: key, name: value)];
    this.link.onSend = (f) => f[0] == cmdAppStart ? [selfInfoFrame()..[4] = first] : radio.answer(f);
  }

  int first;
  final Radio radio = Radio();
  final ScriptedLink link;
}

/// On a cable, and counts how often it is opened.
class CountedCable extends ScriptedLink {
  int opened = 0;

  @override
  Future<void> open() {
    opened++;
    return super.open();
  }
}

/// A phone whose settings cannot be written while [full].
class FullSettings extends MemoryChatStore {
  bool full = false;

  /// Only the contacts cannot be written.
  bool noContacts = false;

  @override
  Future<void> keepContacts(String radio, {required List<KeptContact> put, required List<String> gone}) async {
    if (noContacts) throw StateError('full');
    await super.keepContacts(radio, put: put, gone: gone);
  }

  @override
  Future<void> putSetting(String key, String? value) async {
    if (full) throw StateError('full');
    await super.putSetting(key, value);
  }
}

/// Counts how often the saved keys are asked for.
class CountedSettings extends MemoryChatStore {
  int asked = 0;

  @override
  Future<String?> setting(String key) {
    if (key == OwnRadios.keysSetting) asked++;
    return super.setting(key);
  }
}

/// A phone that takes its time to note a second one who was left behind.
class SlowNote extends MemoryChatStore {
  Completer<void>? adding;

  @override
  Future<void> putSetting(String key, String? value) async {
    if (key == AppState.leftBehindKey && (value?.contains(' ') ?? false)) await adding?.future;
    await super.putSetting(key, value);
  }
}

/// The app with the owner's radios as main.dart opens them, on scripted links.
class Phone {
  Phone(this.devices, this.store);

  final Map<String, Device> devices;
  final MemoryChatStore store;
  final FakeTimers timers = FakeTimers();
  late final AppState app;
  late final OwnRadios own;

  Link linkFor(KeptRadio radio) => devices[radio.id]!.link;

  static Future<Phone> open(Map<String, Device> devices, {MemoryChatStore? store, List<KeptRadio>? kept, bool connect = true}) async {
    final phone = Phone(devices, store ?? MemoryChatStore());
    if (kept != null) await phone.store.saveKeptRadios(kept);
    final link = ChosenLink();
    final first = await phone.store.loadKeptRadio();
    if (first != null) await link.choose(phone.linkFor(first));
    phone.app = await AppState.open(
      link,
      phone.store,
      now: () => phoneTime.add(phone.timers.time),
      elapsed: () => phone.timers.time,
      newTimer: phone.timers.call,
    );
    phone.own = await OwnRadios.open(phone.app, link, linkFor: phone.linkFor);
    if (connect && first != null) await phone.app.connect();
    await phone.settle();
    return phone;
  }

  Future<void> settle() async {
    await pumpEventQueue();
    await app.settled;
    await pumpEventQueue();
  }

  /// As the first run does it.
  Future<OwnRadio> add(KeptRadio radio, {OwnRadio? instead}) async {
    final place = await own.begin(radio, instead: instead);
    if (await app.connect(radio: place.parts)) await own.keep(place, radio);
    await settle();
    return place;
  }

  String get names => [for (final radio in own.all) radio.kept?.name ?? '-'].join(', ');
  Future<String> get remembered async => [for (final radio in await store.loadKeptRadios()) radio.name].join(', ');
  String get known => [for (final contact in app.known) contact.name].join(', ');

  /// Everyone some radio is kept to hold, whoever is in use.
  Future<String> get held async => [for (final contact in await store.keptContacts()) if (contact.radios.isNotEmpty) contact.name].join(', ');
  String states() => [for (final radio in own.all) radio.link.state.name].join(', ');
}

void main() {
  Map<String, Device> devices() => {
    pocket.id: Device(0xA0, {1: 'Ada'}),
    box.id: Device(0xB0, {9: 'Bo'}),
    cable.id: Device(0xC0, {2: 'Cia'}),
  };

  group('the app as it starts', () {
    test('without a radio has one empty place, and the first radio takes it', () async {
      final phone = await Phone.open(devices());
      expect((phone.own.all.length, phone.own.hasRadio, phone.names), (1, false, '-'));
      final place = await phone.add(pocket);
      expect((identical(place, phone.own.all.single), phone.own.hasRadio, await phone.remembered), (true, true, 'Fickan'));
      expect(phone.app.status.isStarted, isTrue);
    });

    test('has every remembered radio in the owner\'s order, and opens them all', () async {
      final phone = await Phone.open(devices(), kept: [box, pocket, cable]);
      expect((phone.names, phone.states()), ('Lådan, Fickan, Kabeln', 'connected, connected, connected'));
      expect(identical(phone.own.inUse, phone.own.all.first), isTrue);
    });

    test('opens none while the owner has disconnected, and then all with "Connect"', () async {
      final store = MemoryChatStore();
      await store.putSetting(AppState.heldKey, 'on');
      final phone = await Phone.open(devices(), store: store, kept: [box, pocket], connect: false);
      expect(phone.states(), 'off, off');
      await phone.app.connect();
      await phone.settle();
      expect(phone.states(), 'connected, connected');
    });
  });

  group('one more', () {
    test('comes last, is remembered when it has answered, and the first notices nothing', () async {
      final phone = await Phone.open(devices(), kept: [pocket]);
      final sent = phone.devices[pocket.id]!.link.sent.where((f) => f[0] == cmdAppStart).length;
      await phone.add(box);
      expect((phone.names, await phone.remembered, phone.states()), ('Fickan, Lådan', 'Fickan, Lådan', 'connected, connected'));
      expect(phone.devices[pocket.id]!.link.sent.where((f) => f[0] == cmdAppStart).length, sent);
      expect(phone.known, 'Ada, Bo');
    });

    test('that does not answer leaves everything as it was', () async {
      final phone = await Phone.open(devices(), kept: [pocket]);
      var said = 0;
      phone.own.choices.listen((_) => said++);
      final place = await phone.own.begin(box);
      expect((phone.own.holds(box), phone.own.holds(box, but: place), await phone.remembered), (true, false, 'Fickan'));
      await phone.own.giveBack(place, box);
      await phone.settle();
      expect((phone.names, phone.own.holds(box), phone.app.radios.length, phone.states()), ('Fickan', false, 1, 'connected'));
      expect(said, greaterThan(1));
      await phone.own.giveBack(place, box);
      await phone.own.keep(place, box);
      expect(await phone.remembered, 'Fickan', reason: 'it is over');
    });

    test('begun anew from another screen: what the first one learns ends nothing of the second', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      final instead = phone.own.all.last;
      // The same radio, chosen twice.
      final first = KeptRadio(cable.kind, cable.id, name: cable.name), second = KeptRadio(cable.kind, cable.id, name: cable.name);
      final place = await phone.own.begin(first, instead: instead);
      expect(await phone.own.begin(second, instead: instead), same(place));
      await phone.own.giveBack(place, first);
      expect(await phone.own.keep(place, first), isFalse);
      expect((phone.own.holds(cable), await phone.remembered), (true, 'Fickan, Lådan'));
      expect(await phone.own.keep(place, second), isTrue);
      expect(await phone.remembered, 'Fickan, Kabeln');
    });

    test('one more, while the same radio is tried in the place of another: that one is there again', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      final first = KeptRadio(cable.kind, cable.id, name: cable.name), second = KeptRadio(cable.kind, cable.id, name: cable.name);
      final old = await phone.own.begin(first, instead: phone.own.all.last);
      final more = await phone.own.begin(second);
      expect((identical(more, old), phone.own.all.length), (false, 3));
      expect((await phone.own.keep(old, first), await phone.own.keep(more, second)), (false, true));
      await phone.settle();
      expect((phone.names, phone.known), ('Fickan, Lådan, Kabeln', 'Ada, Bo'));
    });

    test('in the place of another, while the same radio is tried as one more: only one place has it', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      final first = KeptRadio(cable.kind, cable.id, name: cable.name), second = KeptRadio(cable.kind, cable.id, name: cable.name);
      final more = await phone.own.begin(first);
      final place = await phone.own.begin(second, instead: phone.own.all[1]);
      expect((phone.own.all.length, await phone.own.keep(more, first), await phone.own.keep(place, second)), (2, false, true));
      expect(phone.names, 'Fickan, Kabeln');
    });

    test('one that is remembered already is set up anew in its own place, whatever place was asked for', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      for (final instead in [null, phone.own.all.first]) {
        final again = KeptRadio(box.kind, box.id, name: box.name);
        final place = await phone.own.begin(again, instead: instead);
        expect(place, same(phone.own.all.last));
        expect(await phone.own.keep(place, again), isTrue);
        await phone.settle();
        expect((phone.names, phone.known, await phone.remembered), ('Fickan, Lådan', 'Ada, Bo', 'Fickan, Lådan'));
      }
    });

    test('the first of all that does not answer leaves the empty place', () async {
      final phone = await Phone.open(devices());
      final place = await phone.own.begin(box);
      await phone.own.giveBack(place, box);
      expect((phone.own.hasRadio, phone.own.all.length, await phone.remembered), (false, 1, ''));
    });
  });

  group('in the place of another', () {
    test('that one is not remembered any more, nor who only it knew; the rest stays', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      await phone.add(cable, instead: phone.own.all.first);
      expect((phone.names, await phone.remembered), ('Kabeln, Lådan', 'Kabeln, Lådan'));
      expect((await phone.held, phone.states()), ('Cia, Bo', 'connected, connected'));
      expect(phone.devices[pocket.id]!.link.state, LinkState.off);
      expect(await phone.store.setting(OwnRadios.keysSetting), isNot(contains(pocket.id)));
    });

    test('one that does not answer gives the place back, and the one before is connected again', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      final place = await phone.own.begin(cable, instead: phone.own.all.last);
      expect((phone.own.holds(cable), phone.own.holds(box)), (true, true));
      await phone.own.giveBack(place, cable);
      await phone.settle();
      expect((phone.names, phone.states(), await phone.remembered), ('Fickan, Lådan', 'connected, connected', 'Fickan, Lådan'));
      expect(await phone.held, 'Ada, Bo');
    });

    test('the same one again changes nothing', () async {
      final phone = await Phone.open(devices(), kept: [pocket]);
      await phone.add(pocket, instead: phone.own.all.single);
      expect((phone.names, await phone.held, phone.states()), ('Fickan', 'Ada', 'connected'));
    });

    test('a radio that is let go of meanwhile is one more instead', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      final gone = phone.own.all.last;
      await phone.own.letGo(gone);
      await phone.add(cable, instead: gone);
      expect(phone.names, 'Fickan, Kabeln');
    });
  });

  group('letting go', () {
    test('of one: it is closed and forgotten with those only it knew, also after a restart', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      await phone.own.letGo(phone.own.all.last);
      expect((phone.names, await phone.remembered, phone.known, phone.states()), ('Fickan', 'Fickan', 'Ada', 'connected'));
      expect((await phone.held, phone.devices[box.id]!.link.state), ('Ada', LinkState.off));
      final again = await Phone.open(devices(), store: phone.store);
      expect((again.names, again.known), ('Fickan', 'Ada'));
    });

    test('of one is said at once, not when its connection is closed', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      final gone = phone.own.all.last, seen = <String>[];
      phone.own.choices.listen((_) => seen.add('${phone.names}, ${gone.link.state.name}'));
      await phone.own.letGo(gone);
      expect(seen, ['Fickan, connected', 'Fickan, off']);
    });

    test('of the first: the other is first, also after a restart', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      await phone.own.letGo(phone.own.all.first);
      expect((phone.names, await phone.remembered, phone.known, phone.states()), ('Lådan', 'Lådan', 'Bo', 'connected'));
      expect(identical(phone.app.link, phone.own.all.single.link), isTrue);
      await phone.add(pocket);
      expect(phone.names, 'Lådan, Fickan');
    });

    test('of one that has not been there since the app started forgets who it knew too', () async {
      final before = await Phone.open(devices(), kept: [pocket]);
      await before.add(box);
      final all = devices();
      all[box.id]!.link.refuseOpen = LinkFault.outOfRange;
      final phone = await Phone.open(all, store: before.store);
      expect((phone.known, phone.states()), ('Ada, Bo', 'connected, off'));
      await phone.own.letGo(phone.own.all.last);
      expect((phone.known, await phone.held), ('Ada', 'Ada'));
    });

    test('of the last leaves an empty place that takes the next', () async {
      final phone = await Phone.open(devices(), kept: [pocket]);
      await phone.own.letGo(phone.own.all.single);
      expect((phone.own.hasRadio, phone.own.all.length, await phone.remembered, await phone.held), (false, 1, '', ''));
      await phone.add(box);
      expect((phone.names, phone.own.all.length, phone.known), ('Lådan', 1, 'Bo'));
    });

    test('that the phone cannot save lets go of nothing', () async {
      final store = FullSettings();
      final phone = await Phone.open(devices(), store: store, kept: [pocket, box]);
      store.full = true;
      await expectLater(phone.own.letGo(phone.own.all.last), throwsStateError);
      store.full = false;
      expect((phone.names, phone.states(), await phone.remembered), ('Fickan, Lådan', 'connected, connected', 'Fickan, Lådan'));
      await phone.own.letGo(phone.own.all.last);
      expect(phone.names, 'Fickan', reason: 'what comes after a failure still runs');
    });

    test('that went away before its key was noted forgets those it knew', () async {
      final all = devices(), phone = await Phone.open(all, kept: [pocket]);
      final place = await phone.own.begin(box);
      await phone.app.connect(radio: place.parts);
      await phone.settle();
      all[box.id]!.link
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await phone.settle();
      await phone.own.keep(place, box);
      await phone.settle();
      expect(await phone.held, contains('Bo'));
      await phone.own.letGo(place);
      await phone.settle();
      expect(await phone.held, 'Ada');
    });

    test('of all at the same time ends with the empty place', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box, cable]);
      await Future.wait([for (final radio in phone.own.all) phone.own.letGo(radio)]);
      expect((phone.own.hasRadio, phone.own.all.length, await phone.remembered), (false, 1, ''));
    });
  });

  for (final slow in [pocket, box]) {
    test('"Connect" while "Disconnect" waits for ${slow.name} brings every radio back', () async {
      final all = devices(), phone = await Phone.open(all, kept: [pocket, box]);
      final starter = StartConnect(phone.app, timer: phone.timers.call)..start();
      final radio = all[slow.id]!;
      radio.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      radio.link.fromRadio([0x83]);
      await pumpEventQueue();
      final closing = phone.app.disconnect();
      await pumpEventQueue();
      expect(radio.link.state, LinkState.connected, reason: 'the answer is on its way');
      starter.start();
      await pumpEventQueue();
      radio.radio.before = null;
      radio.link.fromRadio(noMoreMessages);
      await closing;
      await phone.settle();
      expect((phone.states(), phone.app.heldByYou), ('connected, connected', false));
      expect([for (final one in phone.app.radios) one.session.isStarted], [true, true]);
      starter.stop();
    });
  }

  for (final (slow, pressed) in [(pocket, box), (box, pocket)]) {
    test('"Connect" for ${pressed.name} alone while the common one waits for ${slow.name} opens it once', () async {
      final all = devices(), phone = await Phone.open(all, kept: [pocket, box]);
      final starter = StartConnect(phone.app, timer: phone.timers.call)..start();
      final radio = all[slow.id]!, other = all[pressed.id]!, seen = <LinkState>[];
      radio.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      radio.link.fromRadio([0x83]);
      await pumpEventQueue();
      final closing = phone.app.disconnect();
      await pumpEventQueue();
      starter.start();
      await pumpEventQueue();
      expect(other.link.state, LinkState.off);
      other.link
        ..states.listen(seen.add)
        ..refuseOpen = LinkFault.outOfRange;
      phone.app.reconnect(phone.own.all.firstWhere((one) => one.kept!.id == pressed.id).parts);
      await pumpEventQueue();
      expect(seen, isEmpty, reason: 'not before the other has gone');
      radio.radio.before = null;
      radio.link.fromRadio(noMoreMessages);
      await closing;
      await phone.settle();
      expect(seen, [LinkState.connecting, LinkState.off]);
      other.link.refuseOpen = null;
      for (var i = 0; i < 4; i++) {
        phone.timers.elapse(const Duration(seconds: 30));
        await phone.settle();
      }
      expect(phone.states(), 'connected, connected', reason: 'it is tried until it is there');
      starter.stop();
    });
  }

  group('what the app was stopped in the middle of', () {
    test('a full phone keeps who the radio knew until the next start forgets them', () async {
      final store = FullSettings();
      final phone = await Phone.open(devices(), store: store, kept: [pocket, box, cable]);
      store.noContacts = true;
      await phone.own.letGo(phone.own.all[1]);
      expect((phone.names, await phone.held), ('Fickan, Kabeln', 'Ada, Cia, Bo'));
      store.noContacts = false;
      final again = await Phone.open(devices(), store: store);
      expect((again.names, await again.held), ('Fickan, Kabeln', 'Ada, Cia'));
      expect(await store.setting(OwnRadios.keysSetting), isNot(contains(box.id)));
    });

    test('and a phone that is still full starts all the same', () async {
      final store = FullSettings();
      final phone = await Phone.open(devices(), store: store, kept: [pocket, box, cable]);
      store.noContacts = true;
      await phone.own.letGo(phone.own.all[1]);
      final again = await Phone.open(devices(), store: store);
      expect((again.names, await again.held), ('Fickan, Kabeln', 'Ada, Cia, Bo'));
    });
  });

  group('the marks of the one radio left are its own', () {
    test('also when the app was closed before that was done', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      expect(await phone.store.setting(AppState.markedFromKey), isNotNull);
      await phone.store.saveKeptRadios([pocket]);
      await Phone.open(devices(), store: phone.store);
      expect(await phone.store.setting(AppState.markedFromKey), isNull);
    });
  });

  test('one put back after a setup that failed stays closed when the owner disconnected meanwhile', () async {
    final phone = await Phone.open(devices(), kept: [pocket, box]);
    for (final at in [0, 1]) {
      final place = await phone.own.begin(cable, instead: phone.own.all[at]);
      await phone.app.disconnect();
      await phone.own.giveBack(place, cable);
      await phone.settle();
      expect(phone.states(), 'off, off');
      await phone.app.connect();
      await phone.settle();
      expect(phone.states(), 'connected, connected', reason: 'the next "Connect" opens it, whichever it is');
    }
  });

  test('one that answered but was not kept leaves what the one before it knew', () async {
    final phone = await Phone.open(devices(), kept: [pocket, box]);
    final place = await phone.own.begin(cable, instead: phone.own.all.last);
    await phone.app.connect(radio: place.parts);
    await phone.settle();
    await phone.own.giveBack(place, cable);
    expect(phone.names, 'Fickan, Lådan');
    expect(await phone.held, contains('Bo'));
  });

  test('one that is remembered has its key noted at once, not first at its next start', () async {
    final phone = await Phone.open(devices(), kept: [pocket]);
    await phone.add(box);
    expect(await phone.store.setting(OwnRadios.keysSetting), contains(box.id));
  });

  test('one that is picked again while it is still tried is set up in the same place', () async {
    final phone = await Phone.open(devices(), kept: [pocket]);
    final once = await phone.own.begin(box), again = await phone.own.begin(box);
    expect((identical(once, again), phone.own.all.length), (true, 2));
  });

  group('on a full phone', () {
    test('a radio that answered is the owner\'s until the app is closed', () async {
      final store = FullSettings();
      final phone = await Phone.open(devices(), store: store, kept: [pocket]);
      store.full = true;
      await phone.add(box);
      expect((phone.names, phone.states(), await phone.remembered), ('Fickan, Lådan', 'connected, connected', 'Fickan'));
      store.full = false;
      await phone.own.order(phone.own.all);
      expect(await phone.remembered, 'Fickan, Lådan');
    });

    test('a radio known twice, whose key could not be noted the second time, keeps who it knows', () async {
      final store = FullSettings(), all = devices();
      all[cable.id] = Device(0xB0, {9: 'Bo'});
      final phone = await Phone.open(all, store: store, kept: [pocket, box]);
      store.full = true;
      await phone.add(cable);
      store.full = false;
      await phone.own.letGo(phone.own.all[1]);
      expect(phone.names, 'Fickan, Kabeln');
      expect(await phone.held, contains('Bo'));
    });
  });

  test('one put back in the first place is tried by whoever makes its tries', () async {
    final phone = await Phone.open(devices(), kept: [pocket]);
    final place = await phone.own.begin(cable, instead: phone.own.all.single);
    final starter = StartConnect(phone.app, timer: phone.timers.call)..start();
    await pumpEventQueue();
    phone.devices[cable.id]!.link.drop(LinkFault.pairingRefused);
    await pumpEventQueue();
    await phone.own.giveBack(place, cable);
    await phone.settle();
    expect((phone.names, phone.states()), ('Fickan', 'connected'));
    starter.stop();
  });

  test('the order is kept and counts at once', () async {
    final phone = await Phone.open(devices(), kept: [pocket, box, cable]);
    phone.timers.elapse(const Duration(seconds: 10));
    final [a, b, c] = phone.own.all;
    var said = 0;
    phone.own.choices.listen((_) => said++);
    await phone.own.order([c, a, b]);
    expect((phone.names, await phone.remembered, phone.own.inUse.kept), ('Kabeln, Fickan, Lådan', 'Kabeln, Fickan, Lådan', cable));
    expect((said, phone.states()), (1, 'connected, connected, connected'));
    final again = await Phone.open(devices(), store: phone.store);
    expect(again.names, 'Kabeln, Fickan, Lådan');
  });

  test('an order that leaves one out, as it came meanwhile, has it last', () async {
    final phone = await Phone.open(devices(), kept: [pocket, box, cable]);
    final [a, b, c] = phone.own.all;
    await phone.own.order([c, a]);
    expect((phone.names, await phone.remembered), ('Kabeln, Fickan, Lådan', 'Kabeln, Fickan, Lådan'));
    expect(phone.own.all.last, same(b));
  });

  group('another radio in the same place', () {
    test('a reset one: those the old identity knew are forgotten', () async {
      final phone = await Phone.open(devices(), kept: [pocket, box]);
      final reset = phone.devices[box.id]!
        ..first = 0xD0
        ..radio.contacts = [contactFrame(seed: 5, name: 'Eva')];
      reset.link.drop();
      await reset.link.open();
      await phone.settle();
      expect((phone.known, await phone.held), ('Ada, Eva', 'Ada, Eva'));
    });

    test('a cable plugged in again has another name: the same radio, and nobody is forgotten', () async {
      const again = KeptRadio(RadioKind.usb, 'usb-7', name: 'Kabeln');
      final all = devices();
      all[again.id] = all[cable.id]!;
      final phone = await Phone.open(all, kept: [pocket, cable]);
      expect(phone.own.holds(again), isTrue, reason: 'one radio at most is on a cable');
      await phone.add(again, instead: phone.own.all.last);
      expect((phone.names, await phone.held), ('Fickan, Kabeln', 'Ada, Cia'));
      final keys = await phone.store.setting(OwnRadios.keysSetting);
      expect((keys!.contains('usb-7'), keys.contains('usb-1')), (true, false));
    });

    test('the same radio over Bluetooth and by its cable: letting go of one way forgets nobody', () async {
      final all = devices();
      all[cable.id]!
        ..first = 0xB0
        ..radio.contacts = [contactFrame(seed: 9, name: 'Bo')];
      final phone = await Phone.open(all, kept: [pocket, box, cable]);
      await phone.own.letGo(phone.own.all.last);
      expect((phone.names, phone.known), ('Fickan, Lådan', 'Ada, Bo'));
      all[box.id]!.link.drop();
      await phone.add(cable);
      await phone.own.letGo(phone.own.all.last);
      expect(phone.known, 'Ada, Bo', reason: 'also while the other is away');
    });
  });

  group('a message on its way when the link is closed on purpose', () {
    /// [device] is asked for a message and has not answered yet.
    Future<void> asked(Device device) async {
      device.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      device.link.fromRadio([0x83]);
      await pumpEventQueue();
    }

    void answers(Device device, String text) {
      device.radio.before = null;
      device.link.fromRadio(channelMessageFrame(channel: 2, text: text));
    }

    Future<List<String>> texts(Phone phone) async => [for (final message in await phone.store.messages(pratId)) message.text];

    for (final (what, close) in <(String, Future<void> Function(Phone))>[
      ('the only radio is let go of', (phone) => phone.own.letGo(phone.own.all.single)),
      ('another takes its place', (phone) => phone.own.begin(box, instead: phone.own.all.single)),
      ('the owner disconnects', (phone) => phone.app.disconnect()),
    ]) {
      test('$what: it is stored first, and the same place receives again', () async {
        final all = devices(), phone = await Phone.open(all, kept: [pocket]);
        await asked(all[pocket.id]!);
        final closing = close(phone);
        await pumpEventQueue();
        expect(all[pocket.id]!.link.state, LinkState.connected, reason: 'the answer is on its way');
        answers(all[pocket.id]!, 'Bo: ett');
        await closing;
        await phone.settle();
        expect(all[pocket.id]!.link.state, LinkState.off);
        expect(await texts(phone), ['ett']);
        all[box.id]!.radio.waiting.add(channelMessageFrame(channel: 2, text: 'Bo: två', time: 1700000301));
        await phone.add(box, instead: phone.own.all.single);
        expect((phone.names, phone.own.all.length), ('Lådan', 1));
        expect(await texts(phone), ['ett', 'två']);
      });
    }

    test('of one of two that are disconnected: the other closes meanwhile', () async {
      final all = devices(), phone = await Phone.open(all, kept: [pocket, box]);
      await asked(all[box.id]!);
      final closing = phone.app.disconnect();
      await pumpEventQueue();
      expect(phone.states(), 'off, connected');
      answers(all[box.id]!, 'Bo: ett');
      await closing;
      await phone.settle();
      expect(phone.states(), 'off, off');
      expect(await texts(phone), ['ett']);
    });

    test('of a radio whose setup is given up as it answers', () async {
      final all = devices(), phone = await Phone.open(all, kept: [pocket]);
      final place = await phone.own.begin(box, instead: phone.own.all.single);
      await phone.app.connect(radio: place.parts);
      await phone.settle();
      await asked(all[box.id]!);
      final back = phone.own.giveBack(place, box);
      await pumpEventQueue();
      answers(all[box.id]!, 'Bo: ett');
      await back;
      await phone.settle();
      expect(phone.names, 'Fickan');
      expect(await texts(phone), ['ett']);
    });

    test('and its groups are just being read: the link closes when it is stored', () async {
      final all = devices(), phone = await Phone.open(all, connect: false, kept: [pocket]), radio = all[pocket.id]!;
      radio.radio.before = (f) => f[0] == cmdGetChannel ? [[1, 1]] : null;
      await phone.app.connect();
      await phone.settle();
      radio.radio
        ..before = ((f) => f[0] == cmdGetChannel && f[1] == 0 ? const [] : null)
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Bo: ett'));
      radio.link.fromRadio([0x83]);
      await pumpEventQueue();
      final begun = phone.own.begin(box, instead: phone.own.all.single);
      await pumpEventQueue();
      expect(radio.link.state, LinkState.connected);
      radio.radio.before = null;
      radio.link.fromRadio(radio.radio.slots[0]!);
      await begun;
      await phone.settle();
      expect(await texts(phone), ['ett']);
    });

    test('and the link drops as it is handed on, before the groups were read: it is stored when the radio is back', () async {
      final all = devices(), phone = await Phone.open(all, connect: false, kept: [pocket]), radio = all[pocket.id]!;
      radio.radio.before = (f) => f[0] == cmdGetChannel ? [[1, 1]] : null;
      await phone.app.connect();
      await phone.settle();
      radio.radio.before = (f) {
        if (f[0] != cmdNextMessage) return null;
        radio.link
          ..fromRadio(channelMessageFrame(channel: 2, text: 'Bo: ett'))
          ..drop();
        return const [];
      };
      radio.link.fromRadio([0x83]);
      await phone.settle();
      expect(await texts(phone), isEmpty);
      radio.radio.before = null;
      await phone.app.connect();
      await phone.settle();
      expect(await texts(phone), ['ett']);
    });

    test('and it waits while another radio behind the same link gets a group in that place', () async {
      final all = devices(), phone = await Phone.open(all, connect: false, kept: [pocket]), radio = all[pocket.id]!;
      radio.radio
        ..before = ((f) => f[0] == cmdGetChannel ? [[1, 1]] : null)
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Bo: ett'));
      await phone.app.connect();
      await phone.settle();
      all[box.id]!.radio.slots
        ..clear()
        ..addAll({0: channelFrame(0, 'Ett', secret: List.filled(16, 5)), 1: channelFrame(1, 'Tre', secret: List.filled(16, 6))});
      await phone.add(box, instead: phone.own.all.single);
      expect((await phone.app.channels.joinHashtag('#ny')).index, 2);
      radio.radio.before = null;
      await phone.add(pocket, instead: phone.own.all.single);
      expect(await texts(phone), ['ett']);
    });

    test('and the radio stops answering with six from somebody unknown: the next one waits two questions, not twelve', () async {
      final all = devices(), phone = await Phone.open(all, kept: [pocket]), radio = all[pocket.id]!;
      radio.radio.before = (f) => f[0] == cmdNextMessage && radio.radio.waiting.isNotEmpty ? null : const [];
      radio.radio.waiting.addAll([for (var i = 0; i < 6; i++) directFrame(seed: 77, text: '$i', time: 1700000300 + i)]);
      radio.link.fromRadio([0x83]);
      await pumpEventQueue();
      var begun = false;
      final next = phone.own.begin(box, instead: phone.own.all.single).then((_) => begun = true);
      for (var i = 0; i < 2; i++) {
        await pumpEventQueue();
        phone.timers.elapse(RadioSession.defaultTimeout);
      }
      await pumpEventQueue();
      expect((begun, radio.link.state), (true, LinkState.off));
      await next;
    });
  });

  group('a second radio on a cable', () {
    /// How often the app opened the cable's link, and its link.
    Future<(Phone, ScriptedLink, int Function())> open({List<KeptRadio> kept = const [pocket, cable]}) async {
      final link = CountedCable();
      final all = devices()..[cable.id] = Device(0xC0, {2: 'Cia'}, link: link);
      return (await Phone.open(all, kept: kept), link, () => link.opened);
    }

    test('is opened again on the app\'s own schedule until the cable is back', () async {
      final (phone, link, opened) = await open();
      final before = opened();
      link
        ..refuseOpen = LinkFault.other
        ..drop();
      await phone.settle();
      expect(opened() - before, 1);
      for (final (at, wait) in [1, 2, 5, 10, 30, 30].indexed) {
        phone.timers.elapse(Duration(seconds: wait));
        await phone.settle();
        expect(opened() - before, at + 2, reason: 'after $wait s');
      }
      link.refuseOpen = null;
      phone.timers.elapse(const Duration(seconds: 30));
      await phone.settle();
      expect(phone.states(), 'connected, connected');
      expect(phone.app.radios.last.session.isStarted, isTrue);
      // And there it stays.
      final then = opened();
      phone.timers.elapse(const Duration(minutes: 5));
      await phone.settle();
      expect(opened(), then);
    });

    test('that goes twice in a row has one set of tries', () async {
      final (phone, link, opened) = await open();
      link.drop();
      await phone.settle();
      expect(phone.states(), 'connected, connected');
      link
        ..refuseOpen = LinkFault.other
        ..drop();
      await phone.settle();
      final before = opened();
      phone.timers.elapse(const Duration(seconds: 1));
      await phone.settle();
      expect(opened() - before, 1);
    });

    test('is left alone when it is closed on purpose, disconnected or let go of', () async {
      for (final (what, act) in <(String, Future<void> Function(Phone))>[
        ('closed', (phone) => phone.own.all.last.link.close()),
        ('disconnected', (phone) => phone.app.disconnect()),
        ('let go of', (phone) => phone.own.letGo(phone.own.all.last)),
      ]) {
        final (phone, _, opened) = await open();
        final before = opened();
        await act(phone);
        phone.timers.elapse(const Duration(minutes: 1));
        await phone.settle();
        expect(opened() - before, 0, reason: what);
      }
    });

    test('pulled out while the owner has disconnected is there with the next "Connect"', () async {
      final (phone, link, opened) = await open();
      await phone.app.disconnect();
      final before = opened();
      link.drop();
      await phone.settle();
      expect(opened() - before, 0);
      await phone.app.connect();
      await phone.settle();
      expect(phone.states(), 'connected, connected');
    });

    test('is not opened behind the back of its own setup', () async {
      final (phone, link, opened) = await open(kept: const [pocket]);
      final place = await phone.own.begin(cable);
      await phone.app.connect(radio: place.parts);
      final before = opened();
      link.drop();
      phone.timers.elapse(const Duration(minutes: 1));
      await phone.settle();
      expect(opened() - before, 0);
    });

    test('pulled out after it answered and before it is remembered is opened again', () async {
      final (phone, link, opened) = await open(kept: const [pocket]);
      final place = await phone.own.begin(cable);
      await phone.app.connect(radio: place.parts);
      final before = opened();
      link.drop();
      await phone.settle();
      expect(await phone.own.keep(place, cable), isTrue);
      await phone.settle();
      expect((opened() - before, phone.states()), (1, 'connected, connected'));
    });

    test('is looked after by one only when the owner puts it first', () async {
      final (phone, link, opened) = await open();
      final starter = StartConnect(phone.app, timer: phone.timers.call)..start();
      await phone.own.order(phone.own.all.reversed.toList());
      final before = opened();
      link
        ..refuseOpen = LinkFault.other
        ..drop();
      await phone.settle();
      for (final wait in [1, 2, 5]) {
        phone.timers.elapse(Duration(seconds: wait));
        await phone.settle();
      }
      expect(opened() - before, 4);
      starter.stop();
    });
  });

  group('somebody only a radio that was let go of knew, and the owner has a chat with', () {
    final ada = ConversationId.contactKey(key(1));

    /// The first radio knows Ada, whom the owner has a chat with, and Eva, whom they have none with.
    Future<(Map<String, Device>, Phone)> open({List<KeptRadio> kept = const [pocket, box]}) async {
      final all = devices()..[pocket.id] = Device(0xA0, {1: 'Ada', 3: 'Eva'});
      final phone = await Phone.open(all, kept: kept);
      await phone.store.keepConversation(ada, title: 'Ada');
      return (all, phone);
    }

    String on(Phone phone) => [for (final contact in phone.app.contacts.contacts) contact.name].join(', ');

    /// The box goes, and the other one is let go of meanwhile.
    Future<void> leave(Map<String, Device> all, Phone phone) async {
      all[box.id]!.link
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await phone.settle();
      // Nothing of the box's own giving is left to do.
      all[box.id]!.radio.contacts.removeWhere((frame) => frame[1] != 9);
      await phone.own.letGo(phone.own.all.first);
      await phone.settle();
      expect((phone.names, phone.states()), ('Lådan', 'off'));
      // Not Eva: she is not kept at all.
      expect('d:${await phone.store.setting(AppState.leftBehindKey)}', ada.value);
    }

    test('is on the one that is left as soon as that is back', () async {
      final (all, phone) = await open();
      await leave(all, phone);
      all[box.id]!.link.refuseOpen = null;
      await phone.app.connect();
      await phone.settle();
      expect(on(phone), 'Bo, Ada');
      expect(await phone.store.setting(AppState.leftBehindKey), isNull);
    });

    test('also when the app was closed meanwhile', () async {
      final (all, phone) = await open();
      await leave(all, phone);
      await phone.app.dispose();
      all[box.id]!.link.refuseOpen = null;
      final again = await Phone.open(all, store: phone.store);
      await again.settle();
      expect(on(again), 'Bo, Ada');
    });

    test('is on the one that took the only one\'s place', () async {
      final (_, phone) = await open(kept: const [pocket]);
      await phone.add(box, instead: phone.own.all.single);
      await phone.settle();
      expect((phone.names, on(phone)), ('Lådan', 'Bo, Ada'));
    });

    test('is given once more at the next start when the radio did not take them', () async {
      final (all, phone) = await open(kept: const [pocket]);
      all[box.id]!.radio.before = (f) => f[0] == cmdAddUpdateContact ? [[1, 3]] : null;
      await phone.add(box, instead: phone.own.all.single);
      await phone.settle();
      expect(on(phone), 'Bo');
      all[box.id]!.radio.before = null;
      all[box.id]!.link.drop();
      await phone.settle();
      await phone.app.connect();
      await phone.settle();
      expect(on(phone), 'Bo, Ada');
    });

    test('and is then taken off the radio by the owner stays off it', () async {
      final (all, phone) = await open(kept: const [pocket]);
      await phone.add(box, instead: phone.own.all.single);
      await phone.settle();
      await phone.app.contacts.remove(phone.app.contacts.contacts.last);
      await phone.settle();
      all[box.id]!.link.drop();
      await phone.settle();
      await phone.app.connect();
      await phone.settle();
      expect(on(phone), 'Bo');
    });

    test('is not given back when the chat was deleted first', () async {
      final (all, phone) = await open();
      await leave(all, phone);
      await phone.store.deleteConversation(ada);
      all[box.id]!.link.refuseOpen = null;
      await phone.app.connect();
      await phone.settle();
      expect((on(phone), await phone.store.setting(AppState.leftBehindKey)), ('Bo', null));
    });

    test('is off the note when the radio has them, also when it then takes nobody else', () async {
      final all = devices()..[pocket.id] = Device(0xA0, {1: 'Ada', 3: 'Eva'});
      final phone = await Phone.open(all, kept: const [pocket]);
      await phone.store.keepConversation(ConversationId.contactKey(key(3)), title: 'Eva');
      await phone.store.keepConversation(ada, title: 'Ada');
      final first = (await phone.store.conversations()).firstWhere((chat) => !chat.id.isChannel).id;
      final box1 = all[box.id]!;
      box1.radio.before = (f) => f[0] == cmdAddUpdateContact && ConversationId.contactKey(f.sublist(1, 33)) != first ? [[1, 3]] : null;
      await phone.add(box, instead: phone.own.all.single);
      await phone.settle();
      expect(phone.app.contacts.contacts, hasLength(2));
      expect((await phone.store.setting(AppState.leftBehindKey))!.split(' '), hasLength(1));
      // The owner takes that one off with another app, and the next start does not give them back.
      box1.radio.contacts.removeLast();
      box1.link.drop();
      await phone.settle();
      await phone.app.connect();
      await phone.settle();
      expect(on(phone), 'Bo');
    });

    test('is not given when the chat is deleted while another is given', () async {
      final all = devices()..[pocket.id] = Device(0xA0, {1: 'Ada', 3: 'Eva'});
      final phone = await Phone.open(all, kept: const [pocket]);
      for (final (seed, name) in [(3, 'Eva'), (1, 'Ada')]) {
        await phone.store.keepConversation(ConversationId.contactKey(key(seed)), title: name);
      }
      final [first, next] = [for (final chat in await phone.store.conversations()) if (!chat.id.isChannel) chat.id];
      all[box.id]!.radio.before = (f) {
        if (f[0] == cmdAddUpdateContact && ConversationId.contactKey(f.sublist(1, 33)) == first) phone.store.deleteConversation(next).ignore();
        return null;
      };
      await phone.add(box, instead: phone.own.all.single);
      await phone.settle();
      expect(phone.app.contacts.contacts, hasLength(2));
      expect(await phone.store.setting(AppState.leftBehindKey), isNull);
    });

    test('and somebody who is noted while the radio takes the first are both given', () async {
      final store = SlowNote();
      final all = devices()..[pocket.id] = Device(0xA0, {1: 'Ada'});
      // A third radio of the owner's, away since long, knew Cia.
      for (final (seed, name) in [(1, 'Ada'), (2, 'Cia')]) {
        await store.keepConversation(ConversationId.contactKey(key(seed)), title: name);
      }
      await store.keepContacts('c0' * 32, put: [KeptContact.of(Contact.parse(Uint8List.fromList(contactFrame(seed: 2, name: 'Cia'))), key: ConversationId.contactKey(key(2)).value.substring(2), radios: const {})], gone: const []);
      final again = await Phone.open(all, store: store, kept: const [pocket]);
      final box1 = all[box.id]!;
      box1.radio.before = (f) => f[0] == cmdAddUpdateContact ? [[1, 3]] : null;
      await again.add(box, instead: again.own.all.single);
      expect(await store.setting(AppState.leftBehindKey), hasLength(64));
      // Cia is being noted as well when the box is back and takes Ada.
      store.adding = Completer<void>();
      final forgetting = again.app.forgetContactsOf('c0' * 32);
      await pumpEventQueue();
      box1.radio.before = null;
      box1.link.drop();
      await pumpEventQueue();
      await again.app.connect();
      await pumpEventQueue();
      store.adding!.complete();
      await forgetting;
      await again.settle();
      await again.settle();
      expect({for (final contact in again.app.contacts.contacts) contact.name}, {'Bo', 'Ada', 'Cia'});
      expect(await store.setting(AppState.leftBehindKey), isNull);
    });

    test('is given also when the phone cannot take the one before off the note', () async {
      final store = FullSettings();
      final all = devices()..[pocket.id] = Device(0xA0, {1: 'Ada', 3: 'Eva'});
      final phone = await Phone.open(all, store: store, kept: const [pocket]);
      for (final (seed, name) in [(3, 'Eva'), (1, 'Ada')]) {
        await store.keepConversation(ConversationId.contactKey(key(seed)), title: name);
      }
      all[box.id]!.radio.before = (f) {
        store.full = store.full || f[0] == cmdAddUpdateContact;
        return null;
      };
      final said = <Object>[];
      phone.app.errors.listen(said.add);
      await phone.add(box, instead: phone.own.all.single);
      await phone.settle();
      expect(phone.app.contacts.contacts, hasLength(3));
      expect(said, isNotEmpty);
    });

    test('and is the radio that is left itself stays noted, for the next radio', () async {
      final all = devices()..[pocket.id] = Device(0xA0, {5: 'Lådan'});
      // The box's own public key is the contact's.
      final phone = await Phone.open(all, kept: const [pocket]);
      await phone.app.connect();
      final self = [...selfInfoFrame()]..[4] = 0xB0;
      final me = ConversationId.contactKey(self.sublist(4, 36));
      all[pocket.id]!.radio.contacts = [contactFrame(seed: 5, name: 'Lådan')..setRange(1, 33, self.sublist(4, 36))];
      all[pocket.id]!.link.drop();
      await phone.settle();
      await phone.app.connect();
      await phone.store.keepConversation(me, title: 'Lådan');
      await phone.settle();
      await phone.add(box, instead: phone.own.all.single);
      await phone.settle();
      expect(on(phone), 'Bo');
      expect('d:${await phone.store.setting(AppState.leftBehindKey)}', me.value);
    });
  });

  group('a radio whose key could not be saved as the phone was full', () {
    test('has it saved when its contacts change, and those it knew go with it', () async {
      final store = FullSettings();
      final all = devices(), phone = await Phone.open(all, store: store, kept: const [pocket, box], connect: false);
      store.full = true;
      await phone.app.connect().catchError((Object _) => false);
      await phone.settle();
      expect(await store.setting(OwnRadios.keysSetting), isNull);
      store.full = false;
      // Somebody new is heard by the second one.
      all[box.id]!.radio.contacts.add(contactFrame(seed: 11, name: 'Dan'));
      all[box.id]!.link.fromRadio([pushCodeNewAdvert, ...contactFrame(seed: 11, name: 'Dan').skip(1)]);
      await phone.settle();
      expect(await store.setting(OwnRadios.keysSetting), contains(box.id));
      all[box.id]!.link
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await phone.settle();
      await phone.app.dispose();
      // It never comes back.
      final again = await Phone.open(all, store: store);
      expect(again.known, contains('Bo'));
      await again.own.letGo(again.own.all.last);
      await again.settle();
      expect(await again.held, 'Ada');
    });

    test('has it saved also when it is the same radio, now on a cable', () async {
      final store = FullSettings();
      final all = devices();
      all[cable.id] = Device(0xA0, {1: 'Ada'});
      final phone = await Phone.open(all, store: store, kept: const [pocket]);
      expect(await store.setting(OwnRadios.keysSetting), contains(pocket.id));
      final place = phone.own.all.single;
      await phone.own.begin(cable, instead: place);
      await phone.app.connect(radio: place.parts);
      store.full = true;
      await phone.own.keep(place, cable);
      await phone.settle();
      expect(await store.setting(OwnRadios.keysSetting), isNot(contains(cable.id)));
      store.full = false;
      all[cable.id]!.link.fromRadio([pushCodeNewAdvert, ...contactFrame(seed: 11, name: 'Dan').skip(1)]);
      await phone.settle();
      expect(await store.setting(OwnRadios.keysSetting), contains(cable.id));
    });

    test('and is saved is not saved again with every change', () async {
      final store = CountedSettings();
      final all = devices(), phone = await Phone.open(all, store: store, kept: const [pocket]);
      final before = store.asked;
      for (var seed = 20; seed < 23; seed++) {
        all[pocket.id]!.link.fromRadio([pushCodeNewAdvert, ...contactFrame(seed: seed, name: 'Ny').skip(1)]);
        await phone.settle();
      }
      expect(store.asked, before);
    });
  });

  group('a message that went through a radio that is away', () {
    StoredMessage through(String? radio) => StoredMessage(
      id: 1, conversation: ConversationId.contactKey(key(1)), outgoing: true, text: 'Hi', senderName: null,
      senderTime: 0, localTime: DateTime(2026), state: DeliveryState.sent, attempts: 1, radio: radio,
    );
    String of(int first) => ConversationId.contactKey(Uint8List.fromList([...selfInfoFrame()]..[4] = first).sublist(4, 36)).value.substring(2);

    test('names that radio, also after a restart, and not while it is there', () async {
      final store = MemoryChatStore(), all = devices();
      final phone = await Phone.open(all, store: store, kept: const [pocket, box]);
      expect([phone.app.awayRadioOf(through(of(0xA0))), phone.app.awayRadioOf(through(of(0xB0)))], [null, null]);
      all[box.id]!.link
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await phone.settle();
      final name = phone.own.all.last.parts.session.lastSelfInfo!.name;
      expect([phone.app.awayRadioOf(through(of(0xA0))), phone.app.awayRadioOf(through(of(0xB0)))], [null, name]);
      // One that is none of the owner's, and a message from before radios were noted.
      expect([phone.app.awayRadioOf(through(of(0xC0))), phone.app.awayRadioOf(through(null))], [null, null]);
      await phone.app.dispose();
      final again = await Phone.open(all, store: store);
      expect(again.app.awayRadioOf(through(of(0xB0))), isNotNull);
      expect(again.app.awayRadioOf(through(of(0xA0))), isNull);
    });

    test('names nothing while the same radio is there on a cable', () async {
      final all = devices();
      all[cable.id] = Device(0xB0, {9: 'Bo'});
      final phone = await Phone.open(all, kept: const [pocket, box, cable]);
      all[box.id]!.link
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await phone.settle();
      expect(phone.app.awayRadioOf(through(of(0xB0))), isNull);
      all[cable.id]!.link
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await phone.settle();
      expect(phone.app.awayRadioOf(through(of(0xB0))), isNotNull);
    });

    test('names nothing when it is the only radio', () async {
      final all = devices(), phone = await Phone.open(all, kept: const [pocket]);
      all[pocket.id]!.link
        ..refuseOpen = LinkFault.outOfRange
        ..drop();
      await phone.settle();
      expect(phone.app.awayRadioOf(through(of(0xA0))), isNull);
    });

    test('names nothing, and the app starts, when the noted keys cannot be read', () async {
      final store = MemoryChatStore(), all = devices();
      await (await Phone.open(all, store: store, kept: const [pocket, box])).app.dispose();
      await store.putSetting(OwnRadios.keysSetting, '{');
      all[box.id]!.link.refuseOpen = LinkFault.outOfRange;
      final again = await Phone.open(all, store: store, connect: false);
      expect(again.app.awayRadioOf(through(of(0xB0))), isNull);
    });
  });
}
