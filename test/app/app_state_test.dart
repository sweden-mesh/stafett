import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/chat.dart';
import 'package:stafett/src/app/secrets.dart';
import 'package:stafett/src/app/repeater_control.dart';
import 'package:stafett/src/firstrun/start_connect.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/radio/radio_session.dart';
import 'package:stafett/src/scope/group_region.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/kept_region.dart';
import 'package:stafett/src/store/kept_scope_debts.dart';
import 'package:stafett/src/store/kept_votes.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../background/support.dart' show FakeLifecycle;
import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show announcement, cmdGetScope, cmdSetScope, setScope;

const cmdAddUpdateContact = 9;
const cmdRemoveContact = 15;

final secret = List<int>.generate(16, (i) => 0xC0 + i);
final otherSecret = List<int>.generate(16, (i) => 0x30 + i);
List<int> hashtagSecret(String name) => sha256.convert(utf8.encode(name)).bytes.sublist(0, 16);
final prat = ChannelSlot.parse(Uint8List.fromList(channelFrame(2, '#prat', secret: secret)));
final ada = Contact.parse(Uint8List.fromList(contactFrame(seed: 1, name: 'Ada')));
final bo = Contact.parse(Uint8List.fromList(contactFrame(seed: 9, name: 'Bo')));
final pratId = ConversationId.channel(prat);
final adaId = ConversationId.contact(ada);
final boId = ConversationId.contact(bo);
final boUnknown = ConversationId.unknownSender(key(9).sublist(0, 6));

/// A radio with contacts, channels and a queue of messages.
class Radio {
  Radio({this.room = 350, this.version = 'v1.17.1'}) : _start = radio();

  final int room;

  /// The version text the radio gives. One with the lou name in it is asked on its console.
  String version;

  /// The answers of the radio's console, by the line sent. A line with no answer here gets
  /// "Unknown command", as a stock console gives.
  Map<String, String> console = {};

  /// When set, it answers the lines [console] has no answer for: a console that keeps state.
  String Function(String line)? consoleAnswer;

  /// Every line the app sent to the console.
  final List<String> consoleLines = [];

  List<List<int>> contacts = [contactFrame(seed: 1, name: 'Ada')];
  Map<int, List<int>> slots = {0: channelFrame(0, 'Public', secret: otherSecret), 2: channelFrame(2, '#prat', secret: secret)};
  final List<List<int>> waiting = [];

  /// When set, the answer to "get contacts".
  List<List<int>>? contactsAnswer;
  bool silent = false;
  bool refuseRemove = false;

  final Iterable<List<int>> Function(Uint8List) _start;

  /// The keys' first bytes of the contacts the app took away (command 15).
  final List<int> removed = [];

  /// Answers first, when set and it gives an answer: a repeater out on the mesh, for one.
  Iterable<List<int>>? Function(Uint8List)? before;

  Iterable<List<int>> answer(Uint8List f) {
    if (silent) return const [];
    final first = before?.call(f);
    if (first != null) return first;
    return switch (f[0]) {
      cmdDeviceQuery => [deviceInfoFrame(halfContacts: room ~/ 2, version: version)],
      cmdGetContacts => contactsAnswer ?? contactList(contacts),
      cmdGetChannel => [slots[f[1]] ?? (f[1] < 4 ? channelFrame(f[1], '') : [1, 2])],
      // A radio takes a group it is given and says so.
      cmdSetChannel => () {
        slots[f[1]] = channelFrame(f[1], utf8.decode(f.sublist(2, f.indexOf(0, 2))), secret: f.sublist(34, 50));
        return [ok];
      }(),
      cmdNextMessage => [waiting.isEmpty ? noMoreMessages : waiting.removeAt(0)],
      cmdContactByKey => [
        contacts.firstWhere((c) => c[1] == f[1], orElse: () => [1, 2]),
      ],
      // A radio keeps a contact it is given (command 9) when it has room, and replaces one it has.
      cmdAddUpdateContact => () {
        final kept = [3, ...f.sublist(1)];
        final at = contacts.indexWhere((c) => c[1] == f[1]);
        if (at >= 0) {
          contacts[at] = kept;
        } else if (contacts.length < room) {
          contacts.add(kept);
        } else {
          return [
            [1, 3],
          ];
        }
        return [ok];
      }(),
      cmdRemoveContact => [
        if (!refuseRemove && contacts.any((c) => c[1] == f[1])) ok else [1, 2],
        ...() {
          if (refuseRemove) return const <List<int>>[];
          removed.add(f[1]);
          contacts.removeWhere((c) => c[1] == f[1]);
          return const <List<int>>[];
        }(),
      ],
      cmdGetScope => [
        [28],
      ],
      cmdSetScope => [ok],
      cmdSendChannel => [ok],
      cmdSendDirect => [sentFrame(code: 7, wait: 20000)],
      cmdResetPath => [ok],
      66 => () {
        final line = utf8.decode(f.sublist(1));
        consoleLines.add(line);
        return [
          [29, ...utf8.encode(console[line] ?? consoleAnswer?.call(line) ?? 'Unknown command')],
        ];
      }(),
      _ => _start(f),
    };
  }
}

class Bench {
  Bench(this.link, this.radio, this.timers, this.store, this.app) {
    app.statuses.listen(statuses.add);
    app.errors.listen(errors.add);
  }

  final ScriptedLink link;
  final Radio radio;
  final FakeTimers timers;
  final ChatStore store;
  final AppState app;
  final List<AppStatus> statuses = [];
  final List<Object> errors = [];

  int count(int command) => link.sent.where((f) => f[0] == command).length;

  Future<void> settle() async {
    await pumpEventQueue();
    await app.settled;
    await pumpEventQueue();
  }

  /// The radio has a message for the app: it is queued, and the radio says so.
  Future<void> receive(List<int> frame) async {
    radio.waiting.add(frame);
    link.fromRadio([0x83]);
    await settle();
  }

  Future<void> hear(List<int> frame) async {
    link.fromRadio(frame);
    await settle();
  }

  Future<void> pass(Duration span) async {
    timers.elapse(span);
    await settle();
  }

  Future<List<String>> texts(ConversationId id) async => [for (final m in await store.messages(id)) m.text];
}

/// [autoGroups] false: "Auto-add groups" was switched off, so the only conversations are the ones a
/// test makes.
/// A link that takes its time to close, as Bluetooth does.
class SlowlyClosed extends ScriptedLink {
  final closing = <Completer<void>>[];

  @override
  Future<void> close() async {
    final over = Completer<void>();
    closing.add(over);
    await over.future;
    await super.close();
  }
}

Future<Bench> bench({
  ChatStore? store,
  String? country,
  bool connect = true,
  Radio? radio,
  ScriptedLink? link,
  bool autoGroups = true,
  Secrets? secrets,
}) async {
  final timers = FakeTimers();
  link ??= ScriptedLink();
  radio ??= Radio();
  link.onSend = radio.answer;
  store ??= MemoryChatStore(now: () => phoneTime.add(timers.time));
  if (!autoGroups) await store.putSetting(AppState.autoChannelsKey, 'off');
  final app = await AppState.open(
    link,
    store,
    now: () => phoneTime.add(timers.time),
    elapsed: () => timers.time,
    newTimer: timers.call,
    countryCode: country,
    secrets: secrets,
  );
  final b = Bench(link, radio, timers, store, app);
  if (connect) {
    expect(await app.connect(), isTrue);
    await b.settle();
  }
  return b;
}

/// A second radio on its own link, held by the app of [b]: its own key, contacts and groups.
Future<(ScriptedLink, Radio)> second(Bench b, {Map<int, List<int>>? slots, bool open = true, Radio? like, ScriptedLink? on, String name = 'Räven'}) async {
  final link = on ?? ScriptedLink();
  final radio = (like ?? Radio())
    ..slots = slots ?? {0: channelFrame(0, 'Public', secret: otherSecret), 1: channelFrame(1, '#prat', secret: secret)};
  final self = selfInfoFrame(name: name);
  self[4] = 0xB0;
  link.onSend = (f) => f[0] == cmdAppStart ? [self] : radio.answer(f);
  await b.app.addRadio(link);
  if (open) {
    await link.open();
    await b.settle();
  }
  return (link, radio);
}

/// A link whose writes end only when [hold] does, when it is set: the answer can come before that.
class HeldLink extends ScriptedLink {
  Completer<void>? hold;

  @override
  Future<void> send(Uint8List frame) async {
    await super.send(frame);
    await hold?.future;
  }
}

/// A store whose next [failures] calls to store an incoming message fail.
class FailingStore extends MemoryChatStore {
  int failures = 0;

  @override
  Future<bool> addIncoming(ConversationId id, IncomingMessage message, {required String title, Uint8List? hops, double? snr, int? rssi, String? radio}) {
    if (failures > 0) {
      failures--;
      throw StateError('the disk is full');
    }
    return super.addIncoming(id, message, title: title);
  }
}

/// A store on a full phone: no setting can be saved.
class FullStore extends MemoryChatStore {
  bool full = false;

  @override
  Future<void> putSetting(String key, String? value) {
    if (full) throw StateError('the disk is full');
    return super.putSetting(key, value);
  }
}

/// A store that waits for [gate] before it stores an incoming message, when that is set.
class GatedStore extends MemoryChatStore {
  Completer<void>? gate;

  @override
  Future<bool> addIncoming(ConversationId id, IncomingMessage message, {required String title, Uint8List? hops, double? snr, int? rssi, String? radio}) async {
    await gate?.future;
    return super.addIncoming(id, message, title: title, radio: radio);
  }
}

/// A link whose radio does not answer yet: it stays on its way.
class _OpeningLink extends ScriptedLink {
  @override
  Future<void> open() async => setState(LinkState.connecting);
}

/// A link that says when it is opened and closed, and can take its time to close.
class LoggedLink extends ScriptedLink {
  LoggedLink(this.name, this.log);

  final String name;
  final List<String> log;

  /// The phone answers a close first when this is done.
  Completer<void>? closing;

  @override
  Future<void> open() {
    log.add('$name opens');
    return super.open();
  }

  @override
  Future<void> close() async {
    log.add('$name closes');
    await closing?.future;
    await super.close();
  }
}

/// A store that takes its time to store an incoming message.
class SlowStore extends MemoryChatStore {
  @override
  Future<bool> addIncoming(
    ConversationId id,
    IncomingMessage message, {
    required String title,
    Uint8List? hops,
    double? snr,
    int? rssi,
    String? radio,
  }) async {
    await pumpEventQueue();
    return super.addIncoming(id, message, title: title, radio: radio);
  }
}

void main() {
  test('"Disconnect" lets the radio go also when the phone cannot save it', () async {
    final store = FullStore();
    final b = await bench(store: store);
    store.full = true;
    await expectLater(b.app.disconnect(), throwsStateError);
    expect(b.app.status.link, LinkState.off);
    expect(b.app.status.heldByYou, isTrue);
  });

  test('"Connect" opens the link also when the phone cannot save that it is wanted again', () async {
    final store = FullStore();
    final b = await bench(store: store);
    await b.app.disconnect();
    store.full = true;
    expect(await b.app.connect(), isTrue);
    expect(b.app.status.link, LinkState.connected);
    expect(b.app.heldByYou, isFalse);
    expect(await store.setting(AppState.heldKey), 'on', reason: 'what the phone could save last');
  });

  group('opening', () {
    test('sends nothing, and the status says: link off, radio not started', () async {
      final b = await bench(connect: false);
      expect(b.link.sent, isEmpty);
      expect(b.app.status.link, LinkState.off);
      expect(b.app.status.radioName, isNull);
      expect(b.app.status.isStarted, isFalse);
      expect(b.app.status.scope, const ScopeChoice(null, ScopeSource.none));
    });

    test('settles the messages the last run left unfinished', () async {
      final store = MemoryChatStore();
      await store.addOutgoing(
        adaId,
        const OutgoingMessage(id: 1, channelIndex: null, text: 'gammal', senderTime: 1, state: DeliveryState.sent, attempts: 1),
        title: 'Ada',
      );
      final b = await bench(store: store);
      expect((await store.messages(adaId)).single.state, DeliveryState.notConfirmed);
      // The new outbox's first message has the old one's id, and is a message of its own.
      b.app.sendDirect(ada, 'ny');
      await b.settle();
      expect((await store.messages(adaId)).map((m) => '${m.text} ${m.state!.name}'), ['gammal notConfirmed', 'ny sent']);
    });

    test("gives the scope controller the owner's saved choice before the radio can be given a scope", () async {
      final store = MemoryChatStore();
      await store.saveOwnerScope(OwnerScope.named('se-jkp'));
      final b = await bench(store: store, country: 'SE');
      expect(b.app.ownerScope, OwnerScope.named('se-jkp'));
      expect(b.link.sent.where((f) => f[0] == cmdSetScope), [setScope('se-jkp')]);
      expect(b.app.status.scope, const ScopeChoice('se-jkp', ScopeSource.chosen));
    });

    test("the phone's country reaches the scope engine", () async {
      final b = await bench(country: 'SE');
      expect(b.app.status.scope, const ScopeChoice('se', ScopeSource.country));
      expect(b.link.sent.where((f) => f[0] == cmdSetScope), [setScope('se')]);
    });

    test('on a link that is connected already, starts the session', () async {
      final link = ScriptedLink()..onSend = Radio().answer;
      await link.open();
      final app = await AppState.open(link, MemoryChatStore(), now: () => phoneTime, newTimer: FakeTimers().call);
      expect(app.session.isStarted, isTrue);
      expect(app.status.radioName, 'Räven');
    });
  });

  group('a lou radio', () {
    const louLine = 'lou=1 chip=nrf52 has=power,lowbatt,region,block,privacy,sos,quiet,resend,usb power=off held=- region=learning lowbatt=3300';

    test('a stock radio is asked nothing on its console, and the retries stay here', () async {
      final b = await bench();
      expect(b.radio.consoleLines, isEmpty);
      expect(b.app.lou, isNull);
      expect(b.app.outbox.radioResends, isFalse);
    });

    test('is asked what it has, told to try again twice, and the outbox stops its own retry', () async {
      final radio = Radio(version: 'v1.19.0-lou-22')..console = {'lou': louLine, 'set resend 2': '> 2'};
      final b = await bench(radio: radio);
      expect(radio.consoleLines.take(2), ['lou', 'set resend 2']);
      expect(b.app.lou!.has, contains('sos'));
      expect(b.app.lou!.chip, 'nrf52');
      expect(b.app.outbox.radioResends, isTrue);
    });

    test('that does not have resends is not told to, and the retries stay here', () async {
      final radio = Radio(version: 'v1.19.0-lou-22')..console = {'lou': 'lou=1 chip=esp32 has=power,lowbatt power=off held=- region=off lowbatt=0'};
      final b = await bench(radio: radio);
      expect(radio.consoleLines.first, 'lou');
      expect(radio.consoleLines, isNot(contains('set resend 2')));
      expect(b.app.lou, isNotNull);
      expect(b.app.outbox.radioResends, isFalse);
    });

    test('that refuses the setting, or answers another number, keeps the retries here', () async {
      for (final answer in ['Error, use 0 to 5', '> 0', '> 3']) {
        final radio = Radio(version: 'v1.19.0-lou-22')..console = {'lou': louLine, 'set resend 2': answer};
        final b = await bench(radio: radio);
        expect(b.app.outbox.radioResends, isFalse, reason: answer);
      }
    });

    test('after it, a stock radio on the same link gets the retries from here again', () async {
      final radio = Radio(version: 'v1.19.0-lou-22')..console = {'lou': louLine, 'set resend 2': '> 2'};
      final b = await bench(radio: radio);
      expect(b.app.outbox.radioResends, isTrue);
      b.link.drop();
      await b.settle();
      b.link.onSend = Radio().answer;
      await b.link.open();
      await b.settle();
      expect(b.app.lou, isNull);
      expect(b.app.outbox.radioResends, isFalse);
    });

    test('has its settings read once at the start, the parts it has and no others', () async {
      final radio = Radio(version: 'v1.19.0-lou-22')
        ..console = {
          'lou': 'lou=1 chip=nrf52 has=power,privacy power=recommended held=- region=learning lowbatt=0',
          'power': 'profile=recommended idle=0 gps=0 lna.off=0 rx=on',
          'get pos.round': '> 500 m',
        };
      final b = await bench(radio: radio);
      expect(b.app.louSettings!.power!.profile, 'recommended');
      expect(b.app.louSettings!.rounding, 500);
      expect(radio.consoleLines, ['lou', 'power', 'get pos.round', 'lou']);
    });

    test('has its battery read again every five minutes, so the warning comes when it gets low', () async {
      final radio = Radio(version: 'v1.19.0-lou-22')
        ..console = {
          'lou': 'lou=1 chip=nrf52 has=lowbatt power=off held=- region=learning lowbatt=3300',
          'get lowbatt': '> 3300 mV (battery 3900 mV, warn from 3500 mV)',
        };
      final b = await bench(radio: radio);
      expect(b.app.louSettings!.batteryLow, isFalse);
      radio.console['get lowbatt'] = '> 3300 mV (battery 3450 mV, warn from 3500 mV)';
      await b.pass(const Duration(minutes: 4, seconds: 59));
      expect(b.app.louSettings!.batteryLow, isFalse, reason: 'not read again yet');
      await b.pass(const Duration(seconds: 1));
      expect(b.app.louSettings!.batteryNow, 3450);
      expect(b.app.louSettings!.batteryLow, isTrue);
      radio.console['get lowbatt'] = '> 3300 mV (battery 3950 mV, warn from 3500 mV)';
      await b.pass(const Duration(minutes: 5));
      expect(b.app.louSettings!.batteryLow, isFalse, reason: 'charged again: read every five minutes, not once');
    });

    test('a stock radio has no such settings, and a lou radio\'s are gone when a stock one takes its place', () async {
      expect((await bench()).app.louSettings, isNull);
      final radio = Radio(version: 'v1.19.0-lou-22')..console = {'lou': louLine};
      final b = await bench(radio: radio);
      final settings = b.app.louSettings!;
      b.link.drop();
      await b.settle();
      b.link.onSend = Radio().answer;
      await b.link.open();
      await b.settle();
      expect(b.app.louSettings, isNull);
      var told = 0;
      settings.changed.listen((_) => told++, onDone: () => told = -1);
      await pumpEventQueue();
      expect(told, -1, reason: 'the old settings were put away');
    });

    test('says when the settings came, and when they went', () async {
      final radio = Radio(version: 'v1.19.0-lou-22')..console = {'lou': louLine};
      final b = await bench(radio: radio, connect: false);
      var told = 0;
      b.app.louChanged.listen((_) => told++);
      expect(await b.app.connect(), isTrue);
      await b.settle();
      expect(b.app.louSettings, isNotNull);
      expect(told, 1);
      b.link.drop();
      await b.settle();
      b.link.onSend = Radio().answer;
      await b.link.open();
      await b.settle();
      expect(told, 2);
    });

    test('that can send an alarm has the alarm group joined, once, and one that cannot is left as it is', () async {
      final radio = Radio(version: 'v1.19.0-lou-22')..console = {'lou': louLine};
      final b = await bench(radio: radio);
      expect(b.app.channels.inUse.map((c) => c.name), contains('#sos'));
      expect(b.count(cmdSetChannel), 1);
      b.link.drop();
      await b.settle();
      await b.link.open();
      await b.settle();
      expect(b.count(cmdSetChannel), 1, reason: 'the radio has the group now');
      final without = Radio(version: 'v1.19.0-lou-22')..console = {'lou': 'lou=1 chip=esp32 has=power power=off held=- region=off lowbatt=0'};
      final other = await bench(radio: without);
      expect(other.app.channels.inUse.map((c) => c.name), isNot(contains('#sos')));
      expect((await bench()).count(cmdSetChannel), 0, reason: 'a stock radio is given no group');
    });

    test('with a lou name in its version but a stock console is a stock radio', () async {
      final radio = Radio(version: 'v1.19.0-lou-22');
      final b = await bench(radio: radio);
      expect(radio.consoleLines, ['lou']);
      expect(b.app.lou, isNull);
      expect(b.app.outbox.radioResends, isFalse);
    });
  });

  group('connecting', () {
    test('starts the session once, then reads the contacts and the channels', () async {
      final b = await bench();
      expect(b.app.session.isStarted, isTrue);
      expect(b.count(cmdDeviceQuery), 1, reason: 'one start, though both connect and the link\'s state ask for it');
      expect(b.count(cmdGetContacts), 1);
      expect(b.app.contacts.contacts.map((c) => c.name), ['Ada']);
      expect(b.app.channels.inUse.map((c) => c.name), ['Public', '#prat']);
      final codes = b.link.sent.map((f) => f[0]).toList();
      expect(codes.indexOf(cmdGetContacts), greaterThan(codes.indexOf(cmdSetTime)));
      expect(codes.indexOf(cmdGetChannel), greaterThan(codes.indexOf(cmdGetContacts)));
    });

    test('a radio that does not answer: connect says false, and the status says not started', () async {
      final b = await bench(connect: false, radio: Radio()..silent = true);
      var answer = 'none';
      b.app.connect().then((started) => answer = '$started');
      await pumpEventQueue();
      expect(answer, 'none');
      await b.pass(const Duration(seconds: 6));
      expect(answer, 'false');
      expect(b.app.status.link, LinkState.connected);
      expect(b.app.status.isStarted, isFalse);
    });

    test('a link that cannot be opened: connect throws the link\'s fault', () async {
      final b = await bench(connect: false);
      b.link.refuseOpen = LinkFault.outOfRange;
      await expectLater(b.app.connect(), throwsA(isA<LinkException>()));
      await b.settle();
      expect(b.app.status.link, LinkState.off);
      expect(b.app.status.fault, LinkFault.outOfRange);
    });

    test('a link that comes back by itself gets the session started and the lists read again', () async {
      final b = await bench();
      b.link.drop();
      await b.settle();
      expect(b.app.status.isStarted, isFalse);
      b.radio.contacts.add(contactFrame(seed: 9, name: 'Bo'));
      await b.link.open();
      await b.settle();
      expect(b.app.session.isStarted, isTrue);
      expect(b.count(cmdDeviceQuery), 2);
      expect(b.app.contacts.contacts.map((c) => c.name), ['Ada', 'Bo']);
      expect(b.app.status.radioName, 'Räven');
    });

    test('a radio that fails on the contacts still gets its channels read', () async {
      final b = await bench(radio: Radio()..contactsAnswer = [[1, 9]]);
      expect(b.app.contacts.contacts, isEmpty);
      expect(b.app.channels.inUse, hasLength(2));
      expect(b.errors, isEmpty);
    });
  });

  group("the groups listed are the connected radio's (NEWCOMER-APP-44)", () {
    final publicId = ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(channelFrame(0, 'Public', secret: otherSecret))));

    /// A second radio, which has only Public.
    Radio onlyPublic() => Radio()..slots = {0: channelFrame(0, 'Public', secret: otherSecret)};

    Future<void> switchTo(Bench b, Radio radio) async {
      b.link.drop();
      await b.settle();
      b.link.onSend = radio.answer;
      await b.link.open();
      await b.settle();
    }

    test('before any radio, every group; then only the groups of the radio connected, back and forth', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store, connect: false);
      await store.addIncoming(pratId, IncomingMessage.parse(Uint8List.fromList(channelMessageFrame(channel: 2, text: 'Bo: hej'))), title: '#prat');
      expect(b.app.radioGroups, isNull);
      expect(b.app.lists(pratId, '#prat'), isTrue, reason: 'no radio has said what it has');
      await b.app.connect();
      await b.settle();
      expect(b.app.radioGroups, {publicId, pratId});
      await switchTo(b, onlyPublic());
      expect(b.app.radioGroups, {publicId});
      expect(b.app.lists(pratId, '#prat'), isFalse);
      expect(b.app.lists(publicId, 'Public'), isTrue);
      expect(b.app.lists(adaId, 'Ada'), isTrue, reason: 'people are not groups');
      expect(await b.texts(pratId), ['hej'], reason: "the other radio's group is kept");
      await switchTo(b, b.radio);
      expect(b.app.lists(pratId, '#prat'), isTrue);
      expect(await b.texts(pratId), ['hej']);
    });

    test('with no radio connected, the groups of the last radio, across a restart', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store, radio: onlyPublic());
      expect(await store.setting(AppState.radioGroupsKey), publicId.value);
      await b.app.dispose();
      final again = await bench(store: store, connect: false);
      expect(again.app.radioGroups, {publicId});
      expect(again.app.lists(pratId, '#prat'), isFalse);
      await again.app.connect();
      await again.settle();
      expect(again.app.lists(pratId, '#prat'), isTrue);
      expect((await store.setting(AppState.radioGroupsKey))!.split(' ').toSet(), {publicId.value, pratId.value});
    });

    test('a radio with no group lists none', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store, radio: Radio()..slots = {});
      expect(b.app.radioGroups, isEmpty);
      expect(await store.setting(AppState.radioGroupsKey), '');
      await b.app.dispose();
      final again = await bench(store: store, connect: false);
      expect(again.app.lists(publicId, 'Public'), isFalse);
    });
  });

  group('the phone keeps the groups and copies them to every radio it connects to (NEWCOMER-APP-55)', () {
    List<int> hashtag(int index, String name) => channelFrame(index, name, secret: hashtagSecret(name));
    ConversationId idOf(List<int> frame) => ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(frame)));
    final publicFrame = channelFrame(0, 'Public', secret: otherSecret);
    final testId = idOf(hashtag(1, '#test'));
    final fiskeId = idOf(hashtag(1, '#fiske'));

    /// The names the radio has in its slots, in slot order.
    List<String> names(Radio radio) => [
      for (final index in radio.slots.keys.toList()..sort())
        if (!ChannelSlot.parse(Uint8List.fromList(radio.slots[index]!)).isEmpty) ChannelSlot.parse(Uint8List.fromList(radio.slots[index]!)).name,
    ];

    /// The radio on the link is now [radio], as when the owner connects another one.
    Future<void> switchTo(Bench b, Radio radio) async {
      b.link.drop();
      await b.settle();
      b.link.onSend = radio.answer;
      await b.link.open();
      await b.settle();
    }

    /// "Add a group" with the name [name], as its screen does it: on the radio, then kept.
    Future<ConversationId> addGroup(Bench b, String name) async {
      final slot = await b.app.channels.joinHashtag(name);
      await b.store.keepConversation(ConversationId.channel(slot), title: slot.name);
      await b.settle();
      return ConversationId.channel(slot);
    }

    Future<Set<ConversationId>> kept(Bench b) async => {for (final c in await b.store.conversations()) c.id};

    test('the four steps: #test added on radio 1 is put on radio 2, and radio 2\'s own groups join the phone', () async {
      final radio1 = Radio()..slots = {0: publicFrame};
      final radio2 = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#fiske')};
      final b = await bench(radio: radio1);
      expect(await addGroup(b, '#test'), testId);
      expect(names(radio1), ['Public', '#test']);
      await switchTo(b, radio2);
      expect(names(radio2), ['Public', '#fiske', '#test'], reason: 'step 3: #test is written to a free place on radio 2');
      expect(radio2.slots[2]!.sublist(34, 50), hashtagSecret('#test'), reason: "the key worked out from the name, nothing kept");
      expect(b.app.channels.inUse.map((slot) => slot.name), contains('#test'));
      expect(b.app.lists(testId, '#test'), isTrue);
      expect(await kept(b), containsAll([testId, fiskeId]), reason: "step 4: radio 2's own group is on the phone");
      expect(b.app.lists(fiskeId, '#fiske'), isTrue);
      expect(b.app.groupsWithoutRoom, isEmpty);
      await switchTo(b, radio1);
      expect(names(radio1), ['Public', '#test', '#fiske'], reason: "radio 1 gets radio 2's group in turn");
    });

    test('a group the radio has already is not written again, and a used place is never written over', () async {
      final radio1 = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#test')};
      final b = await bench(radio: radio1);
      expect(await kept(b), contains(testId));
      final radio2 = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#fiske'), 2: hashtag(2, '#test')};
      final sentBefore = b.count(cmdSetChannel);
      await switchTo(b, radio2);
      expect(b.count(cmdSetChannel), sentBefore + 0);
      expect(names(radio2), ['Public', '#fiske', '#test']);
    });

    test('a full radio: nothing is written over, the groups that did not fit are named, latest message first', () async {
      final b = await bench(radio: Radio()..slots = {0: publicFrame});
      await addGroup(b, '#test');
      b.timers.elapse(const Duration(minutes: 1));
      await b.receive(channelMessageFrame(channel: 1, text: 'Bo: hej'));
      final ostId = await addGroup(b, '#ost');
      b.timers.elapse(const Duration(minutes: 1));
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: senare'));
      final full = Radio()
        ..slots = {
          0: publicFrame,
          1: hashtag(1, '#a'),
          2: hashtag(2, '#b'),
          3: channelFrame(3, 'Hemlig', secret: otherSecret.reversed.toList()),
        };
      final sentBefore = b.count(cmdSetChannel);
      await switchTo(b, full);
      expect(b.count(cmdSetChannel), sentBefore, reason: 'no place was free');
      expect(names(full), ['Public', '#a', '#b', 'Hemlig']);
      expect(b.app.groupsWithoutRoom, ['#ost', '#test']);
      expect(b.statuses.last.groupsWithoutRoom, ['#ost', '#test'], reason: 'the status says it');
      expect(b.app.lists(testId, '#test'), isTrue, reason: 'the phone lists it, though this radio has not got it');
      // The owner chooses: #ost is archived, so it is no longer put on radios.
      await b.store.setArchived(ostId, archived: true);
      await b.app.copyGroups();
      await b.settle();
      expect(b.app.groupsWithoutRoom, ['#test']);
      expect(b.statuses.last.groupsWithoutRoom, ['#test']);
      // Or a group is deleted to make room: its place takes the one that waited.
      final aId = idOf(hashtag(1, '#a'));
      await b.store.deleteConversation(aId);
      unawaited(b.app.forgetGroup(aId));
      await b.settle();
      expect(names(full), ['Public', '#test', '#b', 'Hemlig']);
      expect(b.app.groupsWithoutRoom, isEmpty);
    });

    test('a private group goes to another radio too; a # name whose key is not its name stays, and is listed only with its radio', () async {
      final hemlig = channelFrame(1, 'Hemlig', secret: otherSecret.reversed.toList());
      final hemligId = idOf(hemlig);
      final radio1 = Radio()..slots = {0: publicFrame, 1: hemlig, 2: channelFrame(2, '#prat', secret: secret)};
      final b = await bench(radio: radio1);
      expect(await kept(b), containsAll([hemligId, pratId]));
      final radio2 = Radio()..slots = {0: publicFrame};
      final sentBefore = b.count(cmdSetChannel);
      await switchTo(b, radio2);
      expect(b.count(cmdSetChannel), sentBefore + 1);
      expect(names(radio2), ['Public', 'Hemlig']);
      expect(b.app.lists(hemligId, 'Hemlig'), isTrue);
      expect(b.app.lists(pratId, '#prat'), isFalse);
      expect(AppState.copiesGroup(testId, '#test'), isTrue);
      expect(AppState.copiesGroup(testId, '#TEST'), isTrue, reason: 'a name the radio wrote in capitals is the same group');
      expect(AppState.copiesGroup(pratId, '#prat'), isFalse);
      expect(AppState.copiesGroup(adaId, '#test'), isFalse);
    });

    test('an archived group is not written to a radio, and is once it is brought back', () async {
      final b = await bench(radio: Radio()..slots = {0: publicFrame});
      await addGroup(b, '#test');
      await b.store.setArchived(testId, archived: true);
      final radio2 = Radio()..slots = {0: publicFrame};
      await switchTo(b, radio2);
      expect(names(radio2), ['Public']);
      expect(b.app.groupsWithoutRoom, isEmpty);
      await b.store.setArchived(testId, archived: false);
      await b.app.copyGroups();
      expect(names(radio2), ['Public', '#test']);
    });

    test('a group deleted while the groups are being copied stays deleted', () async {
      final radio = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#test'), 2: hashtag(2, '#gammal')};
      final b = await bench(radio: radio);
      expect(await kept(b), contains(testId));
      for (final name in ['#ny', '#sist']) {
        await b.store.keepConversation(idOf(hashtag(2, name)), title: name);
      }
      Future<void>? forgotten;
      radio.before = (f) {
        // The copy takes #gammal off the radio: that is when the owner deletes #test too. The groups
        // copied after it make the app look at the radio's groups again.
        if (f[0] == cmdSetChannel && forgotten == null) {
          forgotten = b.store.deleteConversation(testId).then((_) => b.app.forgetGroup(testId));
        }
        return null;
      };
      await b.store.deleteConversation(idOf(hashtag(2, '#gammal')));
      await b.app.forgetGroup(idOf(hashtag(2, '#gammal')));
      await forgotten;
      await b.settle();
      expect(names(radio), unorderedEquals(['Public', '#ny', '#sist']));
      expect(await kept(b), isNot(contains(testId)));
      expect(await b.store.setting(AppState.deletedGroupsKey), contains(testId.value));
    });

    test('a private group added again while another deleted one is taken off stays on the radio', () async {
      final first = channelFrame(1, 'Ett', secret: List.filled(16, 1)), second = channelFrame(2, 'Två', secret: List.filled(16, 2));
      final radio = Radio()..slots = {0: publicFrame, 1: first, 2: second};
      final b = await bench(radio: radio);
      await b.store.deleteConversation(idOf(first));
      await b.store.deleteConversation(idOf(second));
      Future<void>? added;
      radio.before = (f) {
        if (f[0] == cmdSetChannel) added ??= b.store.keepConversation(idOf(second), title: 'Två');
        return null;
      };
      await Future.wait([b.app.forgetGroup(idOf(first)), b.app.forgetGroup(idOf(second))]);
      await added;
      await b.settle();
      expect(names(radio), ['Public', 'Två']);
      expect(await kept(b), contains(idOf(second)));
      expect(await b.store.setting(AppState.deletedGroupsKey), idOf(first).value, reason: 'the other one is still to leave the owner\'s other radios');
    });

    test('a group deleted before its turn to be copied is not put on the radio', () async {
      final radio = Radio()..slots = {0: publicFrame};
      final b = await bench(radio: radio);
      const groups = ['#ny', '#sist'];
      for (final name in groups) {
        await b.store.keepConversation(idOf(hashtag(2, name)), title: name);
      }
      final written = <String>[];
      Future<void>? forgotten;
      radio.before = (f) {
        if (f[0] != cmdSetChannel) return null;
        written.add(utf8.decode(f.sublist(2, 34).takeWhile((byte) => byte != 0).toList()));
        final other = idOf(hashtag(2, groups.firstWhere((name) => name != written.first)));
        forgotten ??= b.store.deleteConversation(other).then((_) => b.app.forgetGroup(other));
        return null;
      };
      await b.app.copyGroups();
      await forgotten;
      await b.settle();
      expect(written, hasLength(1));
      expect(names(radio), ['Public', written.single]);
    });

    test('a group deleted in Stafett leaves the radio connected at once, the next radio at its connect, and comes back only when added again', () async {
      final radio1 = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#test')};
      final radio2 = Radio()..slots = {0: publicFrame, 2: hashtag(2, '#test')};
      final store = MemoryChatStore();
      final b = await bench(store: store, radio: radio1);
      expect(await kept(b), contains(testId));
      await store.deleteConversation(testId);
      await b.app.forgetGroup(testId);
      await b.settle();
      expect(names(radio1), ['Public'], reason: 'the radio connected loses it at once');
      expect(b.app.radioGroups, isNot(contains(testId)));
      expect(await store.setting(AppState.deletedGroupsKey), testId.value);
      await b.app.dispose();
      final again = await bench(store: store, radio: radio2);
      expect(names(radio2), ['Public'], reason: 'the next radio loses it at its connect, after a restart too');
      expect(await kept(again), isNot(contains(testId)), reason: 'auto-add does not bring it back');
      expect(again.app.channels.inUse.map((slot) => slot.name), ['Public']);
      await addGroup(again, '#test');
      final sentBefore = again.count(cmdSetChannel);
      await again.app.copyGroups();
      expect(again.count(cmdSetChannel), sentBefore, reason: 'nothing is taken off or written again');
      expect(names(radio2), ['Public', '#test'], reason: 'added again, it is no longer taken off');
      await switchTo(again, radio1);
      expect(names(radio1), ['Public', '#test'], reason: 'added again, it is put on radios again');
      expect(await store.setting(AppState.deletedGroupsKey), isNull);
    });

    test('a message sent again after its group was left never goes to the group that took its place', () async {
      final radio = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#test')};
      final b = await bench(radio: radio);
      List<int> places() => [for (final frame in b.link.sent) if (frame[0] == cmdSendChannel) frame[2]];
      final test = b.app.channels.inUse.last;
      b.app.sendChannel(test, 'hej');
      await b.settle();
      expect(places(), [1]);
      await b.store.deleteConversation(testId);
      await b.app.forgetGroup(testId);
      await b.app.channels.joinHashtag('#fiske');
      expect(names(radio), ['Public', '#fiske']);
      await b.pass(const Duration(seconds: 16));
      expect(places(), [1], reason: 'the radio no longer has #test');
    });

    test('a message sent again goes to the place its group has now', () async {
      final radio = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#test')};
      final b = await bench(radio: radio);
      final test = b.app.channels.inUse.last;
      b.app.sendChannel(test, 'hej');
      await b.settle();
      await b.app.channels.leave(test);
      await b.app.channels.joinHashtag('#fiske');
      await b.app.channels.joinHashtag('#test');
      await b.pass(const Duration(seconds: 16));
      expect([for (final frame in b.link.sent) if (frame[0] == cmdSendChannel) frame[2]], [1, 2]);
    });

    test('nothing is sent to a group while the radio is letting go of it', () async {
      final radio = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#test')};
      final b = await bench(radio: radio);
      final test = b.app.channels.inUse.last;
      final leaving = b.app.channels.leave(test);
      b.app.sendChannel(test, 'hej');
      await leaving;
      await b.settle();
      expect(b.count(cmdSendChannel), 0);
    });

    test('when the radio let go of a group and its answer was lost, nothing more is sent to the empty place', () async {
      final radio = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#test')};
      final b = await bench(radio: radio);
      List<int> places() => [for (final frame in b.link.sent) if (frame[0] == cmdSendChannel) frame[2]];
      final test = b.app.channels.inUse.last;
      b.app.sendChannel(test, 'hej');
      await b.settle();
      final answers = b.link.onSend!;
      b.link.onSend = (frame) {
        final answer = answers(frame);
        return frame[0] == cmdSetChannel ? const [] : answer;
      };
      final leaving = expectLater(b.app.channels.leave(test), throwsA(anything));
      await b.settle();
      await b.pass(const Duration(seconds: 6));
      await leaving;
      expect(names(radio), ['Public']);
      b.link.onSend = answers;
      await b.pass(const Duration(seconds: 16));
      await b.pass(const Duration(seconds: 16));
      expect(places(), [1]);
      final again = await b.app.channels.joinHashtag('#test');
      expect(names(radio), ['Public', '#test']);
      b.app.sendChannel(again, 'hej igen');
      await b.settle();
      expect(places(), [1, again.index]);
    });

    test('a message is not sent again through another radio, whatever that one has in the slot', () async {
      final radio1 = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#test')};
      final radio2 = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#fiske'), 2: hashtag(2, '#test')};
      final b = await bench(radio: radio1);
      b.app.sendChannel(b.app.channels.inUse.last, 'hej');
      await b.settle();
      b.link.drop();
      await b.settle();
      final self = selfInfoFrame()..[4] = 0xB0;
      // It answers the start, and then nothing about its groups until later.
      final held = <Uint8List>[];
      var slow = true;
      b.link.onSend = (frame) {
        if (frame[0] == cmdAppStart) return [self];
        if (slow && frame[0] == cmdGetChannel) {
          held.add(frame);
          return const [];
        }
        return radio2.answer(frame);
      };
      await b.link.open();
      await pumpEventQueue();
      List<int> places() => [for (final frame in b.link.sent) if (frame[0] == cmdSendChannel) frame[2]];
      expect(held, isNotEmpty);
      b.timers.elapse(const Duration(seconds: 4));
      await pumpEventQueue();
      expect(places(), [1], reason: 'only the first radio\'s');
      slow = false;
      for (final frame in held) {
        for (final answer in radio2.answer(frame)) {
          b.link.fromRadio(answer);
        }
      }
      await b.settle();
      await b.pass(const Duration(seconds: 12));
      expect(places(), [1]);
    });

    test('with "Auto-add groups" off, the radio keeps the groups the phone does not list', () async {
      final radio = Radio()..slots = {0: publicFrame, 1: hashtag(1, '#fiske')};
      final b = await bench(radio: radio, autoGroups: false);
      expect(await kept(b), isEmpty);
      expect(names(radio), ['Public', '#fiske']);
    });

    test('a person deleted is not a group: nothing is sent', () async {
      final b = await bench();
      final sentBefore = b.link.sent.length;
      await b.app.forgetGroup(adaId);
      await b.settle();
      expect(b.link.sent.length, sentBefore);
      expect(await b.store.setting(AppState.deletedGroupsKey), isNull);
    });
  });

  group('the Repeaters tab is off until switched on (NEWCOMER-APP-51)', () {
    final mastFrame = contactFrame(seed: 2, name: 'SE-JKG-Näset', type: 2);
    final mast = Contact.parse(Uint8List.fromList(mastFrame));
    Radio withMast() => Radio()..contacts = [contactFrame(seed: 1, name: 'Ada'), mastFrame];

    test('a new install: off, and kept off once the radio lists a repeater with no password remembered', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store, radio: withMast());
      expect(b.app.showsRepeaters, isFalse);
      expect(await store.setting(AppState.repeatersTabKey), 'off');
    });

    test('an owner from before, with a password remembered for a repeater the radio lists, has it on', () async {
      final store = MemoryChatStore();
      final secrets = MemorySecrets()..kept[adminPasswordName(mast)] = 'hemligt';
      final b = await bench(store: store, radio: withMast(), secrets: secrets);
      expect(b.app.showsRepeaters, isTrue);
      expect(await store.setting(AppState.repeatersTabKey), 'on');
    });

    test('a radio that lists people only decides nothing yet', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store);
      expect(b.app.showsRepeaters, isFalse);
      expect(await store.setting(AppState.repeatersTabKey), isNull);
    });

    test('a choice stays across a restart, and a remembered password does not undo it', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store, connect: false);
      await b.app.setShowsRepeaters(true);
      await b.app.dispose();
      final again = await bench(store: store, radio: withMast());
      expect(again.app.showsRepeaters, isTrue);
      await again.app.setShowsRepeaters(false);
      await again.app.dispose();
      final secrets = MemorySecrets()..kept[adminPasswordName(mast)] = 'hemligt';
      final third = await bench(store: store, radio: withMast(), secrets: secrets);
      expect(third.app.showsRepeaters, isFalse);
      expect(await store.setting(AppState.repeatersTabKey), 'off');
    });
  });

  group('"Auto-add groups" is on at first (NEWCOMER-APP-47)', () {
    final publicId = ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(channelFrame(0, 'Public', secret: otherSecret))));

    Future<Set<ConversationId>> kept(ChatStore store) async => {for (final c in await store.conversations()) c.id};

    test('with nothing kept, as in an install from before, it is on and every group on the radio is kept', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store);
      expect(b.app.autoAddChannels, isTrue);
      expect(await kept(store), {publicId, pratId});
    });

    test('switched off, it stays off after a restart, and the connect then keeps no group', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store, connect: false);
      await b.app.setAutoAddChannels(false);
      expect(await store.setting(AppState.autoChannelsKey), 'off');
      await b.app.dispose();
      final again = await bench(store: store);
      expect(again.app.autoAddChannels, isFalse);
      expect(await kept(store), isEmpty);
    });

    test('a group added on the radio meanwhile is kept at the next connect', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store);
      b.link.drop();
      await b.settle();
      b.radio.slots = {...b.radio.slots, 3: channelFrame(3, '#fiske', secret: List.filled(16, 7))};
      await b.link.open();
      await b.settle();
      final fiske = ConversationId.channel(b.app.channels.inUse.singleWhere((slot) => slot.name == '#fiske'));
      expect(await kept(store), {publicId, pratId, fiske});
    });
  });

  group('favourites (NEWCOMER-APP-49)', () {
    /// Ada with a path of two hops, a position, and the remote CLI allowed (0x10).
    List<int> adaFrame({int flags = 0x10}) => contactFrame(
      seed: 1,
      name: 'Ada',
      flags: flags,
      pathLength: 2,
      path: [0x4C, 0x5A],
      lat: 57782614,
      lon: 14161900,
      lastAdvert: 1700000050,
      lastModified: 1700000150,
    );

    Radio withAda({int flags = 0x10}) => Radio()..contacts = [adaFrame(flags: flags)];

    List<Uint8List> written(Bench b) => [for (final f in b.link.sent) if (f[0] == cmdAddUpdateContact) f];

    test('on the radio: the contact is given back with only the favourite bit set, and the list follows', () async {
      final b = await bench(radio: withAda());
      expect(b.app.isFavourite(adaId), isFalse);
      await b.app.setFavourite(adaId, on: true);
      await b.settle();
      final sent = written(b).single;
      final want = adaFrame(flags: 0x11);
      expect(sent.length, Contact.frameLength);
      expect(sent.sublist(1, 38), want.sublist(1, 38), reason: 'key, type, flags, path length and the path');
      expect(sent.sublist(100), want.sublist(100), reason: 'name, advert, position, last modified');
      expect(b.app.contacts.people.single.flags, 0x11);
      expect(b.app.isFavourite(adaId), isTrue);
      expect(await b.store.setting(AppState.favouritesKey), isNull, reason: 'the radio holds it');
    });

    test('cleared on the radio: only the favourite bit goes', () async {
      final b = await bench(radio: withAda(flags: 0x11));
      expect(b.app.isFavourite(adaId), isTrue);
      await b.app.setFavourite(adaId, on: false);
      await b.settle();
      expect(written(b).single[34], 0x10);
      expect(b.app.contacts.people.single.flags, 0x10);
      expect(b.app.isFavourite(adaId), isFalse);
    });

    test('a person not on the radio is a favourite on this phone only, across a restart; clearing takes it away', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store);
      await b.app.setFavourite(boId, on: true);
      expect(written(b), isEmpty, reason: 'nothing to write to');
      expect(b.app.isFavourite(boId), isTrue);
      expect(b.app.isFavourite(adaId), isFalse);
      expect(await store.setting(AppState.favouritesKey), boId.value);
      await b.app.dispose();
      final again = await bench(store: store, connect: false);
      expect(again.app.isFavourite(boId), isTrue);
      await again.app.setFavourite(boId, on: false);
      expect(again.app.isFavourite(boId), isFalse);
      expect(await store.setting(AppState.favouritesKey), isNull);
    });

    test('a radio that does not answer: the favourite is kept on this phone', () async {
      final b = await bench(radio: withAda());
      b.radio.silent = true;
      final setting = b.app.setFavourite(adaId, on: true);
      await pumpEventQueue();
      await b.pass(RadioSession.defaultTimeout * 2);
      await setting;
      expect(b.app.isFavourite(adaId), isTrue);
      expect(b.app.contacts.people.single.flags, 0x10);
      expect(await b.store.setting(AppState.favouritesKey), adaId.value);
    });

    test('People shows the favourites at first only when there is one; the owner\'s choice wins and is kept', () async {
      final store = MemoryChatStore();
      final b = await bench(store: store, radio: withAda());
      expect(b.app.showsFavourites, isFalse, reason: 'nobody chatted with goes out of view after an update');
      await b.app.setFavourite(adaId, on: true);
      expect(b.app.showsFavourites, isTrue);
      await b.app.setShowsFavourites(false);
      expect(b.app.showsFavourites, isFalse);
      expect(await store.setting(AppState.peopleViewKey), 'all');
      await b.app.dispose();
      final again = await bench(store: store, radio: withAda(flags: 0x11));
      expect(again.app.showsFavourites, isFalse);
      await again.app.setShowsFavourites(true);
      expect(again.app.showsFavourites, isTrue);
      await again.app.setFavourite(adaId, on: false);
      expect(again.app.showsFavourites, isTrue, reason: 'chosen, even with none');
    });

    test('a favourite on the radio counts only for a person', () async {
      final b = await bench(radio: Radio()..contacts = [contactFrame(seed: 1, name: 'Berget', type: 2, flags: 0x01)]);
      expect(b.app.showsFavourites, isFalse);
    });
  });

  group('the status', () {
    test('is said at every change, and only then', () async {
      final b = await bench(connect: false);
      expect(b.statuses, isEmpty);
      await b.app.connect();
      await b.settle();
      expect(b.statuses.map((s) => '${s.link.name} ${s.radioName}'), ['connected null', 'connected Räven']);

      await b.hear(announcement('jkp'));
      expect(b.statuses.last.scope, const ScopeChoice('jkp', ScopeSource.learned));
      expect(b.statuses, hasLength(3), reason: 'the repeater heard and the new scope are said together');
      expect(b.statuses.last.repeatersHeard, 1);
      await b.hear(announcement('jkp'));
      expect(b.statuses, hasLength(3), reason: 'nothing changed');

      b.link.drop(LinkFault.outOfRange);
      await b.settle();
      expect(b.statuses, hasLength(4));
      expect(b.statuses.last.link, LinkState.off);
      expect(b.statuses.last.fault, LinkFault.outOfRange);
      expect(b.statuses.last.radioName, isNull);
      expect(b.app.status, b.statuses.last);
    });

    test('has the radio\'s new name when it is changed here', () async {
      final b = await bench();
      await b.app.setRadioName('Grävling');
      await b.settle();
      expect(b.statuses.last.radioName, 'Grävling');
      expect(b.app.status.isStarted, isTrue);
    });

    test('two are equal when all four parts are', () {
      const a = AppStatus(link: LinkState.connected, fault: null, radioName: 'R', scope: ScopeChoice('se', ScopeSource.country));
      expect(a, const AppStatus(link: LinkState.connected, fault: null, radioName: 'R', scope: ScopeChoice('se', ScopeSource.country)));
      expect(a.hashCode, const AppStatus(link: LinkState.connected, fault: null, radioName: 'R', scope: ScopeChoice('se', ScopeSource.country)).hashCode);
      expect(a, isNot(const AppStatus(link: LinkState.off, fault: null, radioName: 'R', scope: ScopeChoice('se', ScopeSource.country))));
      expect(a, isNot(const AppStatus(link: LinkState.connected, fault: null, radioName: 'R', radiosHere: 2, scope: ScopeChoice('se', ScopeSource.country))));
      expect(a, isNot(const AppStatus(link: LinkState.connected, fault: LinkFault.other, radioName: 'R', scope: ScopeChoice('se', ScopeSource.country))));
      expect(a, isNot(const AppStatus(link: LinkState.connected, fault: null, radioName: 'S', scope: ScopeChoice('se', ScopeSource.country))));
      expect(a, isNot(const AppStatus(link: LinkState.connected, fault: null, radioName: 'R', scope: ScopeChoice('se', ScopeSource.learned))));
    });
  });

  group('incoming', () {
    test('a message keeps the path of the packet the radio reported just before it', () async {
      final b = await bench();
      final prat = b.app.channels.slots.firstWhere((s) => s.index == 2);
      await b.hear(heardFrame(snr: 24, rssi: 0xA6, type: 5, path: [0x4C, 0x5A], payload: [prat.hash, 1, 2, 3]));
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: via två', time: 1234, pathLength: 2));
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: ingen rapport', time: 1235, pathLength: 2));
      final kept = await b.store.messages(pratId);
      expect(kept[0].hops, [0x4C, 0x5A]);
      expect((kept[0].snr, kept[0].rssi), (6.0, -90), reason: 'how the radio heard the same packet');
      expect(kept[1].hops, isNull, reason: 'no packet was reported for it');
      expect((kept[1].snr, kept[1].rssi), (0.0, null), reason: 'the frame\'s own SNR; no packet, no RSSI');
    });

    test('with no packet matched, the SNR is the message frame\'s own and the RSSI stays unknown', () async {
      final b = await bench();
      await b.receive(channelMessageFrame(snr: -14, channel: 2, text: 'Bo: rakt', time: 1234, pathLength: 0));
      await b.receive(directFrame(snr: 22, seed: 1, text: 'hej', time: 77));
      await b.receive(channelMessageFrame(v3: false, channel: 2, text: 'Bo: gammal', time: 1235, pathLength: 0));
      final group = await b.store.messages(pratId);
      expect((group[0].snr, group[0].rssi), (-3.5, null));
      expect((group[1].snr, group[1].rssi), (null, null), reason: 'the older frame carries no SNR');
      final direct = (await b.store.messages(adaId)).single;
      expect((direct.snr, direct.rssi), (5.5, null));
    });

    test('when a packet is matched its SNR wins over the message frame\'s', () async {
      final b = await bench();
      final prat = b.app.channels.slots.firstWhere((s) => s.index == 2);
      await b.hear(heardFrame(snr: 24, rssi: 0xA6, type: 5, path: [0x4C, 0x5A], payload: [prat.hash, 1, 2, 3]));
      await b.receive(channelMessageFrame(snr: -40, channel: 2, text: 'Bo: via två', time: 1234, pathLength: 2));
      final kept = (await b.store.messages(pratId)).single;
      expect((kept.snr, kept.rssi), (6.0, -90));
    });

    test('a channel message goes to the conversation of the channel in its slot', () async {
      final b = await bench(autoGroups: false);
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: hallå', time: 1234));
      final conversation = (await b.store.conversations()).single;
      expect(conversation.id, pratId);
      expect(conversation.title, '#prat');
      expect(conversation.unread, 1);
      final message = (await b.store.messages(pratId)).single;
      expect(message.text, 'hallå');
      expect(message.senderName, 'Bo');
      expect(message.senderTime, 1234);
      expect(b.app.unplaced, 0);
    });

    test('a direct message goes to the conversation of the contact whose key starts with its 6 bytes', () async {
      final b = await bench(autoGroups: false);
      await b.receive(directFrame(seed: 1, text: 'hej', time: 77));
      final conversation = (await b.store.conversations()).single;
      expect(conversation.id, adaId);
      expect(conversation.title, 'Ada');
      expect((await b.store.messages(adaId)).single.text, 'hej');
      expect(b.count(cmdGetContacts), 1, reason: 'a known sender needs no second reading');
    });

    test('a message the radio hands over twice is stored once', () async {
      final b = await bench();
      await b.receive(directFrame(text: 'hej'));
      await b.receive(directFrame(text: 'hej'));
      expect(await b.texts(adaId), ['hej']);
      expect((await b.store.conversation(adaId))!.unread, 1);
    });

    test('a message keeps the key of the radio it came through or was sent with', () async {
      final b = await bench();
      await b.receive(directFrame(text: 'hej'));
      await b.receive(channelMessageFrame(channel: 2, text: 'Ada: hallå'));
      b.app.sendDirect(ada, 'svar');
      await b.settle();
      final own = ConversationId.contactKey(b.app.session.selfInfo!.publicKey).value.substring(2);
      expect((await b.store.messages(adaId)).map((m) => (m.text, m.radio)), [('hej', own), ('svar', own)]);
      expect((await b.store.messages(pratId)).single.radio, own);
    });

    test('a message whose turn at the store comes after the link is gone still has its radio', () async {
      final b = await bench(store: SlowStore());
      final own = ConversationId.contactKey(b.app.session.selfInfo!.publicKey).value.substring(2);
      b.app.inbox.messages.listen((_) => b.link.drop());
      await b.receive(directFrame(text: 'ett'));
      await b.settle();
      expect(b.app.session.selfInfo, isNull, reason: 'the radio is gone');
      expect((await b.store.messages(adaId)).map((m) => (m.text, m.radio)), [('ett', own)]);
    });

    test('a message the radio took but never answered for keeps that radio when the link goes', () async {
      final b = await bench();
      final own = ConversationId.contactKey(b.app.session.selfInfo!.publicKey).value.substring(2);
      b.radio.silent = true;
      b.app.sendDirect(ada, 'hej');
      await b.settle();
      b.link.drop();
      await b.settle();
      expect((await b.store.messages(adaId)).single.radio, own);
    });

    test('a message from someone who is not a contact keeps its radio too', () async {
      final b = await bench();
      final own = ConversationId.contactKey(b.app.session.selfInfo!.publicKey).value.substring(2);
      await b.receive(directFrame(seed: 9, text: 'från nio'));
      expect((await b.store.messages(boUnknown)).single.radio, own);
    });

    test('a group message is refused, not sent to another group, until a new radio\'s groups are read', () async {
      final b = await bench();
      final chat = Chat(b.app, pratId);
      expect(chat.refusal('hej'), isNull);
      b.link.drop();
      await b.settle();
      final self = selfInfoFrame();
      self[4] = 0xB0;
      b.radio.before = (f) => switch (f[0]) {
        cmdAppStart => [self],
        cmdGetChannel => [[1, 4]],
        _ => null,
      };
      await b.app.connect();
      await b.settle();
      expect(b.app.session.isStarted, isTrue);
      expect(b.app.groupsKnown, isFalse);
      expect(chat.send('hemligt'), SendRefusal.channelsUnread);
      await b.settle();
      expect(b.count(cmdSendChannel), 0);
      // The groups are read after all: the new radio has no such group, and then it has.
      b.radio
        ..slots = {}
        ..before = (f) => f[0] == cmdAppStart ? [self] : null;
      await b.app.channels.read();
      expect(b.app.groupsKnown, isTrue);
      expect(chat.send('hemligt'), SendRefusal.channelGone);
      b.radio.slots = {3: channelFrame(3, '#prat', secret: secret)};
      await b.app.channels.read();
      expect(chat.send('hej'), isNull);
      await b.settle();
      expect(b.count(cmdSendChannel), 1);
    });

    test('the groups are not known before the first reading, nor with no radio there, nor when the same radio is back, until they are read again', () async {
      final b = await bench(connect: false);
      expect(b.app.groupsKnown, isFalse);
      await b.app.connect();
      await b.settle();
      expect(b.app.groupsKnown, isTrue);
      b.link.drop();
      await b.settle();
      expect(b.app.groupsKnown, isFalse);
      b.radio.before = (f) => f[0] == cmdGetChannel ? [[1, 4]] : null;
      await b.app.connect();
      await b.settle();
      expect(b.app.groupsKnown, isFalse, reason: 'another phone can have changed them');
      expect(Chat(b.app, pratId).refusal('hej'), isNull, reason: 'the ones it had are used until then');
      b.radio.before = null;
      await b.app.channels.read();
      expect(b.app.groupsKnown, isTrue);
    });

    /// The link goes and comes back with a radio whose key starts with 0xB0. [slotTwo] is its slot 2.
    Future<void> another(Bench b, List<int> slotTwo) async {
      b.link.drop();
      await pumpEventQueue();
      final self = selfInfoFrame();
      self[4] = 0xB0;
      b.radio
        ..slots = {2: slotTwo}
        ..before = (f) => f[0] == cmdAppStart ? [self] : null;
      await b.app.connect();
    }

    test('a group message whose radio goes before its frame is handed on is kept, in its own group', () async {
      final link = HeldLink();
      final b = await bench(link: link);
      b.radio.waiting.add(channelMessageFrame(channel: 2, text: 'Ada: sista'));
      link.hold = Completer<void>();
      b.link.fromRadio([0x83]);
      await pumpEventQueue();
      expect(b.radio.waiting, isEmpty, reason: 'the radio has handed it over');
      b.link.drop();
      link.hold!.complete();
      await b.settle();
      expect(await b.texts(pratId), ['sista']);
      expect(b.app.unplaced, 0);
    });

    test('a group message still waiting for its turn when another radio comes is not put in that radio\'s group', () async {
      final radio = Radio()..waiting.add(channelMessageFrame(channel: 2, text: 'Ada: till prat'));
      // The first radio does not say which groups it has, so the message waits here.
      radio.before = (f) => f[0] == cmdGetChannel ? [[1, 4]] : null;
      final b = await bench(radio: radio, connect: false);
      unawaited(b.app.connect());
      await pumpEventQueue();
      expect(radio.waiting, isEmpty, reason: 'the radio has handed it over');
      await another(b, channelFrame(2, 'Hemlig', secret: otherSecret));
      await b.settle();
      expect(b.app.channels.inUse.single.name, 'Hemlig');
      for (final conversation in await b.store.conversations()) {
        expect(await b.store.messages(conversation.id), isEmpty, reason: conversation.title);
      }
      expect(b.app.unplaced, 1);
      // The first radio is back, with its own group in that slot.
      b.link.drop();
      await b.settle();
      b.radio
        ..slots = {2: channelFrame(2, '#prat', secret: secret)}
        ..before = null;
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), ['till prat']);
      expect((await b.store.messages(pratId)).single.radio, isNot(startsWith('b0')));
      expect(b.app.unplaced, 0);
    });

    /// A radio that hands [texts] over, as group messages in slot 2, one each time it is there, and goes
    /// each time before its groups are read.
    Future<Bench> goneTooSoon(List<String> texts, {ChatStore? store}) async {
      final radio = Radio()..before = (f) => f[0] == cmdGetChannel ? [[1, 4]] : null;
      final b = await bench(radio: radio, store: store, connect: false);
      for (final text in texts) {
        radio.waiting.add(channelMessageFrame(channel: 2, text: text, pathLength: 1));
        unawaited(b.app.connect());
        await pumpEventQueue();
        expect(radio.waiting, isEmpty, reason: 'the radio has handed it over');
        b.link.drop();
        await b.settle();
      }
      expect(b.app.unplaced, texts.length);
      return b;
    }

    test('group messages of a radio that went too soon are in their group when it is back, before the ones it brings then', () async {
      final b = await goneTooSoon(['Ada: ett', 'Ada: två']);
      b.radio
        ..before = null
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Ada: tre'));
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), ['ett', 'två', 'tre']);
      expect(b.app.unplaced, 0);
    });

    test('they go on waiting while the radio does not say which groups it has', () async {
      final b = await goneTooSoon(['Ada: ett']);
      b.radio.before = (f) => f[0] == cmdGetChannel ? [[1, 4]] : null;
      await b.app.connect();
      await b.settle();
      expect(b.app.unplaced, 1);
      b.radio.before = null;
      await b.app.channels.read();
      await b.settle();
      expect(await b.texts(pratId), ['ett']);
      expect(b.app.unplaced, 0);
    });

    test('those of a group deleted since are dropped, and are not put in the group that gets its slot', () async {
      final b = await goneTooSoon(['Ada: ett']);
      final fresh = ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(channelFrame(2, '#ny', secret: hashtagSecret('#ny')))));
      await b.store.keepConversation(fresh, title: '#ny');
      await b.app.forgetGroup(pratId);
      b.radio
        ..slots = {
          0: channelFrame(0, 'Public', secret: otherSecret),
          1: channelFrame(1, 'Ett', secret: List.filled(16, 1)),
          2: channelFrame(2, '#prat', secret: secret),
          3: channelFrame(3, 'Tre', secret: List.filled(16, 3)),
        }
        ..before = null
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Ada: två'));
      await b.app.connect();
      await b.settle();
      expect(b.app.channels.slots[2].name, '#ny', reason: 'the slot was given to the other group');
      expect(await b.texts(fresh), isEmpty);
      expect((await b.store.conversations()).map((c) => c.id), isNot(contains(pratId)), reason: 'it was deleted');
      expect(b.app.unplaced, 0);
    });

    test('no slot is given to another group while a message from the radio is still being stored', () async {
      final b = await bench(store: SlowStore(), connect: false);
      final fresh = ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(channelFrame(2, '#ny', secret: hashtagSecret('#ny')))));
      await b.store.keepConversation(fresh, title: '#ny');
      await b.app.forgetGroup(pratId);
      b.radio
        ..slots = {
          0: channelFrame(0, 'Public', secret: otherSecret),
          1: channelFrame(1, 'Ett', secret: List.filled(16, 1)),
          2: channelFrame(2, '#prat', secret: secret),
          3: channelFrame(3, 'Tre', secret: List.filled(16, 3)),
        }
        ..waiting.addAll([
          for (var i = 0; i < 5; i++) channelMessageFrame(channel: 1, text: 'Ada: $i', time: 100 + i),
          channelMessageFrame(channel: 2, text: 'Ada: privat'),
        ]);
      await b.app.connect();
      await b.settle();
      expect(b.app.channels.slots[2].name, '#ny');
      expect(await b.texts(fresh), isEmpty);
      expect(await b.texts(ConversationId.channel(b.app.channels.slots[1])), hasLength(5));
    });

    test('one whose turn comes when another radio\'s groups are read waits for its own radio', () async {
      final store = GatedStore();
      final b = await bench(store: store);
      final gate = store.gate = Completer<void>();
      b.radio.waiting.addAll([
        channelMessageFrame(channel: 2, text: 'Ada: ett'),
        channelMessageFrame(channel: 2, text: 'Ada: två', time: 1700000301),
      ]);
      b.link.fromRadio([0x83]);
      await pumpEventQueue();
      await another(b, channelFrame(2, 'Hemlig', secret: otherSecret));
      await pumpEventQueue();
      expect(b.app.groupsKnown, isTrue);
      gate.complete();
      await b.settle();
      expect(await b.texts(pratId), ['ett']);
      expect(b.app.unplaced, 1);
      b.link.drop();
      await b.settle();
      b.radio
        ..slots = {2: channelFrame(2, '#prat', secret: secret)}
        ..before = null;
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), ['ett', 'två']);
    });

    test('a slot that got another group while the app was away does not give its messages to the old one', () async {
      final b = await bench();
      b.link.drop();
      await b.settle();
      final fresh = channelFrame(2, 'Ny', secret: List.filled(16, 2));
      b.radio
        ..slots[2] = fresh
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Ada: hemligt'))
        ..before = (f) => f[0] == cmdGetContacts ? const [] : null;
      unawaited(b.app.connect());
      await pumpEventQueue();
      expect(b.radio.waiting, isEmpty);
      b.link.drop();
      await b.settle();
      b.radio.before = null;
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), isEmpty);
      expect(await b.texts(ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(fresh)))), ['hemligt']);
    });

    test('a message of the alarm group brings it back after it was deleted', () async {
      final frame = channelFrame(4, '#sos', secret: hashtagSecret('#sos'));
      final sosId = ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(frame)));
      final b = await bench();
      b.radio.slots[4] = frame;
      await b.app.channels.read();
      await b.settle();
      await b.store.deleteConversation(sosId);
      b.radio.waiting.add(channelMessageFrame(channel: 4, text: 'Ada: !SOS'));
      await b.app.forgetGroup(sosId);
      await b.settle();
      expect(await b.texts(sosId), ['!SOS']);
    });

    test('a group deleted and added again gets its messages', () async {
      final b = await goneTooSoon(['Ada: ett']);
      await b.app.forgetGroup(pratId);
      await b.store.keepConversation(pratId, title: '#prat');
      b.radio.before = null;
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), ['ett']);
    });

    test('one that waited does not take the path of a packet heard later', () async {
      final b = await goneTooSoon(['Ada: ett']);
      b.radio.before = (f) => f[0] == cmdGetChannel ? [[1, 4]] : null;
      await b.app.connect();
      await b.settle();
      await b.hear(heardFrame(snr: 24, rssi: 0xA6, type: 5, payload: [prat.hash, 1, 2, 3]));
      b.radio.before = null;
      await b.app.channels.read();
      await b.settle();
      expect((await b.store.messages(pratId)).single.rssi, isNull);
      await b.receive(channelMessageFrame(channel: 2, text: 'Ada: två', time: 1235, pathLength: 1));
      expect((await b.store.messages(pratId)).last.rssi, -90);
    });

    test('one that cannot be stored is told of and counted, and the others are kept', () async {
      final store = FailingStore();
      final b = await goneTooSoon(['Ada: ett', 'Ada: två'], store: store);
      final errors = <Object>[];
      b.app.errors.listen(errors.add);
      store.failures = 1;
      b.radio
        ..before = null
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Ada: tre'));
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), ['två', 'tre']);
      expect(errors, hasLength(1));
      expect(b.app.unplaced, 1);
    });

    test('the rest wait again when another radio is started while they are being placed', () async {
      final store = GatedStore();
      final b = await goneTooSoon(['Ada: ett', 'Ada: två'], store: store);
      final gate = store.gate = Completer<void>();
      b.radio.before = null;
      await b.app.connect();
      await pumpEventQueue();
      await another(b, channelFrame(2, 'Hemlig', secret: otherSecret));
      gate.complete();
      await b.settle();
      expect(await b.texts(pratId), ['ett']);
      expect(b.app.unplaced, 1);
      b.link.drop();
      await b.settle();
      b.radio
        ..slots = {2: channelFrame(2, '#prat', secret: secret)}
        ..before = null;
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), ['ett', 'två']);
      expect(b.app.unplaced, 0);
    });

    test('a message in a group added from another phone waits, though the radio\'s groups were read an hour ago', () async {
      final b = await bench();
      b.link.drop();
      await b.settle();
      b.radio
        ..slots[3] = channelFrame(3, 'Ny', secret: List.filled(16, 3))
        ..waiting.add(channelMessageFrame(channel: 3, text: 'Ada: hej'))
        ..before = (f) => f[0] == cmdGetContacts ? const [] : null;
      unawaited(b.app.connect());
      await pumpEventQueue();
      expect(b.radio.waiting, isEmpty);
      b.link.drop();
      await b.settle();
      expect(b.app.unplaced, 1);
      b.radio.before = null;
      await b.app.connect();
      await b.settle();
      expect(await b.texts(ConversationId.channel(b.app.channels.slots[3])), ['hej']);
      expect(b.app.unplaced, 0);
    });

    test('one whose slot turns out empty is counted as not kept, and does not wait again', () async {
      final b = await goneTooSoon(['Ada: ett']);
      b.radio
        ..slots = {}
        ..before = null;
      await b.app.connect();
      await b.settle();
      expect(b.app.unplaced, 1);
      b.radio.slots = {2: channelFrame(2, '#prat', secret: secret)};
      await b.app.channels.read();
      await b.settle();
      expect(await b.texts(pratId), isEmpty);
      expect(b.app.unplaced, 1);
    });

    test('a group message of a radio that goes before its groups are read is not put in the last radio\'s group', () async {
      final b = await bench();
      b.link.drop();
      await b.settle();
      final self = selfInfoFrame();
      self[4] = 0xB0;
      // The second radio hands a message over and does not say which groups it has.
      b.radio
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Bo: hos två'))
        ..before = (f) => switch (f[0]) {
          cmdAppStart => [self],
          cmdGetChannel => [[1, 4]],
          _ => null,
        };
      unawaited(b.app.connect());
      await pumpEventQueue();
      expect(b.radio.waiting, isEmpty, reason: 'the radio has handed it over');
      b.link.drop();
      await b.settle();
      expect(await b.texts(pratId), isEmpty);
      expect(b.app.unplaced, 1);
    });

    test('a group message of the new radio is put in its own group, not in the one the old radio had in that slot', () async {
      final b = await bench();
      await another(b, channelFrame(2, 'Hemlig', secret: otherSecret));
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: hos två'));
      expect(await b.texts(pratId), isEmpty);
      expect(await b.texts(ConversationId.channel(b.app.channels.inUse.single)), ['hos två']);
    });

    test('a message written with no radio there has none', () async {
      final b = await bench();
      b.link.drop();
      await b.settle();
      b.app.sendDirect(ada, 'hej');
      await b.settle();
      expect((await b.store.messages(adaId)).single.radio, isNull);
    });

    test('messages that waited on the radio are placed after the lists of that start are read', () async {
      final radio = Radio()
        ..waiting.addAll([
          directFrame(seed: 1, text: 'ett'),
          channelMessageFrame(channel: 2, text: 'Ada: två'),
          directFrame(seed: 1, text: 'tre', time: 1700000201),
        ]);
      final b = await bench(radio: radio, autoGroups: false);
      expect(await b.texts(adaId), ['ett', 'tre']);
      expect(await b.texts(pratId), ['två']);
      expect((await b.store.conversations()).map((c) => c.id), unorderedEquals([adaId, pratId]));
      expect(b.count(cmdGetContacts), 1);
      expect(b.count(cmdGetChannel), 5, reason: 'slots 0 to 3 and the refusal, once');
      expect(b.app.unplaced, 0);
    });

    test('messages are stored in the order the radio gave them, also when one needs a second reading', () async {
      final b = await bench();
      b.radio.contacts.add(contactFrame(seed: 9, name: 'Bo'));
      b.radio.waiting.addAll([
        directFrame(seed: 9, text: 'från Bo'),
        directFrame(seed: 1, text: 'från Ada'),
        channelMessageFrame(channel: 2, text: 'Ada: på kanalen'),
      ]);
      b.link.fromRadio([0x83]);
      await b.settle();
      final all = [...await b.store.messages(boId), ...await b.store.messages(adaId), ...await b.store.messages(pratId)];
      all.sort((x, y) => x.id.compareTo(y.id));
      expect(all.map((m) => m.text), ['från Bo', 'från Ada', 'på kanalen']);
    });

    test('a channel message in a slot not known makes the channels be read once more', () async {
      final b = await bench(autoGroups: false);
      b.radio.slots[3] = channelFrame(3, 'Nytt', secret: List.filled(16, 7));
      await b.receive(channelMessageFrame(channel: 3, text: 'Ada: hej'));
      expect(b.count(cmdGetChannel), 10);
      final conversation = (await b.store.conversations()).single;
      expect(conversation.title, 'Nytt');
      expect(conversation.id, ConversationId.channel(b.app.channels.slots[3]));
      expect(b.app.unplaced, 0);
    });

    for (final at in [0, 1, 2]) {
      test('the first start cut off when group $at is asked for: the messages are still in the radio, and come at the next', () async {
        final radio = Radio()..waiting.addAll([channelMessageFrame(channel: 2, text: 'Ada: på kanalen'), directFrame(text: 'till dig')]);
        final b = await bench(radio: radio, connect: false, autoGroups: false);
        radio.before = (f) {
          if (f[0] != cmdGetChannel || f[1] != at) return null;
          b.link.drop();
          return const [];
        };
        await b.app.connect();
        await b.settle();
        expect((radio.waiting.length, b.app.unplaced), (2, 0));
        radio.before = null;
        await b.app.connect();
        await b.settle();
        expect(await b.texts(pratId), ['på kanalen']);
        expect(await b.texts(adaId), ['till dig']);
        expect((radio.waiting.length, b.app.unplaced), (0, 0));
      });
    }

    for (final lost in [1, 2]) {
      test('$lost of the answers about the groups lost at the first start: ${lost == 1 ? 'they are read again before' : 'then'} the messages come', () async {
        final radio = Radio()..waiting.addAll([channelMessageFrame(channel: 2, text: 'Ada: på kanalen'), directFrame(text: 'till dig')]);
        final b = await bench(radio: radio, connect: false, autoGroups: false);
        var left = lost;
        radio.before = (f) => f[0] == cmdGetChannel && f[1] == 1 && left-- > 0 ? const [] : null;
        await b.app.connect();
        for (var i = 0; i < 40; i++) {
          await pumpEventQueue();
          b.timers.elapse(const Duration(seconds: 1));
        }
        await b.settle();
        final sent = b.link.sent.map((f) => f[0]).toList();
        final before = sent.sublist(0, sent.indexOf(cmdNextMessage)).where((code) => code == cmdGetChannel).length;
        // Two questions until the lost answer each time, five in a whole reading.
        expect(before, lost == 1 ? 2 + 5 : inInclusiveRange(2 + 2, 2 + 2 + 4), reason: 'not after a third whole reading');
        expect(await b.texts(pratId), ['på kanalen']);
        expect(await b.texts(adaId), ['till dig']);
      });
    }

    test('"contacts full" while the groups are read lets no message out before them', () async {
      final radio = Radio()..waiting.add(channelMessageFrame(channel: 2, text: 'Ada: på kanalen'));
      final b = await bench(radio: radio, connect: false, autoGroups: false);
      radio.before = (f) {
        if (f[0] != cmdGetChannel) return null;
        // 0x90: "contacts full".
        if (f[1] == 0) return [[0x90], radio.slots[0]!];
        b.link.drop();
        return const [];
      };
      await b.app.connect();
      await b.settle();
      expect((radio.waiting.length, b.app.unplaced), (1, 0));
      radio.before = null;
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), ['på kanalen']);
    });

    test('groups that cannot be read hold no message to the owner back', () async {
      // [1, 1]: the radio refuses.
      final radio = Radio()..waiting.add(directFrame(text: 'till dig'));
      final b = await bench(radio: radio, connect: false, autoGroups: false);
      radio.before = (f) => f[0] == cmdGetChannel ? [[1, 1]] : null;
      await b.app.connect();
      await b.settle();
      await b.receive(directFrame(text: 'och en till', time: 1700000300));
      expect(await b.texts(adaId), ['till dig', 'och en till']);
    });

    test('at a later start the messages do not wait for the groups', () async {
      final b = await bench(autoGroups: false);
      b.link.drop();
      await b.settle();
      b.link.sent.clear();
      await b.app.connect();
      await b.settle();
      final codes = b.link.sent.map((f) => f[0]).toList();
      expect(codes.indexOf(cmdNextMessage), lessThan(codes.indexOf(cmdGetChannel)));
    });

    /// A radio with room for one group more than Public: #prat is in its last slot.
    Radio full() => Radio()
      ..slots[1] = channelFrame(1, 'Ett', secret: List.filled(16, 5))
      ..slots[3] = channelFrame(3, 'Tre', secret: List.filled(16, 6));

    test('a message that waits in the radio while its group gives its place to another is not put in that one', () async {
      final b = await bench(radio: full(), autoGroups: false);
      final prat = b.app.channels.slots[2];
      // It came after the last question to the radio, and the radio has not told of it.
      b.radio.waiting.add(channelMessageFrame(channel: 2, text: 'Bo: till prat'));
      await b.app.channels.leave(prat);
      final ny = await b.app.channels.joinHashtag('#ny');
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: till ny', time: 1700000300));
      expect(ny.index, 2);
      expect(await b.texts(ConversationId.channel(ny)), ['till ny']);
      expect(await b.texts(pratId), isEmpty);
      expect(b.app.unplaced, 1);
      expect(b.errors, isEmpty);
    });

    test('a message that waits for its turn at the store stays with the group it came to', () async {
      final b = await bench(radio: full(), autoGroups: false);
      final prat = b.app.channels.slots[2];
      b.radio.waiting.add(channelMessageFrame(channel: 2, text: 'Bo: till prat'));
      final came = b.app.inbox.drain(), left = b.app.channels.leave(prat), ny = b.app.channels.joinHashtag('#ny');
      await Future.wait([came, left, ny]);
      await b.settle();
      expect(await b.texts(ConversationId.channel(await ny)), isEmpty);
    });

    test('a group is not joined when the radio fails while its waiting messages are taken', () async {
      final b = await bench(radio: full(), autoGroups: false);
      await b.app.channels.leave(b.app.channels.slots[2]);
      final sets = b.count(cmdSetChannel);
      b.radio.before = (f) => f[0] == cmdNextMessage ? [[1, 1]] : null;
      await expectLater(b.app.channels.joinHashtag('#ny'), throwsA(isA<RadioRefused>()));
      expect(b.count(cmdSetChannel), sets);
      b.radio.before = null;
      expect((await b.app.channels.joinHashtag('#ny')).index, 2);
    });

    test('a message the radio has let go of is stored before "Disconnect" closes the link, and the rest come later', () async {
      final b = await bench();
      b.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      b.link.fromRadio([0x83]);
      await pumpEventQueue();
      final asked = b.count(cmdNextMessage);
      final closing = b.app.disconnect();
      await pumpEventQueue();
      expect(b.link.state, LinkState.connected, reason: 'the answer is on its way');
      b.link.fromRadio(channelMessageFrame(channel: 2, text: 'Bo: ett', time: 1700000300));
      await closing;
      await b.settle();
      expect((b.link.state, b.count(cmdNextMessage)), (LinkState.off, asked));
      expect(await b.texts(pratId), ['ett']);
      b.radio
        ..before = null
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Bo: två', time: 1700000301));
      await b.app.connect();
      await b.settle();
      expect(await b.texts(pratId), ['ett', 'två']);
      expect(b.errors, isEmpty);
    });

    test('"Connect" while "Disconnect" still waits comes after it', () async {
      final b = await bench();
      final seen = <LinkState>[];
      b.link.states.listen(seen.add);
      b.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      b.link.fromRadio([0x83]);
      await pumpEventQueue();
      final closing = b.app.disconnect();
      await pumpEventQueue();
      final starter = StartConnect(b.app, timer: b.timers.call)..start();
      expect(b.app.heldByYou, isFalse);
      b.radio.before = null;
      b.link.fromRadio(channelMessageFrame(channel: 2, text: 'Bo: ett', time: 1700000300));
      await closing;
      await b.settle();
      expect((b.link.state, b.app.session.isStarted, starter.trying), (LinkState.connected, true, false));
      expect(seen, [LinkState.off, LinkState.connecting, LinkState.connected]);
      starter.stop();
    });

    test('"Connect" and then "Disconnect" again while the first one waits ends disconnected', () async {
      final b = await bench();
      final seen = <LinkState>[];
      b.link.states.listen(seen.add);
      b.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      b.link.fromRadio([0x83]);
      await pumpEventQueue();
      final closing = b.app.disconnect();
      await pumpEventQueue();
      final connecting = b.app.connect();
      final again = b.app.disconnect();
      b.link.fromRadio(channelMessageFrame(channel: 2, text: 'Bo: ett', time: 1700000300));
      await Future.wait([closing, again]);
      expect(await connecting, isFalse);
      await b.settle();
      expect((b.link.state, b.app.heldByYou), (LinkState.off, true));
      expect(seen, [LinkState.off]);
    });

    for (final first in [0, 1]) {
      test('"Connect" waits for two "Disconnect" that overlap, the one that ends first being number $first', () async {
        final link = SlowlyClosed();
        final b = await bench(link: link);
        final leaving = [b.app.disconnect(), b.app.disconnect()];
        await pumpEventQueue();
        final connecting = b.app.connect();
        await pumpEventQueue();
        link.closing[first].complete();
        await pumpEventQueue();
        expect((link.state, b.app.isLeaving), (LinkState.off, true));
        link.closing[1 - first].complete();
        await Future.wait(leaving);
        expect(await connecting, isTrue);
        await b.settle();
        expect((link.state, b.app.isLeaving), (LinkState.connected, false));
      });
    }

    test('"Connect" works after a "Disconnect" the phone could not save', () async {
      final store = FullStore();
      final b = await bench(store: store);
      b.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      b.link.fromRadio([0x83]);
      await pumpEventQueue();
      store.full = true;
      final closing = expectLater(b.app.disconnect(), throwsStateError);
      final connecting = b.app.connect();
      await pumpEventQueue();
      expect(b.app.isLeaving, isTrue);
      store.full = false;
      b.radio.before = null;
      b.link.fromRadio(channelMessageFrame(channel: 2, text: 'Bo: ett', time: 1700000300));
      await closing;
      expect(await connecting, isTrue);
      expect((b.link.state, b.app.isLeaving), (LinkState.connected, false));
    });

    test('a radio that does not answer holds "Disconnect" up no longer than a question may take', () async {
      final b = await bench();
      b.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      b.link.fromRadio([0x83]);
      await pumpEventQueue();
      final closing = b.app.disconnect();
      await b.pass(RadioSession.defaultTimeout);
      await closing;
      expect(b.link.state, LinkState.off);
    });

    test('commands ahead of the question do not make "Disconnect" wait longer either', () async {
      final b = await bench();
      b.radio.before = (_) => const [];
      final ahead = expectLater(b.app.channels.read(), throwsA(isA<RadioException>()));
      b.link.fromRadio([0x83]);
      await pumpEventQueue();
      final closing = b.app.disconnect();
      await pumpEventQueue();
      await b.pass(RadioSession.defaultTimeout);
      await closing;
      expect(b.link.state, LinkState.off);
      await ahead;
    });

    test('a group is not written to a free slot while the radio is let go of: messages may wait there', () async {
      final b = await bench();
      b.radio.before = (f) => f[0] == cmdNextMessage ? const [] : null;
      final writes = b.count(cmdSetChannel);
      final join = expectLater(b.app.channels.joinHashtag('#ny'), throwsA(isA<RadioLinkLost>()));
      await pumpEventQueue();
      final closing = b.app.disconnect();
      await pumpEventQueue();
      b.link.fromRadio(channelMessageFrame(channel: 2, text: 'Bo: ett', time: 1700000300));
      await closing;
      await join;
      await b.settle();
      expect(b.count(cmdSetChannel), writes);
      expect(await b.texts(pratId), ['ett']);
    });

    test('a channel message whose slot is still empty or missing is counted and not kept', () async {
      final b = await bench(autoGroups: false);
      await b.receive(channelMessageFrame(channel: 3, text: 'Ada: tom plats'));
      await b.receive(channelMessageFrame(channel: 30, text: 'Ada: ingen plats'));
      expect(await b.store.conversations(), isEmpty);
      expect(b.app.unplaced, 2);
      expect(b.errors, isEmpty);
      await b.receive(channelMessageFrame(channel: 2, text: 'Ada: hej'));
      expect(await b.texts(pratId), ['hej'], reason: 'the next message is handled');
    });

    test('a sender not among the contacts makes the contacts be read once more', () async {
      final b = await bench(autoGroups: false);
      b.radio.contacts.add(contactFrame(seed: 9, name: 'Bo'));
      await b.receive(directFrame(seed: 9, text: 'hej'));
      expect(b.count(cmdGetContacts), 2);
      final conversation = (await b.store.conversations()).single;
      expect(conversation.id, boId);
      expect(conversation.title, 'Bo');
    });

    test('a sender the radio no longer has is kept by its 6 bytes, and merged when the contact is back', () async {
      final b = await bench(autoGroups: false);
      await b.receive(directFrame(seed: 9, text: 'ett', time: 1));
      await b.receive(directFrame(seed: 9, text: 'två', time: 2));
      expect(b.count(cmdGetContacts), 3, reason: 'one more reading for each such message');
      var conversation = (await b.store.conversations()).single;
      expect(conversation.id, boUnknown);
      expect(conversation.title, '090a0b0c0d0e');
      expect(conversation.unread, 2);

      // The radio hears Bo's advert and keeps the contact: push 0x80 with the key.
      b.radio.contacts.add(contactFrame(seed: 9, name: 'Bo'));
      await b.hear([0x80, ...key(9)]);
      conversation = (await b.store.conversations()).single;
      expect(conversation.id, boId);
      expect(conversation.title, 'Bo');
      expect(conversation.unread, 2);
      expect(await b.texts(boId), ['ett', 'två']);

      await b.receive(directFrame(seed: 9, text: 'tre', time: 3));
      expect(await b.texts(boId), ['ett', 'två', 'tre']);
      expect(await b.store.conversation(boUnknown), isNull);
    });

    test('a change of the contacts merges only the senders that are contacts now', () async {
      final b = await bench(autoGroups: false);
      await b.receive(directFrame(seed: 9, text: 'från nio'));
      await b.receive(directFrame(seed: 50, text: 'från femtio'));
      b.radio.contacts.add(contactFrame(seed: 50, name: 'Cesar'));
      await b.hear([0x80, ...key(50)]);
      final ids = (await b.store.conversations()).map((c) => c.id).toList();
      expect(ids, unorderedEquals([boUnknown, ConversationId.contactKey(key(50))]));
      expect(await b.texts(boUnknown), ['från nio']);
    });

    test('a store that fails is said on errors, and the next message is still stored', () async {
      final store = FailingStore();
      final b = await bench(store: store);
      store.failures = 1;
      await b.receive(directFrame(text: 'tappad'));
      expect(b.errors.single, isStateError);
      await b.receive(directFrame(text: 'kvar', time: 5));
      expect(await b.texts(adaId), ['kvar']);
      expect(b.errors, hasLength(1));
    });
  });

  group('outgoing', () {
    test('a channel message is stored in its channel\'s conversation and follows the outbox to "repeated"', () async {
      final b = await bench(autoGroups: false);
      final id = b.app.sendChannel(prat, 'hej');
      expect(id, 1);
      await pumpEventQueue();
      await b.app.settled;
      var message = (await b.store.messages(pratId)).single;
      expect(message.outgoing, isTrue);
      expect(message.text, 'hej');
      expect(message.state, DeliveryState.sent);
      expect(message.attempts, 1);
      final conversation = (await b.store.conversations()).single;
      expect(conversation.title, '#prat');
      expect(conversation.unread, 0);

      await b.hear(heardFrame(payload: [prat.hash, ...List.filled(18, 0x77)]));
      message = (await b.store.messages(pratId)).single;
      expect(message.state, DeliveryState.repeated);
      expect(b.count(cmdSendChannel), 1);
    });

    test('a channel message nobody repeats is sent once more and ends "not confirmed"', () async {
      final b = await bench();
      b.app.sendChannel(prat, 'hej');
      await b.settle();
      await b.pass(const Duration(seconds: 15));
      expect((await b.store.messages(pratId)).single.attempts, 2);
      await b.pass(const Duration(seconds: 15));
      final message = (await b.store.messages(pratId)).single;
      expect(message.state, DeliveryState.notConfirmed);
      expect(message.attempts, 2);
    });

    for (final (hops, state) in [(0, DeliveryState.heardNearby), (1, DeliveryState.notConfirmed), (0xFF, DeliveryState.notConfirmed)]) {
      test('a channel message nobody repeats, with an answer that came path length $hops: ${state.name}', () async {
        final b = await bench();
        b.app.sendChannel(prat, 'Ping');
        await b.settle();
        await b.receive(channelMessageFrame(channel: 2, text: 'Bo: pong!', pathLength: hops));
        await b.pass(const Duration(seconds: 15));
        await b.pass(const Duration(seconds: 15));
        expect((await b.store.messages(pratId)).firstWhere((m) => m.outgoing).state, state);
      });
    }

    test('one that belongs to no group says nothing about who is near', () async {
      final b = await bench();
      b.app.sendChannel(prat, 'Ping');
      await b.settle();
      await b.app.channels.leave(b.app.channels.slots[2]);
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: pong!', pathLength: 0));
      expect((await b.store.messages(pratId)).single.state, DeliveryState.sent);
    });

    test('a direct message is stored in the contact\'s conversation and follows the outbox to "delivered"', () async {
      final b = await bench();
      b.app.sendDirect(ada, 'hej Ada');
      await b.settle();
      var message = (await b.store.messages(adaId)).single;
      expect(message.state, DeliveryState.sent);
      expect((await b.store.conversation(adaId))!.title, 'Ada');
      await b.hear(confirmedFrame(7));
      message = (await b.store.messages(adaId)).single;
      expect(message.state, DeliveryState.delivered);
      expect(message.text, 'hej Ada');
    });

    test('each message follows its own reports', () async {
      final b = await bench();
      b.app.sendDirect(ada, 'ett');
      b.app.sendChannel(prat, 'hej');
      await b.settle();
      await b.hear(heardFrame(payload: [prat.hash, ...List.filled(18, 0x77)]));
      expect((await b.store.messages(adaId)).single.state, DeliveryState.sent);
      expect((await b.store.messages(pratId)).single.state, DeliveryState.repeated);
      expect(await b.texts(adaId), ['ett']);
    });

    test('a message the radio refuses is stored as failed', () async {
      final b = await bench();
      b.link.drop();
      await b.settle();
      b.app.sendDirect(ada, 'hej');
      await b.settle();
      expect((await b.store.messages(adaId)).single.state, DeliveryState.failed);
    });

    test('a message given to the outbox directly is not stored', () async {
      final b = await bench(autoGroups: false);
      b.app.outbox.sendChannel(prat, 'förbi');
      await b.settle();
      expect(await b.store.conversations(), isEmpty);
      expect(b.errors, isEmpty);
    });

    test('an empty slot is refused and nothing goes out', () async {
      final b = await bench(autoGroups: false);
      final empty = ChannelSlot.parse(Uint8List.fromList(channelFrame(1, '')));
      expect(() => b.app.sendChannel(empty, 'hej'), throwsArgumentError);
      await b.settle();
      expect(b.count(cmdSendChannel), 0);
      expect(await b.store.conversations(), isEmpty);
    });
  });

  group('a person who advertised', () {
    List<String> people(Bench b) => [for (final c in b.app.contacts.people) c.name];

    Future<void> reconnect(Bench b) async {
      b.link.drop();
      await b.settle();
      await b.link.open();
      await b.settle();
    }

    test('on a radio set to add by hand (0x8A), is kept on the radio and listed, and is still there after a reconnect', () async {
      final radio = Radio();
      final b = await bench(radio: radio);
      await b.hear(contactFrame(code: 0x8A, seed: 6, name: 'Vännen'));
      expect(people(b), ['Ada', 'Vännen']);
      expect(radio.contacts.map((c) => c[1]), [1, 6]);
      await reconnect(b);
      expect(people(b), ['Ada', 'Vännen']);
      expect(b.errors, isEmpty);
    });

    test('a repeater heard on a radio set to add by hand is not given to the radio', () async {
      final radio = Radio();
      final b = await bench(radio: radio);
      await b.hear(contactFrame(code: 0x8A, seed: 6, type: 2, name: 'Berget'));
      expect(b.count(cmdAddUpdateContact), 0);
      expect(b.app.contacts.contacts.map((c) => c.name), ['Ada']);
    });

    test('on a radio that adds by itself (0x80 for a new key), is listed, and is still there after a reconnect', () async {
      final radio = Radio();
      final b = await bench(radio: radio);
      radio.contacts.add(contactFrame(seed: 6, name: 'Vännen'));
      await b.hear([0x80, ...key(6)]);
      expect(people(b), ['Ada', 'Vännen']);
      await reconnect(b);
      expect(people(b), ['Ada', 'Vännen']);
    });

    test("a known person's new advert (0x80) updates them in the list", () async {
      final radio = Radio();
      final b = await bench(radio: radio);
      radio.contacts[0] = contactFrame(seed: 1, name: 'Ada 2', lastAdvert: 1700000900, pathLength: 1, path: [7]);
      await b.hear([0x80, ...key(1)]);
      expect(people(b), ['Ada 2']);
      expect(b.app.contacts.people.single.lastAdvert, 1700000900);
      expect(b.app.contacts.people.single.hops, 1);
    });
  });

  group('tidying the contacts', () {
    // Room for 10: the share is 8.
    Radio crowded() => Radio(room: 10)
      ..contacts = [
        for (var i = 0; i < 10; i++) contactFrame(seed: 1 + i * 8, name: 'Nr $i', lastModified: 1700000000 + i),
      ];

    test('after the contacts are read at a start, what is over the share goes, oldest first', () async {
      final radio = crowded();
      final b = await bench(radio: radio);
      expect(radio.removed, [1, 9]);
      expect(b.app.contacts.contacts.map((c) => c.name), [for (var i = 2; i < 10; i++) 'Nr $i']);
      expect(b.errors, isEmpty);
    });

    test('a sender whose message waited on the radio is not taken away: the messages are stored first', () async {
      final radio = crowded()..waiting.add(directFrame(seed: 1, text: 'hej'));
      final b = await bench(radio: radio, autoGroups: false);
      expect(radio.removed, [9, 17]);
      final conversation = (await b.store.conversations()).single;
      expect(conversation.id, ConversationId.contactKey(key(1)));
      expect(conversation.title, 'Nr 0');
    });

    test('a list that is not over the share is left alone', () async {
      final radio = crowded()..contacts.removeRange(8, 10);
      await bench(radio: radio);
      expect(radio.removed, isEmpty);
    });

    test('a radio that fails on the contacts is not tidied', () async {
      final radio = crowded()..contactsAnswer = [[1, 9]];
      final b = await bench(radio: radio);
      expect(radio.removed, isEmpty);
      expect(b.count(cmdRemoveContact), 0);
    });

    test('contacts that could not be read are not tidied from the list of an earlier start', () async {
      final radio = crowded()..refuseRemove = true;
      final b = await bench(radio: radio);
      expect(b.app.contacts.contacts, hasLength(10), reason: 'the radio refused: still over the share');
      b.link.drop();
      await b.settle();
      radio
        ..refuseRemove = false
        ..contactsAnswer = [[1, 9]];
      await b.link.open();
      await b.settle();
      expect(b.app.session.isStarted, isTrue);
      expect(radio.removed, isEmpty);
    });

    test('a store that is slow with a waiting message is waited for', () async {
      final radio = crowded()..waiting.add(directFrame(seed: 1, text: 'hej'));
      final b = await bench(radio: radio, store: SlowStore(), autoGroups: false);
      expect(radio.removed, [9, 17]);
      expect((await b.store.conversations()).single.title, 'Nr 0');
    });

    test('the radio saying its list is full makes one more pass', () async {
      final radio = Radio(room: 10);
      final b = await bench(radio: radio);
      expect(radio.removed, isEmpty);
      for (var i = 0; i < 9; i++) {
        radio.contacts.add(contactFrame(seed: 9 + i * 8, name: 'Ny $i', lastModified: 1700000200 + i));
        b.link.fromRadio([0x80, ...key(9 + i * 8)]);
      }
      await b.settle();
      expect(b.app.contacts.contacts, hasLength(10));
      await b.hear([0x83]);
      expect(radio.removed, isEmpty, reason: 'an advert, or any other push, starts no pass');
      await b.hear([0x90]);
      expect(radio.removed, [1, 9], reason: 'Ada, the oldest, and the first of the new ones');
      expect(b.app.contacts.contacts, hasLength(8));
      await b.hear([0x83]);
      expect(radio.removed, hasLength(2), reason: 'another push starts no pass');
    });
  });

  test("the owner's scope choice is saved when it changes", () async {
    final b = await bench(country: 'SE');
    b.app.scope.chooseScope('se-jkp');
    await b.settle();
    expect(await b.store.loadOwnerScope(), OwnerScope.named('se-jkp'));
    expect(b.app.ownerScope, OwnerScope.named('se-jkp'));
    expect(b.statuses.last.scope, const ScopeChoice('se-jkp', ScopeSource.chosen));
  });

  group('a second radio', () {
    Future<void> hand(Bench b, ScriptedLink link, Radio radio, List<int> frame) async {
      radio.waiting.add(frame);
      link.fromRadio([0x83]);
      await b.settle();
    }

    Future<void> back(Bench b) async {
      await b.link.open();
      await b.settle();
    }

    group('"Connect" and "Disconnect"', () {
      Future<(Bench, LoggedLink, LoggedLink, List<String>)> two() async {
        final log = <String>[];
        final first = LoggedLink('first', log), other = LoggedLink('second', log);
        final b = await bench(link: first);
        await second(b, on: other);
        log.clear();
        return (b, first, other, log);
      }

      test('the first radio is opened first, and both are there again', () async {
        final (b, _, other, log) = await two();
        await b.app.disconnect();
        await b.settle();
        expect((b.app.status.link, b.app.status.radiosHere), (LinkState.off, 1));
        log.clear();
        expect(await b.app.connect(), isTrue);
        await b.settle();
        expect(log, ['first opens', 'second opens']);
        expect((other.state, b.app.status.radiosHere), (LinkState.connected, 2));
      });

      test('no close waits for another, and no other radio takes over on the way', () async {
        final (b, first, other, log) = await two();
        first.closing = Completer<void>();
        other.closing = Completer<void>();
        final done = b.app.disconnect();
        await pumpEventQueue();
        expect(log, ['first closes', 'second closes']);
        first.closing!.complete();
        await pumpEventQueue();
        expect((first.state, other.state), (LinkState.off, LinkState.connected));
        expect(b.app.session.selfInfo, isNull, reason: 'the second one, only slow to go, would have one');
        other.closing!.complete();
        await done;
        await b.settle();
        expect((b.app.status.link, b.app.status.fault), (LinkState.off, null));
      });

      test('another radio that is not there is tried again after 1, 2, 5, 10, 30 and 30 seconds until it is', () async {
        final (b, _, other, log) = await two();
        await b.app.disconnect();
        other.refuseOpen = LinkFault.outOfRange;
        expect(await b.app.connect(), isTrue);
        await b.settle();
        for (final wait in [1, 2, 5, 10, 30, 30]) {
          log.clear();
          await b.pass(Duration(milliseconds: wait * 1000 - 1));
          expect(log, isEmpty, reason: 'not before $wait s');
          await b.pass(const Duration(milliseconds: 1));
          expect(log, ['second opens'], reason: 'after $wait s');
        }
        other.refuseOpen = null;
        await b.pass(const Duration(seconds: 30));
        expect(b.app.status.radiosHere, 2);
        log.clear();
        await b.pass(const Duration(minutes: 5));
        expect(log, isEmpty);
      });

      test('a fault only the person can mend ends the tries, and so does "Disconnect"', () async {
        final (b, _, other, log) = await two();
        await b.app.disconnect();
        other.refuseOpen = LinkFault.outOfRange;
        await b.app.connect();
        await b.settle();
        await b.app.disconnect();
        await b.settle();
        log.clear();
        await b.pass(const Duration(minutes: 5));
        expect(log, isEmpty, reason: 'disconnected');
        other.refuseOpen = LinkFault.pairingRefused;
        await b.app.connect();
        await b.settle();
        expect(log, ['first opens', 'second opens']);
        await b.pass(const Duration(minutes: 5));
        expect(log, hasLength(2));
      });

      test('a radio whose fault is mended is opened at the person\'s next "Connect", not at a new try for the first', () async {
        final (b, first, other, log) = await two();
        await b.app.disconnect();
        first.refuseOpen = LinkFault.outOfRange;
        other.refuseOpen = LinkFault.pairingRefused;
        await expectLater(b.app.connect(), throwsA(isA<LinkException>()));
        await b.settle();
        log.clear();
        await expectLater(b.app.connect(again: true), throwsA(isA<LinkException>()));
        await b.settle();
        expect(log, ['first opens']);
        first.refuseOpen = other.refuseOpen = null;
        await b.app.connect();
        await b.settle();
        expect(b.app.status.radiosHere, 2);
      });

      test('while the first radio is looked for again and again, one that needs the person is asked once', () async {
        final (b, first, other, log) = await two();
        await b.app.disconnect();
        first.refuseOpen = LinkFault.outOfRange;
        other.refuseOpen = LinkFault.pairingRefused;
        log.clear();
        final starter = StartConnect(b.app, timer: b.timers.call)..start();
        await b.settle();
        for (final wait in [1, 2, 5]) {
          await b.pass(Duration(seconds: wait));
        }
        expect(log.where((line) => line == 'first opens'), hasLength(4));
        expect(log.where((line) => line == 'second opens'), hasLength(1));
        first.refuseOpen = null;
        await b.pass(const Duration(seconds: 10));
        expect(first.state, LinkState.connected);
        log.clear();
        first.drop();
        await b.settle();
        starter.stop();
        expect(log, ['first opens'], reason: 'nor when the first one\'s cable was pulled');
      });

      test('"Connect" before the last link has closed: the first radio is in use when it has', () async {
        final (b, first, other, _) = await two();
        first.drop();
        await b.settle();
        expect(b.app.session.selfInfo!.publicKey[0], 0xB0);
        other.closing = Completer<void>();
        final done = b.app.disconnect();
        await pumpEventQueue();
        final connecting = b.app.connect();
        await pumpEventQueue();
        other.closing!.complete();
        await done;
        expect(await connecting, isTrue);
        await b.settle();
        expect(b.app.session.selfInfo!.publicKey[0], isNot(0xB0));
      });

      test('the app can be closed while a link is still closing, and opens none after that', () async {
        final (b, _, other, log) = await two();
        await b.app.disconnect();
        other.refuseOpen = LinkFault.outOfRange;
        await b.app.connect();
        await b.settle();
        other.closing = Completer<void>();
        final done = b.app.disconnect();
        await pumpEventQueue();
        final connecting = b.app.connect();
        await b.app.dispose();
        log.clear();
        other.closing!.complete();
        await done;
        expect(await connecting, isFalse);
        b.timers.elapse(const Duration(minutes: 5));
        await pumpEventQueue();
        expect(log, isEmpty);
      });

      test('a radio whose link was closed on purpose is not opened by a try that waited', () async {
        final (b, _, other, log) = await two();
        await b.app.disconnect();
        other.refuseOpen = LinkFault.outOfRange;
        await b.app.connect();
        await b.settle();
        await other.close();
        log.clear();
        await b.pass(const Duration(minutes: 5));
        expect(log, isEmpty);
      });

      for (final (what, first, other, shown) in [
        ('the one on its way, not the fault', LinkFault.outOfRange, null, (LinkState.connecting, null)),
        ('what the person has to do, not a radio out of reach', LinkFault.outOfRange, LinkFault.pairingRefused, (LinkState.off, LinkFault.pairingRefused)),
        ('the one in use last, of two out of reach', LinkFault.radioGone, LinkFault.outOfRange, (LinkState.off, LinkFault.radioGone)),
      ]) {
        test('with none connected the status is that of $what', () async {
          final b = await bench();
          final link = _OpeningLink();
          await second(b, open: false, on: link);
          if (other == null) {
            unawaited(link.open());
          } else {
            link.drop(other);
          }
          await b.settle();
          expect(b.app.status.link, LinkState.connected, reason: 'the first is still there');
          b.link.drop(first);
          await b.settle();
          expect((b.app.status.link, b.app.status.fault), shown);
        });
      }
    });

    test('an own message the first radio hears from the second does not count as someone near', () async {
      final b = await bench();
      final (link, _) = await second(b);
      b.app.sendChannel(prat, 'ett');
      await b.settle();
      b.link.drop();
      await b.settle();
      b.app.sendChannel(b.app.channels.slots.firstWhere((s) => s.index == 1), 'två');
      await b.settle();
      final name = b.app.session.selfInfo!.name;
      expect(link.sent.where((f) => f[0] == cmdSendChannel), hasLength(1));
      final mine = (await b.store.messages(pratId)).last;
      await back(b);
      await b.receive(channelMessageFrame(channel: 2, text: '$name: två', time: mine.senderTime, pathLength: 0));
      expect(await b.texts(pratId), ['ett', 'två']);
      expect((await b.store.messages(pratId)).first.state, DeliveryState.sent);
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: pong', pathLength: 0));
      expect((await b.store.messages(pratId)).first.state, DeliveryState.heardNearby, reason: 'somebody else does');
    });

    test('a person only a radio that is away holds is still known by name when the other hands over a message', () async {
      final store = MemoryChatStore();
      final first = await bench(store: store);
      await second(first, like: Radio()..contacts = [contactFrame(seed: 9, name: 'Bo')]);
      await first.app.dispose();
      final b = await bench(store: store);
      await second(b, open: false);
      await b.receive(directFrame(seed: 9, text: 'hej'));
      expect(await b.texts(boId), ['hej']);
      expect((await b.store.conversation(boId))!.title, 'Bo');
    });

    group('and who they know', () {
      List<String> known(Bench b) => [for (final contact in b.app.known) contact.name];
      Radio knows(List<List<int>> contacts) => Radio()..contacts = contacts;

      test('with one radio it is that radio\'s own list, also right after it lost one', () async {
        final b = await bench();
        expect(b.app.known, same(b.app.contacts.contacts));
        await b.app.contacts.remove(b.app.contacts.contacts.single);
        expect(b.app.known, isEmpty);
      });

      test('everyone either knows is there, whichever is in use, and is told of', () async {
        final b = await bench();
        var told = 0;
        final listening = b.app.contactsChanged.listen((_) => told++);
        final (_, _) = await second(b, like: knows([contactFrame(seed: 2, name: 'Bo'), contactFrame(seed: 3, name: 'Hill', type: 2)]));
        expect(told, greaterThan(0));
        expect(known(b), ['Ada', 'Bo', 'Hill']);
        expect([for (final person in b.app.knownPeople) person.name], ['Ada', 'Bo']);
        b.link.drop();
        await b.settle();
        expect(known(b), ['Bo', 'Hill', 'Ada'], reason: 'the second is in use');
        await listening.cancel();
      });

      /// The first bytes of the keys of the contacts [link]'s radio was given, in order.
      List<int> given(ScriptedLink link) => [for (final f in link.sent) if (f[0] == cmdAddUpdateContact) f[1]];

      test('one only the other radio holds is given to the one in use, and then written to', () async {
        final b = await bench();
        final theirs = contactFrame(seed: 9, name: 'Bo', flags: 0x03, pathLength: 1, path: [0x4C], lastAdvert: 1700000100, lastModified: 1700000200);
        await second(b, like: knows([theirs]));
        expect(given(b.link), isEmpty, reason: 'nobody has written to them');
        expect(Chat(b.app, boId).send('hej'), isNull);
        await b.settle();
        expect([for (final f in b.link.sent) if (f[0] == cmdAddUpdateContact || f[0] == cmdSendDirect) f[0]], [cmdAddUpdateContact, cmdSendDirect]);
        final got = Contact.parse(Uint8List.fromList(b.radio.contacts.last));
        expect((got.name, got.flags, got.hasPath, got.lastAdvert, got.lastModified), ('Bo', 1, false, 1700000100, 1700000200));
        expect(await b.texts(boId), ['hej']);
        expect(Chat(b.app, boId).send('igen'), isNull);
        await b.settle();
        expect(given(b.link), [bo.publicKey[0]], reason: 'once');
      });

      test('a full radio is given nobody, and the chat says so', () async {
        // Both have a chat, so that the tidier makes no room.
        final store = MemoryChatStore();
        for (final id in [adaId, ConversationId.contactKey(key(2))]) {
          await store.keepConversation(id, title: 'Någon');
        }
        final b = await bench(store: store, radio: Radio(room: 2)..contacts = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 2, name: 'Cia')]);
        await second(b, like: knows([contactFrame(seed: 9, name: 'Bo')]));
        await b.app.store.keepConversation(boId, title: 'Bo');
        expect(Chat(b.app, boId).send('hej'), SendRefusal.radioFull);
        expect(Chat(b.app, adaId).refusal('hej'), isNull);
        b.app.sendDirect(b.app.known.last, 'hej');
        await b.settle();
        expect(given(b.link), isEmpty);
        expect(b.count(cmdSendDirect), 0);
        expect((await b.store.messages(boId)).single.state, DeliveryState.failed);
      });

      test('everyone with a chat is given to a radio that comes, the latest chat first, and no one else', () async {
        final b = await bench(radio: Radio()
          ..contacts = [
            contactFrame(seed: 1, name: 'Ada'),
            contactFrame(seed: 2, name: 'Cia'),
            contactFrame(seed: 3, name: 'Hill', type: 2),
            contactFrame(seed: 9, name: 'Bo'),
          ]);
        await b.receive(directFrame(seed: 9, text: 'först', time: 1));
        await b.pass(const Duration(minutes: 1));
        await b.receive(directFrame(seed: 1, text: 'sen', time: 2));
        expect(given(b.link), isEmpty, reason: 'one radio');
        final (link, radio) = await second(b, like: knows([]));
        await b.settle();
        expect(given(link), [ada.publicKey[0], bo.publicKey[0]]);
        expect(radio.contacts, hasLength(2));
        expect(given(b.link), isEmpty);
      });

      test('a chat that begins on one radio gives the person to the other', () async {
        final b = await bench();
        final (link, radio) = await second(b, like: knows([contactFrame(seed: 9, name: 'Bo')]));
        await hand(b, link, radio, directFrame(seed: 9, text: 'hej', time: 1));
        await b.settle();
        expect(given(b.link), [bo.publicKey[0]]);
        b.app.sendDirect(b.app.contacts.contacts.first, 'hej Ada');
        await b.settle();
        expect(given(link), [ada.publicKey[0]]);
      });

      test('one that does not answer is tried again when something changed, and holds up nobody', () async {
        final b = await bench();
        final (link, radio) = await second(b, like: knows([]));
        radio.before = (f) => f[0] == cmdAddUpdateContact ? const [] : null;
        await b.receive(directFrame(seed: 1, text: 'ett', time: 1));
        expect(await b.texts(adaId), ['ett']);
        await b.pass(const Duration(seconds: 30));
        expect(radio.contacts, isEmpty);
        radio.before = null;
        await b.receive(directFrame(seed: 1, text: 'två', time: 2));
        await b.pass(const Duration(seconds: 10));
        expect(radio.contacts, hasLength(1));
        expect(b.errors, isEmpty);
        expect(link.state, LinkState.connected);
      });

      test('one that comes back in the middle is given the rest', () async {
        final b = await bench(radio: Radio()..contacts = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 9, name: 'Bo')]);
        await b.receive(directFrame(seed: 9, text: 'ett', time: 1));
        await b.receive(directFrame(seed: 1, text: 'två', time: 2));
        final (link, radio) = await second(b, open: false, like: knows([]));
        var asked = 0;
        radio.before = (f) {
          if (f[0] != cmdAddUpdateContact || ++asked != 2) return null;
          link.drop();
          return const [];
        };
        await link.open();
        await b.settle();
        expect(radio.contacts, hasLength(1));
        await link.open();
        await b.settle();
        expect(radio.contacts, hasLength(2));
        expect(b.errors, isEmpty);
      });

      test('one with a chat that a radio begins to know is given to the other', () async {
        final b = await bench();
        await b.app.store.keepConversation(boId, title: 'Bo');
        final (link, radio) = await second(b);
        radio.contacts.add(contactFrame(seed: 9, name: 'Bo'));
        link.fromRadio([0x80, ...bo.publicKey]);
        await b.settle();
        await b.settle();
        expect(given(b.link), [bo.publicKey[0]]);
      });

      test('a repeater there is no room for is said to be that, and not to be silent', () async {
        final store = MemoryChatStore();
        await store.keepConversation(adaId, title: 'Ada');
        final b = await bench(store: store, radio: Radio(room: 2)..contacts = [contactFrame(seed: 1, name: 'Ada')]);
        await second(b, like: knows([contactFrame(seed: 3, name: 'Hill', type: 2)]));
        final hill = b.app.known.last;
        await b.app.contacts.give(bo);
        expect(b.app.contacts.hasRoom, isFalse);
        expect(await b.app.remote.login(hill, 'x'), LoginResult.radioFull);
      });

      test('a list that has filled since it was read is full in the chat too', () async {
        final store = MemoryChatStore();
        await store.keepConversation(adaId, title: 'Ada');
        final b = await bench(store: store, radio: Radio(room: 2)..contacts = [contactFrame(seed: 1, name: 'Ada')]);
        await second(b, like: knows([contactFrame(seed: 9, name: 'Bo')]));
        expect(Chat(b.app, boId).refusal('hej'), isNull);
        b.radio.contacts.add(contactFrame(seed: 2, name: 'Cia'));
        await b.hear([0x80, ...key(2)]);
        expect(Chat(b.app, boId).refusal('hej'), SendRefusal.radioFull);
      });

      test('with one radio its own key in its list is a contact like any other', () async {
        final self = selfInfoFrame();
        final own = [3, ...self.sublist(4, 36), 1, 0, 0xFF, ...contactFrame(seed: 1, name: 'Jag').sublist(36)];
        final b = await bench(radio: Radio()..contacts = [own]);
        expect(Chat(b.app, ConversationId.contact(b.app.contacts.contacts.single)).refusal('hej'), isNull);
      });

      test('a radio is not given itself, and is nobody to write to while it is in use', () async {
        final self = selfInfoFrame();
        self[4] = 0xB0;
        final theirs = [3, ...self.sublist(4, 36), 1, 0, 0xFF, ...contactFrame(seed: 1, name: 'Min andra').sublist(36)];
        final b = await bench(radio: Radio()..contacts = [theirs]);
        final id = ConversationId.contact(b.app.contacts.contacts.single);
        await b.app.store.keepConversation(id, title: 'Min andra');
        final (link, _) = await second(b, like: knows([]));
        await b.settle();
        expect(given(link), isEmpty);
        expect(Chat(b.app, id).refusal('hej'), isNull);
        b.link.drop();
        await b.settle();
        expect(Chat(b.app, id).refusal('hej'), SendRefusal.personGone);
      });

      test('with one radio nobody is given to it, also when a message is sent to one it does not list', () async {
        final b = await bench();
        b.app.sendDirect(bo, 'hej');
        await b.settle();
        expect(given(b.link), isEmpty);
        expect(b.count(cmdSendDirect), 1);
      });

      test('a radio whose contacts could not be read is given none', () async {
        final b = await bench();
        await b.receive(directFrame(seed: 1, text: 'ett', time: 1));
        final (link, _) = await second(b, like: knows([])..contactsAnswer = [[1, 2]]);
        await b.settle();
        expect(given(link), isEmpty);
      });

      // 26 is the login.
      test('a repeater only the other radio holds is given to the one in use before the login', () async {
        final b = await bench();
        await second(b, like: knows([contactFrame(seed: 3, name: 'Hill', type: 2)]));
        final login = b.app.remote.login(b.app.known.last, 'x');
        await b.settle();
        expect([for (final f in b.link.sent) if (f[0] == cmdAddUpdateContact || f[0] == 26) f[0]], [cmdAddUpdateContact, 26]);
        await b.pass(const Duration(minutes: 2));
        await login;
      });

      test('a chat\'s title follows a rename that only the other radio heard', () async {
        final b = await bench();
        await b.app.store.keepConversation(adaId, title: 'Ada');
        await second(b, like: knows([contactFrame(seed: 1, name: 'Ada-2', lastAdvert: 1700000900)]));
        expect((await b.app.store.conversation(adaId))!.title, 'Ada-2');
        expect([for (final name in b.app.names.of(ada.publicKey)) name.name], ['Ada', 'Ada-2']);
        b.link.drop();
        await b.settle();
        await back(b);
        await b.pass(const Duration(seconds: 10));
        expect((await b.app.store.conversation(adaId))!.title, 'Ada-2', reason: 'the first radio has the old name still');
        b.app.sendDirect(b.app.contacts.contacts.single, 'hej');
        await b.settle();
        expect((await b.app.store.conversation(adaId))!.title, 'Ada-2', reason: 'nor does writing bring it back');
      });

      test('a radio put on another\'s link does not get its contacts', () async {
        final b = await bench();
        final (link, radio) = await second(b, like: knows([contactFrame(seed: 9, name: 'Bo')]));
        link.drop();
        await b.settle();
        final self = selfInfoFrame();
        self[4] = 0xC0;
        // Its list never ends, and meanwhile it says that a contact went.
        link.onSend = (f) => switch (f[0]) {
          cmdAppStart => [self],
          cmdGetContacts => const [],
          _ => radio.answer(f),
        };
        await link.open();
        await b.settle();
        link.fromRadio([0x8F, ...key(9)]);
        await b.pass(const Duration(seconds: 30));
        final holders = (await b.app.store.keptContacts()).firstWhere((kept) => kept.name == 'Bo').radios;
        expect(holders.single, startsWith('b0'));
      });

      test('a contact dropped by a radio that has not said which it is takes nothing from the one before', () async {
        final b = await bench();
        final (link, _) = await second(b, like: knows([contactFrame(seed: 9, name: 'Bo')]));
        link.drop();
        await b.settle();
        link.onSend = (_) => const [];
        await link.open();
        await b.settle();
        link.fromRadio([0x8F, ...key(9)]);
        await b.settle();
        expect((await b.app.store.keptContacts()).map((kept) => kept.name), ['Ada', 'Bo']);
      });

      test('those kept from an earlier run are there as soon as the second radio is held, and it is told', () async {
        final store = MemoryChatStore();
        await store.keepConversation(adaId, title: 'Ada');
        final newer = Contact.parse(Uint8List.fromList(contactFrame(seed: 1, name: 'Ada-2', lastAdvert: 1700000900)));
        await store.keepContacts('b2' * 32, put: [
          for (final contact in [newer, bo])
            KeptContact.of(contact, key: ConversationId.contact(contact).value.substring(2), radios: const {}),
        ], gone: const []);
        final b = await bench(store: store);
        expect(known(b), ['Ada'], reason: 'one radio: its own list');
        var told = 0;
        final listening = b.app.contactsChanged.listen((_) => told++);
        await second(b, open: false);
        await b.settle();
        expect(known(b), ['Ada-2', 'Bo']);
        expect(told, greaterThan(0));
        expect((await store.conversation(adaId))!.title, 'Ada-2');
        await listening.cancel();
      });

      test('a list not read yet says nothing', () async {
        final b = await bench();
        final (link, _) = await second(b, open: false, like: knows([contactFrame(seed: 2, name: 'Bo')])..contactsAnswer = const []);
        await link.open();
        await b.settle();
        link.fromRadio([0x80, ...key(2)]);
        await b.settle();
        expect((await b.app.store.keptContacts()).map((kept) => kept.name), ['Ada']);
      });

      test('they are kept across a restart', () async {
        final b = await bench();
        final kept = (await b.app.store.keptContacts()).single;
        expect((kept.name, kept.radios.single), ('Ada', ConversationId.contactKey(b.app.session.selfInfo!.publicKey).value.substring(2)));
      });
    });

    group('and the groups anyone can join by name', () {
      /// The names the radio has in its slots, in slot order.
      List<String> names(Radio radio) => [
        for (final index in radio.slots.keys.toList()..sort())
          if (ChannelSlot.parse(Uint8List.fromList(radio.slots[index]!)) case final slot when !slot.isEmpty) slot.name,
      ];
      List<int> tagged(int index, String name) => channelFrame(index, name, secret: hashtagSecret(name));
      final public = channelFrame(0, 'Public', secret: otherSecret);
      Radio holding(List<String> groups) => Radio()..slots = {0: public, for (final (at, name) in groups.indexed) at + 1: tagged(at + 1, name)};
      Future<(ScriptedLink, Radio)> other(Bench b, Radio radio, {bool open = true}) => second(b, slots: radio.slots, like: radio, open: open);
      int writes(ScriptedLink link) => link.sent.where((f) => f[0] == cmdSetChannel).length;
      ConversationId idOf(String name) => ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(tagged(1, name))));
      Future<void> delete(Bench b, String name) async {
        await b.store.deleteConversation(idOf(name));
        await b.app.forgetGroup(idOf(name));
        await b.settle();
      }

      test('each gets the other one\'s, and nothing is written twice', () async {
        final b = await bench(radio: holding(['#ett', '#lika']));
        final (link, radio) = await other(b, holding(['#lika', '#tva']));
        await b.settle();
        await b.settle();
        expect(names(b.radio), ['Public', '#ett', '#lika', '#tva']);
        expect(names(radio), ['Public', '#lika', '#tva', '#ett']);
        expect((writes(b.link), writes(link)), (1, 1));
      });

      test('one that is joined reaches both, and one that was away at its next start', () async {
        final b = await bench(radio: holding([]));
        final (link, radio) = await other(b, holding([]));
        await b.app.channels.joinHashtag('#ny');
        await b.settle();
        await b.settle();
        expect(names(b.radio), ['Public', '#ny']);
        expect(names(radio), ['Public', '#ny']);
        link.drop();
        await b.settle();
        await b.app.channels.joinHashtag('#sen');
        await b.settle();
        expect(names(radio), ['Public', '#ny']);
        await link.open();
        await b.settle();
        await b.settle();
        expect(names(radio), ['Public', '#ny', '#sen']);
      });

      test('with groups not added by themselves, one joined in the app still reaches both', () async {
        final b = await bench(radio: holding([]));
        final (_, radio) = await other(b, holding(['#egen']));
        await b.app.setAutoAddChannels(false);
        final slot = await b.app.channels.joinHashtag('#ny');
        await b.app.store.keepConversation(ConversationId.channel(slot), title: slot.name);
        b.app.shareGroups();
        await b.settle();
        await b.settle();
        expect(names(radio), ['Public', '#egen', '#ny']);
      });

      test('one that comes back from the archive comes back to both', () async {
        final b = await bench(radio: holding([]));
        await b.store.keepConversation(idOf('#ny'), title: '#ny');
        await b.store.setArchived(idOf('#ny'), archived: true);
        final (_, radio) = await other(b, holding([]));
        await b.settle();
        expect(names(radio), ['Public']);
        // Its radio already has it, so nothing there tells of it.
        await b.app.channels.joinHashtag('#ny');
        await b.settle();
        await b.store.setArchived(idOf('#ny'), archived: false);
        await b.app.copyGroups();
        await b.settle();
        expect(names(radio), ['Public', '#ny']);
      });

      test('one that is left goes from both, and from one that was away at its next start', () async {
        final b = await bench(radio: holding(['#ett', '#lika']));
        final (link, radio) = await other(b, holding(['#ett', '#lika']));
        await b.settle();
        await delete(b, '#ett');
        await b.settle();
        expect(names(b.radio), ['Public', '#lika']);
        expect(names(radio), ['Public', '#lika']);
        link.drop();
        await b.settle();
        await delete(b, '#lika');
        await link.open();
        await b.settle();
        await b.settle();
        expect((names(b.radio).join(), names(radio).join()), ('Public', 'Public'), reason: 'nor does it come back from the one that was away');
      });

      test('one that goes in the middle is given the rest when it is back', () async {
        final b = await bench(radio: holding(['#ett', '#lika']));
        final (link, radio) = await other(b, holding([]), open: false);
        var asked = 0;
        radio.before = (f) {
          if (f[0] != cmdSetChannel || ++asked != 2) return null;
          link.drop();
          return const [];
        };
        await link.open();
        await b.settle();
        await b.settle();
        expect(names(radio), hasLength(2));
        await link.open();
        await b.settle();
        await b.settle();
        expect(names(radio), unorderedEquals(['Public', '#ett', '#lika']));
        expect(b.errors, isEmpty);
      });

      test('one that does not answer holds up neither the other one nor who waits', () async {
        final b = await bench(radio: holding([]));
        final (_, radio) = await other(b, holding([]));
        radio.before = (f) => f[0] == cmdSetChannel ? const [] : null;
        await b.app.channels.joinHashtag('#ny');
        await b.app.copyGroups();
        expect((names(b.radio).last, names(radio).last), ('#ny', 'Public'));
        await b.pass(const Duration(seconds: 30));
        expect(b.errors, isEmpty);
      });

      test('a full one keeps what it has, and is named while it is there', () async {
        final b = await bench(radio: holding(['#ett']));
        final full = Radio()..slots = {0: public, for (final at in [1, 2, 3]) at: channelFrame(at, '#hemlig-$at', secret: List.filled(16, at))};
        final (link, radio) = await other(b, full);
        await b.settle();
        await b.settle();
        expect(names(radio), ['Public', '#hemlig-1', '#hemlig-2', '#hemlig-3']);
        expect(b.app.groupsWithoutRoom, ['#ett']);
        expect(b.app.noRoomOn, isNotNull);
        expect(b.statuses.last.noRoomOn, b.app.noRoomOn);
        expect((writes(b.link), writes(link)), (0, 0));
        link.drop();
        await b.settle();
        expect((b.app.groupsWithoutRoom.length, b.app.noRoomOn), (0, null));
      });

      test('one that refuses a group, or does not keep it, is not asked for ever', () async {
        for (final keeps in [false, true]) {
          final b = await bench(radio: holding(['#ett']));
          final (link, radio) = await other(b, holding([]), open: false);
          radio.before = (f) => f[0] != cmdSetChannel ? null : [keeps ? ok : [1, 3]];
          await link.open();
          for (var turn = 0; turn < 20; turn++) {
            await pumpEventQueue();
          }
          final asked = writes(link);
          expect(asked, inInclusiveRange(1, 4));
          for (var turn = 0; turn < 20; turn++) {
            await pumpEventQueue();
          }
          expect(writes(link), asked);
          await b.settle();
          expect(b.errors, isEmpty);
        }
      });

      test('one in use that does not answer holds up no other', () async {
        final b = await bench(radio: holding(['#ett']));
        final (_, radio) = await other(b, holding(['#ett']));
        await b.settle();
        b.radio.before = (f) => f[0] == cmdSetChannel || f[0] == cmdNextMessage ? const [] : null;
        final waiting = b.app.copyGroups();
        await pumpEventQueue();
        await b.store.deleteConversation(idOf('#ett'));
        unawaited(b.app.forgetGroup(idOf('#ett')));
        await pumpEventQueue();
        expect(names(radio), ['Public']);
        await b.pass(const Duration(seconds: 30));
        await waiting;
      });

      test('with one radio a join writes nothing more', () async {
        final b = await bench(radio: holding(['#ett']));
        await b.app.channels.joinHashtag('#ny');
        await b.settle();
        final sent = b.link.sent.length;
        b.app.shareGroups();
        await b.settle();
        expect((b.link.sent.length, writes(b.link)), (sent, 1));
      });
    });

    group('and the favourites', () {
      Radio marked(Map<int, int> flags) =>
          Radio()..contacts = [for (final MapEntry(:key, :value) in flags.entries) contactFrame(seed: key, name: 'P$key', flags: value, type: key == 3 ? 2 : 1)];

      /// The seeds of the contacts with the mark on [radio].
      String on(Radio radio) => [for (final contact in radio.contacts) if (contact[34] & 1 == 1) contact[1]].join(',');
      int written(ScriptedLink link) => link.sent.where((f) => f[0] == cmdAddUpdateContact).length;

      test('those of both are kept the first time, and both radios get them; a repeater\'s mark is left', () async {
        final b = await bench(radio: marked({1: 0x03, 9: 0}));
        final (link, other) = await second(b, like: marked({1: 0, 9: 0x01, 3: 0x01}));
        await b.settle();
        expect((b.app.isFavourite(adaId), b.app.isFavourite(boId)), (true, true));
        expect((on(b.radio), on(other)), ('1,9', '1,9,3'));
        expect(b.radio.contacts.first[34], 0x03, reason: 'only the mark changes');
        expect((written(b.link), written(link)), (1, 1));
        expect(await b.store.setting(AppState.favouritesKey), isNotNull);
      });

      test('marked and unmarked last through a change of radio in both directions, and a restart', () async {
        final b = await bench(radio: marked({1: 0x01, 9: 0}));
        final (link, other) = await second(b, like: marked({1: 0, 9: 0}));
        await b.settle();
        link.drop();
        await b.settle();
        await b.app.setFavourite(adaId, on: false);
        await b.app.setFavourite(boId, on: true);
        await b.settle();
        expect((on(b.radio), on(other)), ('9', '1'), reason: 'the second is away');
        await link.open();
        await b.settle();
        expect(on(other), '9');
        b.link.drop();
        await b.settle();
        expect((b.app.isFavourite(adaId), b.app.isFavourite(boId)), (false, true));
        await b.app.setFavourite(boId, on: false);
        await b.settle();
        expect((b.app.showsFavourites, on(other)), (false, ''));
        await back(b);
        await b.settle();
        expect((on(b.radio), b.app.isFavourite(boId)), ('', false), reason: 'its old mark does not come back');
        await b.app.setFavourite(adaId, on: true);
        await b.settle();
        final again = await bench(store: b.store, connect: false);
        expect((again.app.isFavourite(adaId), again.app.isFavourite(boId)), (true, false));
      });

      test('a list that could not be read takes no mark in and away', () async {
        final b = await bench(radio: marked({1: 0x01}));
        final (link, other) = await second(b, like: marked({1: 0x01, 9: 0x01})..contactsAnswer = [[1, 2]]);
        await b.settle();
        expect(b.app.isFavourite(boId), isFalse);
        other.contactsAnswer = null;
        link.drop();
        await link.open();
        await b.settle();
        expect((b.app.isFavourite(boId), on(other)), (true, '1,9'));
      });

      test('one that does not answer holds up nothing, and is set at its next start', () async {
        final b = await bench(radio: marked({1: 0}));
        final (link, other) = await second(b, like: marked({1: 0}));
        await b.settle();
        other.before = (f) => f[0] == cmdAddUpdateContact ? const [] : null;
        await b.app.setFavourite(adaId, on: true);
        await pumpEventQueue();
        expect((b.app.isFavourite(adaId), on(b.radio)), (true, '1'));
        await b.pass(const Duration(seconds: 30));
        expect(on(other), '');
        other.before = null;
        link.drop();
        await link.open();
        await b.settle();
        // The app gives a radio that was silent a moment before it asks again.
        await b.pass(const Duration(seconds: 10));
        expect(on(other), '1');
        expect(b.errors, isEmpty);
      });

      test('a mark the radio has not answered yet when the second one comes is kept', () async {
        final b = await bench(radio: marked({1: 0}));
        var held = false;
        b.radio.before = (f) => f[0] == cmdAddUpdateContact && !held && (held = true) ? const [] : null;
        final marking = b.app.setFavourite(adaId, on: true);
        await pumpEventQueue();
        final link = ScriptedLink();
        await b.app.addRadio(link);
        await pumpEventQueue();
        expect(await b.store.setting(AppState.markedFromKey), isNotNull, reason: 'the marks were taken in meanwhile');
        b.link.fromRadio([0]);
        await marking;
        await b.settle();
        expect(b.app.isFavourite(adaId), isTrue);
        expect(b.app.contacts.contacts.single.isFavourite, isTrue);
      });

      test('the star answers at once when the radio does not', () async {
        final b = await bench(radio: marked({1: 0x01}));
        await second(b, like: marked({1: 0}));
        await b.settle();
        b.radio.before = (f) => f[0] == cmdAddUpdateContact ? const [] : null;
        await b.app.setFavourite(adaId, on: false);
        expect(b.app.contacts.contacts.single.isFavourite, isTrue, reason: 'the radio has not taken it');
        expect((b.app.isFavourite(adaId), b.app.showsFavourites), (false, false));
        await b.pass(const Duration(seconds: 30));
      });

      test('after a restart an old mark on a radio that was away does not come back', () async {
        final b = await bench(radio: marked({1: 0x01, 9: 0x01}));
        final (link, other) = await second(b, like: marked({1: 0x01, 9: 0x01}));
        await b.settle();
        link.drop();
        await b.app.setFavourite(boId, on: false);
        await b.settle();
        expect((on(b.radio), on(other)), ('1', '1,9'));
        final again = await bench(store: b.store, radio: b.radio);
        await second(again, like: other);
        await again.settle();
        expect((on(b.radio), on(other), again.app.isFavourite(boId)), ('1', '1', false));
      });

      test('those of a radio that has gone are there while the other one is met', () async {
        final b = await bench(radio: marked({1: 0x01, 9: 0}));
        b.link.drop();
        await b.settle();
        final (_, other) = await second(b, like: marked({1: 0, 9: 0}));
        await b.settle();
        expect((b.app.isFavourite(adaId), on(other)), (true, '1'));
        await b.app.setFavourite(adaId, on: false);
        await back(b);
        await b.settle();
        expect((b.app.isFavourite(adaId), on(b.radio)), (false, ''));
      });

      test('what a radio with nobody new brings reaches the other one', () async {
        final b = await bench(radio: marked({1: 0, 9: 0}));
        final (_, other) = await second(b, like: marked({1: 0, 9: 0}));
        await b.settle();
        // The phone knows who both hold, and has met neither.
        await b.store.putSetting(AppState.markedFromKey, null);
        other.contacts = marked({1: 0, 9: 0x01}).contacts;
        final again = await bench(store: b.store, radio: b.radio);
        await second(again, like: other);
        await again.settle();
        expect((on(b.radio), on(other)), ('9', '9'));
      });

      test('marks the phone could not keep are kept later', () async {
        final store = _MarklessStore();
        final b = await bench(store: store, radio: marked({1: 0x01, 9: 0}));
        store.fails = true;
        final (_, other) = await second(b, like: marked({1: 0, 9: 0}));
        await b.settle();
        expect(b.errors, isNotEmpty);
        await b.app.setFavourite(boId, on: true);
        expect(b.app.isFavourite(boId), isTrue);
        await b.settle();
        expect((on(b.radio), on(other)), ('1,9', '1,9'), reason: 'the radios get them all the same');
        expect(await store.setting(AppState.markedFromKey), isNull);
        store.fails = false;
        await b.hear([0x80, ...key(1)]);
        await b.app.setFavourite(boId, on: true);
        await b.settle();
        expect((await store.setting(AppState.markedFromKey))!.split(' '), hasLength(2));
        expect((await store.setting(AppState.favouritesKey))!.split(' '), hasLength(2));
      });

      test('marks whose keeping failed while earlier ones were still being kept are kept later', () async {
        final store = _MarklessStore();
        final b = await bench(store: store, radio: marked({1: 0, 9: 0}));
        await second(b, like: marked({1: 0, 9: 0}));
        await b.settle();
        store.gate = Completer<void>();
        final first = b.app.setFavourite(adaId, on: true);
        store.fails = true;
        await b.app.setFavourite(boId, on: true);
        await pumpEventQueue();
        store.fails = false;
        store.gate!.complete();
        store.gate = null;
        await first;
        // Nothing changes, but it asks for a pass.
        await b.app.setFavourite(boId, on: true);
        await b.settle();
        expect((await store.setting(AppState.favouritesKey))!.split(' '), hasLength(2));
      });

      test('a radio that lists somebody twice is not asked for ever', () async {
        final b = await bench(radio: marked({1: 0x01}));
        final twice = marked({1: 0x01})..contacts.add(contactFrame(seed: 1, name: 'P1'));
        final (link, _) = await second(b, like: twice);
        await b.settle();
        expect(written(link), lessThan(3));
      });

      test('a list read after its start failed is set then', () async {
        final b = await bench(radio: marked({1: 0x01}));
        final (link, other) = await second(b, like: marked({1: 0, 9: 0x01})..contactsAnswer = [[1, 2]]);
        await b.settle();
        expect(on(other), '9');
        other.contactsAnswer = null;
        link.fromRadio([0x81, ...key(9)]);
        await b.settle();
        b.app.sendDirect(b.app.contacts.contacts.first, 'hej');
        await b.settle();
        await b.settle();
        expect((on(other), b.app.isFavourite(boId)), ('1,9', true));
      });

      test('a marked repeater makes no favourites to show', () async {
        final b = await bench(radio: marked({1: 0, 3: 0x01}));
        await second(b, like: marked({3: 0x01}));
        await b.settle();
        expect(b.app.showsFavourites, isFalse);
      });

      test('one given to a radio gets the mark there', () async {
        final b = await bench(radio: marked({1: 0x01}));
        await b.app.store.keepConversation(adaId, title: 'Ada');
        final (link, other) = await second(b, like: Radio()..contacts = []);
        await b.settle();
        expect((on(other), written(link)), ('1', 1), reason: 'at once');
      });

      test('a full radio is set too', () async {
        final b = await bench(radio: marked({1: 0x01, 9: 0}));
        await b.app.store.keepConversation(boId, title: 'Bo');
        await b.app.store.keepConversation(adaId, title: 'Ada');
        final (_, other) = await second(b, like: Radio(room: 2)..contacts = [contactFrame(seed: 1, name: 'Ada'), contactFrame(seed: 3, name: 'Hill', type: 2, flags: 1)]);
        await b.settle();
        expect(on(other), '1,3');
      });
    });

    group('the one that sends', () {
      ChannelSlot prat(Bench b) => b.app.channels.slots.firstWhere((s) => s.name == '#prat');
      int sent(ScriptedLink link, [int command = cmdSendChannel]) => link.sent.where((f) => f[0] == command).length;

      test('is the first while it is there, the second at once when it goes', () async {
        final b = await bench();
        final (link, _) = await second(b);
        b.app.sendChannel(prat(b), 'ett');
        await b.settle();
        expect((sent(b.link), sent(link)), (1, 0));
        b.link.drop();
        await b.settle();
        expect(b.app.status.isStarted, isTrue);
        expect(b.app.session.selfInfo!.publicKey[0], 0xB0);
        b.app.sendChannel(prat(b), 'två');
        await b.settle();
        expect((sent(b.link), sent(link)), (1, 1));
        final [one, two] = await b.store.messages(pratId);
        expect([one.text, two.text], ['ett', 'två']);
        expect(two.radio, isNot(one.radio));
      });

      test('is the first again when it has been back for 10 seconds, not before', () async {
        final b = await bench();
        await second(b);
        final first = b.app.session;
        b.link.drop();
        await b.settle();
        await back(b);
        expect(first.isStarted, isTrue);
        await b.pass(const Duration(milliseconds: 9999));
        expect(b.app.session, isNot(first));
        await b.pass(const Duration(milliseconds: 1));
        expect(b.app.session, first);
      });

      test('stays the second while the first comes and goes, and one wait at a time is running', () async {
        final b = await bench();
        await second(b);
        final first = b.app.session;
        final timers = <int>{};
        for (var i = 0; i < 4; i++) {
          b.link.drop();
          await b.settle();
          await back(b);
          await b.pass(const Duration(seconds: 6));
          expect(b.app.session, isNot(first), reason: 'round $i');
          timers.add(b.timers.pending);
        }
        expect(timers, hasLength(1), reason: 'no round leaves a timer behind');
        await b.pass(const Duration(seconds: 4));
        expect(b.app.session, first);
      });

      test('is the first at once when the second goes during those 10 seconds', () async {
        final b = await bench();
        final (link, _) = await second(b);
        final first = b.app.session;
        b.link.drop();
        await b.settle();
        await back(b);
        link.drop();
        await b.settle();
        expect(b.app.session, first);
      });

      test('is not one whose link is up and that has not answered', () async {
        final b = await bench();
        final (link, radio) = await second(b, open: false);
        link.onSend = (_) => const [];
        await link.open();
        await b.settle();
        final first = b.app.session;
        b.link.drop();
        await b.settle();
        expect(b.app.session, first);
        expect(b.app.status.isStarted, isFalse);
        expect(radio.waiting, isEmpty);
      });

      test('a message under way stays with its own radio, and its news comes while another sends', () async {
        final b = await bench();
        final (link, _) = await second(b);
        b.link.drop();
        await b.settle();
        b.app.sendDirect(b.app.contacts.contacts.first, 'hej');
        await b.settle();
        await back(b);
        await b.pass(const Duration(seconds: 10));
        expect(b.app.session.selfInfo!.publicKey[0], isNot(0xB0));
        link.fromRadio(confirmedFrame(7));
        await b.settle();
        expect((sent(b.link, cmdSendDirect), sent(link, cmdSendDirect)), (0, 1));
        expect((await b.store.messages(adaId)).single.state, DeliveryState.delivered);
      });

      test('who listens is told of the change, also when the radios have the same name', () async {
        final b = await bench();
        await second(b);
        var contacts = 0, channels = 0;
        b.app.contactsChanged.listen((_) => contacts++);
        b.app.channelsChanged.listen((_) => channels++);
        b.statuses.clear();
        b.link.drop();
        await b.settle();
        expect(contacts, greaterThan(0));
        expect(channels, greaterThan(0));
        expect(b.statuses, isNotEmpty);
        expect(b.statuses.last.isStarted, isTrue);
      });

      test('the groups of both are listed, whichever sends', () async {
        final b = await bench();
        await second(b, slots: {0: channelFrame(0, '#bara-har', secret: List.filled(16, 0x77))});
        final both = b.app.radioGroups!;
        expect(both, contains(pratId));
        expect(both.length, b.app.channels.inUse.length + 1);
        b.link.drop();
        await b.settle();
        expect(b.app.radioGroups, containsAll(both));
      });

      test('the alarm and its all-clear go through it, and a radio that is not it is asked for nothing', () async {
        const lou = 'lou=1 chip=nrf52 has=sos power=off held=- region=off lowbatt=0';
        final b = await bench(radio: Radio(version: 'v1.19.0-lou-22')..console = {'lou': lou});
        final (_, radio) = await second(b, like: Radio(version: 'v1.19.0-lou-22')..console = {'lou': lou});
        expect(radio.consoleLines, isEmpty);
        final before = b.app.louSettings;
        b.link.drop();
        await b.settle();
        expect(radio.consoleLines, contains('lou'));
        expect(b.app.louSettings, isNotNull);
        expect(b.app.louSettings, isNot(before));
        final asked = b.radio.consoleLines.length;
        radio.console['sos clear'] = '> sent: !ALLCLEAR bat41%';
        await b.app.louSettings!.sendAllClear();
        expect(radio.consoleLines.last, 'sos clear');
        expect(b.radio.consoleLines, hasLength(asked));
      });

      group('and an alarm', () {
        const sos = 'lou=1 chip=nrf52 has=sos power=off held=- region=off lowbatt=0';

        /// The second sends and can send alarms; the first is a stock radio.
        Future<(Bench, ScriptedLink, Radio)> onSecond() async {
          final b = await bench();
          final (link, radio) = await second(b, like: Radio(version: 'v1.19.0-lou-22')..console = {'lou': sos});
          b.link.drop();
          await b.settle();
          return (b, link, radio);
        }

        Future<void> firstBack(Bench b) async {
          await back(b);
          await b.pass(const Duration(seconds: 11));
        }

        bool onFirst(Bench b) => b.app.session.selfInfo!.publicKey[0] != 0xB0;

        test('that is out stays with its radio until the all-clear, then the first takes over', () async {
          final (b, _, radio) = await onSecond();
          radio.console.addAll({'sos': '> sent: !SOS no GPS bat41%', 'sos clear': '> sent: !ALLCLEAR bat41%'});
          await b.app.alarm.send();
          expect(b.app.alarm.out, isTrue);
          await firstBack(b);
          expect(onFirst(b), isFalse);
          await b.app.alarm.allClear();
          await b.settle();
          expect(b.app.alarm.unfinished, isFalse);
          expect(onFirst(b), isTrue);
        });

        test('goes on through the next radio when its own is gone', () async {
          final (b, link, radio) = await onSecond();
          radio.console['sos'] = '> sent: !SOS no GPS bat41%';
          await b.app.alarm.send();
          await firstBack(b);
          link.drop();
          await b.settle();
          expect(onFirst(b), isTrue);
        });

        test('there is none of keeps nothing back', () async {
          final (b, _, _) = await onSecond();
          await firstBack(b);
          expect(onFirst(b), isTrue);
        });
      });

      group('and what a radio says of itself', () {
        const lou = 'lou=1 chip=nrf52 has=resend,sos power=off held=- region=off lowbatt=0';

        /// The second sends, and the first came back just now: 10 seconds until it takes over. The
        /// second answers nothing of [silent] until the test does.
        Future<(Bench, ScriptedLink, Radio)> leaving(bool Function(Uint8List) silent) async {
          final b = await bench();
          final (link, radio) = await second(b, like: Radio(version: 'v1.19.0-lou-22')..console = {'lou': lou, 'set resend 2': '> 2'});
          radio.before = (f) => silent(f) ? const [] : null;
          b.link.drop();
          await pumpEventQueue();
          await b.link.open();
          await pumpEventQueue();
          return (b, link, radio);
        }

        Future<void> after(Bench b, int seconds) async {
          b.timers.elapse(Duration(seconds: seconds));
          await pumpEventQueue();
        }

        void firstIsAlone(Bench b) {
          expect(b.app.session.selfInfo!.publicKey[0], isNot(0xB0));
          expect(b.app.lou, isNull);
          expect(b.app.louSettings, isNull);
        }

        test('is not taken for the first\'s when its settings come after the change', () async {
          final (b, link, _) = await leaving((f) => f[0] == 66);
          await after(b, 4);
          link.fromRadio([29, ...utf8.encode(lou)]);
          await pumpEventQueue();
          await after(b, 4);
          link.fromRadio([29, ...utf8.encode('> 2')]);
          await pumpEventQueue();
          await after(b, 2);
          link.fromRadio([29, ...utf8.encode('OK')]);
          await b.settle();
          firstIsAlone(b);
        });

        test('is not taken for the first\'s when its first line does', () async {
          final (b, link, radio) = await leaving((_) => false);
          b.link.drop();
          await b.settle();
          // Asked anew at its own start, 8 seconds into the wait of the first.
          await b.link.open();
          await b.settle();
          await after(b, 8);
          radio.before = (f) => f[0] == 66 ? const [] : null;
          unawaited(b.app.session.start());
          await pumpEventQueue();
          expect(utf8.decode(link.sent.last.sublist(1)), 'lou');
          await after(b, 2);
          link.fromRadio([29, ...utf8.encode(lou)]);
          await b.settle();
          firstIsAlone(b);
        });

        test('is not asked for when its lists are read after the change', () async {
          final (b, link, radio) = await leaving((_) => false);
          await b.settle();
          await after(b, 8);
          radio
            ..consoleLines.clear()
            ..before = (f) => f[0] == cmdGetContacts ? const [] : null;
          unawaited(b.app.session.start());
          await pumpEventQueue();
          await after(b, 2);
          radio.before = null;
          contactList(radio.contacts).forEach(link.fromRadio);
          await b.settle();
          firstIsAlone(b);
          expect(radio.consoleLines, isEmpty);
        });

        test('stands while another radio starts, and is asked for once at a change', () async {
          final b = await bench(radio: Radio(version: 'v1.19.0-lou-22')..console = {'lou': lou, 'set resend 2': '> 2'});
          final settings = b.app.louSettings;
          expect(settings, isNotNull);
          final (link, radio) = await second(b, open: false, like: Radio(version: 'v1.19.0-lou-22')..console = {'lou': lou});
          await link.open();
          await b.settle();
          expect(b.app.louSettings, same(settings));
          link.drop();
          b.link.drop();
          await b.settle();
          await link.open();
          await b.settle();
          expect(radio.consoleLines.where((line) => line == 'lou'), hasLength(2), reason: 'one round: at first, and with the settings');
        });
      });

      test('a repeater is asked through it', () async {
        final b = await bench();
        final (link, _) = await second(b);
        final first = b.app.remote;
        b.link.drop();
        await b.settle();
        unawaited(b.app.remote.login(ada, 'hemligt'));
        await pumpEventQueue();
        expect((sent(b.link, 26), sent(link, 26)), (0, 1));
        expect(b.app.remote, isNot(first));
        expect(b.app.remote, same(b.app.remote), reason: 'it keeps the clock it was told');
      });

      test('has the groups the phone copies before it is the one that sends', () async {
        final b = await bench();
        await b.store.keepConversation(ConversationId.parse('c:${ChannelList.hashtagId('#sol')}'), title: '#sol');
        final (link, radio) = await second(b);
        await b.settle();
        expect([for (final s in radio.slots.values) String.fromCharCodes(s)].where((s) => s.contains('#sol')), hasLength(1));
        final before = (sent(b.link, cmdSetChannel), sent(link, cmdSetChannel));
        expect(before.$2, 1);
        b.link.drop();
        await b.settle();
        expect((sent(b.link, cmdSetChannel), sent(link, cmdSetChannel)), before, reason: 'nothing is left to give');
      });

      test('groups kept from before stay listed while a radio has not been read', () async {
        final store = MemoryChatStore();
        await store.putSetting(AppState.radioGroupsKey, 'c:1111111111111111');
        final b = await bench(connect: false, store: store);
        final (link, _) = await second(b, open: false);
        await b.app.connect();
        await b.settle();
        final old = ConversationId.parse('c:1111111111111111');
        expect(b.app.radioGroups, containsAll([old, pratId]));
        await link.open();
        await b.settle();
        expect(b.app.radioGroups, isNot(contains(old)), reason: 'none of the two has it');
        expect(b.app.radioGroups, contains(pratId));
      });

      test('a list that is full on another radio takes nobody from this one', () async {
        final first = Radio(room: 10);
        final b = await bench(radio: first);
        final (link, _) = await second(b);
        for (var i = 0; i < 9; i++) {
          first.contacts.add(contactFrame(seed: 9 + i * 8, name: 'Ny $i', lastModified: 1700000200 + i));
          b.link.fromRadio([0x80, ...key(9 + i * 8)]);
        }
        await b.settle();
        expect(b.app.contacts.contacts, hasLength(10));
        link.fromRadio([0x90]);
        await b.settle();
        expect(first.removed, isEmpty);
      });
    });

    group('the region', () {
      /// The names of the regions a radio was given as its default, in order.
      List<String> given(ScriptedLink link) => [
        for (final f in link.sent)
          if (f[0] == cmdSetScope && f.length > 1) utf8.decode([for (final c in f.skip(1).take(31)) if (c != 0) c], allowMalformed: true),
      ];

      test('the owner chose is what the second is given first', () async {
        final b = await bench(country: 'SE');
        b.app.scope.chooseScope('vgr');
        await b.settle();
        final (link, _) = await second(b);
        expect(given(link).toSet(), {'vgr'});
      });

      test('chosen while one is in use is given to the other, both ways, and kept', () async {
        final b = await bench(country: 'SE');
        final (link, _) = await second(b);
        b.app.scope.chooseScope('vgr');
        await b.settle();
        expect((given(b.link).last, given(link).last), ('vgr', 'vgr'));
        b.link.drop();
        await b.settle();
        await b.link.open();
        await b.settle();
        b.app.scope.chooseScope('ost');
        await b.settle();
        expect((given(b.link).last, given(link).last), ('ost', 'ost'));
        expect(b.app.ownerScope, OwnerScope.named('ost'));
        expect((await b.store.loadOwnerScope()).name, 'ost');
      });

      test("a group's own goes with its messages through the second too", () async {
        final b = await bench(country: 'SE');
        b.app.groupRegions.set(pratId, GroupRegion.named('vgr'));
        final (link, _) = await second(b);
        b.link.drop();
        await b.settle();
        expect(given(link), isNot(contains('vgr')));
        b.app.sendChannel(b.app.channels.slots.firstWhere((s) => s.name == '#prat'), 'hej');
        await b.settle();
        expect(link.sent.any((f) => f[0] == 54), isTrue, reason: 'lent for the one message');
      });

      test('two choices in a row end as the last on both', () async {
        final b = await bench(country: 'SE');
        final (link, _) = await second(b);
        b.app.scope
          ..chooseScope('vgr')
          ..chooseScope('ost');
        await b.settle();
        expect((given(b.link).last, given(link).last), ('ost', 'ost'));
        expect((await b.store.loadOwnerScope()).name, 'ost');
      });

      test('both owe in one list: neither overwrites the other\'s', () async {
        final b = await bench();
        final parts = await b.app.addRadio(ScriptedLink());
        b.app.scope.restoreDebts({'a': (scope: 'x', command: Uint8List.fromList([1]), lent: 'se', learns: false)});
        parts.scope.restoreDebts({'b': (scope: 'y', command: Uint8List.fromList([2]), lent: 'se', learns: false)});
        await parts.scope.keepDebts!();
        expect(KeptScopeDebts.read(await b.store.setting(KeptScopeDebts.settingKey)).keys, ['a', 'b']);
      });

      Future<(String?, Set<String>)> kept(Bench b) async => (
        KeptRegion.read(await b.store.setting(KeptRegion.settingKey))?.$1,
        {for (final v in KeptVotes.read(await b.store.setting(KeptVotes.settingKey))) v.region},
      );

      test('the app learned is given to the second, and what either hears counts for both and is kept', () async {
        final b = await bench(country: 'SE');
        await b.hear(announcement('jkp'));
        final link = ScriptedLink(), radio = Radio();
        link.onSend = radio.answer;
        final parts = await b.app.addRadio(link);
        expect(parts.scope.choice.scope, 'jkp', reason: 'before it is started');
        await link.open();
        await b.settle();
        for (final repeater in [2, 3]) {
          link.fromRadio(announcement('ost', repeater: repeater));
          await b.settle();
        }
        expect((b.app.scope.choice.scope, parts.scope.choice.scope), ('ost', 'ost'));
        final (region, votes) = await kept(b);
        expect(region, 'ost');
        expect(votes, {'jkp', 'ost'});
        for (final repeater in [4, 5, 6, 7]) {
          await b.hear(announcement('vgr', repeater: repeater));
        }
        expect(parts.scope.choice.scope, 'vgr');
        b.link.drop();
        await b.settle();
        expect(b.app.scope, parts.scope);
        expect((await kept(b)).$1, 'vgr');
        expect((await kept(b)).$2, {'jkp', 'ost', 'vgr'});
      });

      test('one radio learned by itself goes with the change, unless the next one knows a newer', () async {
        final b = await bench(country: 'SE');
        final (link, _) = await second(b);
        // As a radio's own learning is taken in: nobody announced it.
        final first = b.app.scope;
        first.engine.adopt('jkp', b.app.session.now().millisecondsSinceEpoch);
        b.link.drop();
        await b.settle();
        expect(b.app.scope, isNot(first));
        expect(b.app.scope.choice.scope, 'jkp');
        expect(given(link).last, 'jkp');
        expect((await kept(b)).$1, 'jkp');
        b.timers.elapse(const Duration(minutes: 1));
        b.app.scope.engine.adopt('vgr', b.app.session.now().millisecondsSinceEpoch);
        await back(b);
        await b.pass(const Duration(seconds: 10));
        expect(b.app.scope, first);
        expect(first.choice.scope, 'vgr');
        first.learnedByAnother('ost', 5);
        expect(first.choice.scope, 'vgr', reason: 'an older one');
      });

      test('of the radio in use is the one kept, also when it was learned before the other wrote its own', () async {
        final b = await bench(country: 'SE');
        await b.hear(announcement('jkp'));
        await second(b);
        b.link.drop();
        await b.settle();
        // As when the second's own two misses drop the region: the first still holds it.
        await b.store.putSetting(KeptRegion.settingKey, null);
        await b.link.open();
        await b.settle();
        await b.pass(const Duration(seconds: 10));
        expect((await kept(b)).$1, 'jkp');
      });
    });

    test('a message both radios hear is kept once, in the same group, though it has another slot in each', () async {
      final b = await bench();
      final (link, radio) = await second(b);
      final heard = <Arrival>[];
      b.app.arrivals.listen(heard.add);
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: hej', time: 1234));
      await hand(b, link, radio, channelMessageFrame(channel: 1, text: 'Bo: hej', time: 1234));
      expect(await b.texts(pratId), ['hej']);
      expect(heard, hasLength(1), reason: 'and told of once');
    });

    test('what only one hears comes from both, each message with the radio it came through', () async {
      final b = await bench();
      final (link, radio) = await second(b);
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: ett', time: 1));
      await hand(b, link, radio, channelMessageFrame(channel: 1, text: 'Bo: två', time: 2));
      expect(await b.texts(pratId), ['ett', 'två']);
      final [first, last] = await b.store.messages(pratId);
      expect(first.radio, isNotNull);
      expect(last.radio, isNotNull);
      expect(last.radio, isNot(first.radio));
    });

    test('its messages come while the first is off', () async {
      final b = await bench();
      final (link, radio) = await second(b);
      b.link.drop();
      await b.settle();
      await hand(b, link, radio, channelMessageFrame(channel: 1, text: 'Bo: två', time: 2));
      await hand(b, link, radio, directFrame(seed: 1, text: 'bara till dig', time: 3));
      expect(await b.texts(pratId), ['två']);
      expect(await b.texts(adaId), ['bara till dig']);
      expect(b.app.link.state, LinkState.off);
    });

    test('a first radio that never answers holds up nothing that comes through the second', () async {
      final b = await bench(connect: false);
      b.radio
        ..waiting.add(channelMessageFrame(channel: 2, text: 'Bo: väntar', time: 1))
        ..before = (f) => f[0] == cmdGetContacts ? const [] : null;
      unawaited(b.app.connect());
      await pumpEventQueue();
      expect(b.radio.waiting, hasLength(1), reason: 'its message stays there until its groups are known');
      final (link, radio) = await second(b, open: false);
      await link.open();
      radio.waiting.add(channelMessageFrame(channel: 1, text: 'Bo: två', time: 2));
      link.fromRadio([0x83]);
      await pumpEventQueue();
      await pumpEventQueue();
      expect(await b.texts(pratId), ['två']);
    });

    test('its message waits for its own groups, not for the first radio\'s', () async {
      final b = await bench();
      final (link, radio) = await second(b, open: false);
      radio
        ..waiting.add(channelMessageFrame(channel: 1, text: 'Bo: tidigt', time: 2))
        ..before = (f) => f[0] == cmdGetChannel ? [[1, 4]] : null;
      await link.open();
      await pumpEventQueue();
      expect(radio.waiting, isEmpty);
      link.drop();
      await b.settle();
      expect(b.app.unplaced, 1);
      await b.app.channels.read();
      await b.settle();
      expect(b.app.unplaced, 1, reason: 'the first radio\'s groups say nothing of the second\'s slots');
      radio.before = null;
      await link.open();
      await b.settle();
      expect(await b.texts(pratId), ['tidigt']);
      expect(b.app.unplaced, 0);
    });

    for (final lost in [0, 1]) {
      test('gone at its first start before its groups are known: its messages are still in it, $lost answers lost before', () async {
        final b = await bench();
        final (link, radio) = await second(b, open: false);
        var left = lost;
        radio
          ..waiting.addAll([channelMessageFrame(channel: 1, text: 'Bo: tidigt', time: 2), directFrame(seed: 1, text: 'till dig', time: 3)])
          ..before = (f) {
            if (f[0] != cmdGetChannel || f[1] != 1) return null;
            if (left-- <= 0) link.drop();
            return const [];
          };
        await link.open();
        for (var i = 0; i < 20; i++) {
          await pumpEventQueue();
          b.timers.elapse(const Duration(seconds: 1));
        }
        await b.settle();
        expect((link.state, radio.waiting.length, b.app.unplaced), (LinkState.off, 2, 0));
        await b.receive(channelMessageFrame(channel: 2, text: 'Ada: hos ett', time: 4));
        expect(await b.texts(pratId), ['hos ett'], reason: 'the first radio is not held up');
        radio.before = null;
        await link.open();
        await b.settle();
        expect(await b.texts(pratId), unorderedEquals(['hos ett', 'tidigt']));
        expect(await b.texts(adaId), ['till dig']);
        expect((radio.waiting.length, b.app.unplaced), (0, 0));
      });
    }

    test('a message keeps the path its own radio heard, not the other\'s', () async {
      final b = await bench();
      final (link, radio) = await second(b);
      final prat = b.app.channels.slots.firstWhere((s) => s.index == 2);
      await b.hear(heardFrame(rssi: 0xA6, path: [0x4C], payload: [prat.hash, 1, 2, 3]));
      await hand(b, link, radio, channelMessageFrame(channel: 1, text: 'Bo: två', time: 2, pathLength: 1));
      expect((await b.store.messages(pratId)).single.hops, isNull);
      await b.receive(channelMessageFrame(channel: 2, text: 'Bo: ett', time: 3, pathLength: 1));
      expect((await b.store.messages(pratId)).last.hops, [0x4C]);
      link.fromRadio(heardFrame(rssi: 0xA6, path: [0x5A], payload: [prat.hash, 1, 2, 3]));
      await hand(b, link, radio, channelMessageFrame(channel: 1, text: 'Bo: tre', time: 4, pathLength: 1));
      expect((await b.store.messages(pratId)).last.hops, [0x5A]);
    });

    test('a sender it does not know yet is found when it lists them', () async {
      final b = await bench();
      final (link, radio) = await second(b);
      await hand(b, link, radio, directFrame(seed: 9, text: 'vem?', time: 3));
      radio.contacts.add(contactFrame(seed: 9, name: 'Eva'));
      await hand(b, link, radio, directFrame(seed: 9, text: 'jag', time: 4));
      final eva = (await b.store.conversations()).singleWhere((c) => c.title == 'Eva');
      expect(await b.texts(eva.id), ['vem?', 'jag']);
    });

    test('a sender only the first radio knows is found by its contacts', () async {
      final b = await bench();
      final (link, radio) = await second(b);
      radio.contacts = [];
      link.drop();
      await link.open();
      await b.settle();
      await hand(b, link, radio, directFrame(seed: 1, text: 'hej', time: 3));
      expect(await b.texts(adaId), ['hej']);
    });

    test('a sender without a name in the first radio gets the one the second has', () async {
      final b = await bench(radio: Radio()..contacts = [contactFrame(seed: 1, name: '')]);
      final (link, radio) = await second(b);
      await hand(b, link, radio, directFrame(seed: 1, text: 'hej', time: 3));
      expect((await b.store.conversations()).singleWhere((c) => c.id == adaId).title, 'Ada');
    });

    test('a sender without a name in any radio still gets a chat of their own', () async {
      final b = await bench(radio: Radio()..contacts = [contactFrame(seed: 1, name: '')]);
      await b.receive(directFrame(seed: 1, text: 'hej', time: 3));
      expect(await b.texts(adaId), ['hej']);
    });

    test('the first radio\'s names are the titles, whatever the second still calls them', () async {
      final b = await bench();
      final (link, radio) = await second(b);
      radio.contacts = [contactFrame(seed: 1, name: 'Ada gammal'), contactFrame(seed: 9, name: 'Eva')];
      radio.slots[1] = channelFrame(1, 'Prat gammal', secret: secret);
      link.drop();
      await link.open();
      await b.settle();
      final told = <String>[];
      b.app.arrivals.listen((arrival) => told.add(arrival.title));
      await hand(b, link, radio, directFrame(seed: 1, text: 'hej', time: 3));
      await hand(b, link, radio, channelMessageFrame(channel: 1, text: 'Bo: hej', time: 4));
      await hand(b, link, radio, directFrame(seed: 9, text: 'hej', time: 5));
      expect(told, ['Ada', '#prat', 'Eva']);
      final titles = [for (final conversation in await b.store.conversations()) conversation.title];
      expect(titles, containsAll(['Ada', '#prat', 'Eva']));
      expect(titles, isNot(anyElement(contains('gammal'))));
    });

    test('no message is sent by holding it, and nobody given or taken away: only the phone\'s groups come', () async {
      final b = await bench();
      await b.store.keepConversation(ConversationId.channel(ChannelSlot.parse(Uint8List.fromList(channelFrame(3, '#ny', secret: hashtagSecret('#ny'))))), title: '#ny');
      final (link, _) = await second(b);
      const quiet = {cmdSendChannel, cmdSendDirect, cmdAddUpdateContact, cmdRemoveContact};
      await b.settle();
      expect(link.sent.map((f) => f[0]).where(quiet.contains), isEmpty);
      expect(link.sent.where((f) => f[0] == cmdSetChannel), hasLength(1), reason: '#ny');
      final id = b.app.sendChannel(b.app.channels.slots.firstWhere((s) => s.index == 2), 'hej');
      await b.settle();
      expect(id, isNotNull);
      expect(link.sent.map((f) => f[0]).where(quiet.contains), isEmpty, reason: 'the first radio sends');
      expect(b.count(cmdSendChannel), 1);
    });

    test('added while the app closes, it is not started', () async {
      final b = await bench();
      final link = ScriptedLink();
      link.onSend = Radio().answer;
      await link.open();
      final adding = b.app.addRadio(link);
      await b.app.dispose();
      await adding;
      await pumpEventQueue();
      expect(link.sent, isEmpty);
    });

    test('added when its link is up already, it is started at once', () async {
      final b = await bench();
      final link = ScriptedLink(), radio = Radio();
      link.onSend = radio.answer;
      await link.open();
      final parts = await b.app.addRadio(link);
      await b.settle();
      expect(parts.session.isStarted, isTrue);
      expect(parts.channels.isCurrent, isTrue);
    });

    test('the same number from two outboxes is two messages in the store', () async {
      final b = await bench();
      final link = ScriptedLink(), radio = Radio();
      link.onSend = radio.answer;
      await link.open();
      final parts = await b.app.addRadio(link);
      await b.settle();
      final prat = b.app.channels.slots.firstWhere((s) => s.index == 2);
      final first = b.app.sendChannel(prat, 'från ett');
      final second = parts.outbox.sendChannel(prat, 'från två');
      parts.sent[second] = (pratId, prat.name, null);
      await b.settle();
      expect(second, first, reason: 'each outbox counts from 1');
      expect(await b.texts(pratId), ['från ett', 'från två']);
    });

    test('it too knows whether the app is in front', () async {
      final front = FakeLifecycle()..toBack();
      final app = await AppState.open(ScriptedLink(), MemoryChatStore(), lifecycle: front);
      final parts = await app.addRadio(ScriptedLink());
      expect(parts.scope.inFront, isFalse);
      front.toFront();
      await pumpEventQueue();
      expect([app.scope.inFront, parts.scope.inFront], [true, true]);
      await app.dispose();
    });

    test('a store that fails on its message is told of, and the next is kept', () async {
      final store = FailingStore();
      final b = await bench(store: store);
      final (link, radio) = await second(b);
      store.failures = 1;
      await hand(b, link, radio, channelMessageFrame(channel: 1, text: 'Bo: ett', time: 1));
      await hand(b, link, radio, channelMessageFrame(channel: 1, text: 'Bo: två', time: 2));
      expect(await b.texts(pratId), ['två']);
      expect(b.errors, hasLength(1));
    });

    group('the owner\'s own message', () {
      /// Sends [text] to #prat through the first radio. Gives its name and the message as stored.
      Future<(String, StoredMessage)> send(Bench b, String text) async {
        b.app.sendChannel(b.app.channels.slots.firstWhere((s) => s.index == 2), text);
        await b.settle();
        return (b.app.session.selfInfo!.name, (await b.store.messages(pratId)).last);
      }

      List<int> echo(String name, String text, int time) => channelMessageFrame(channel: 1, text: '$name: $text', time: time);

      test('heard by the second radio is not shown again, and not told of', () async {
        final b = await bench();
        final (link, radio) = await second(b);
        final heard = <Arrival>[];
        b.app.arrivals.listen(heard.add);
        final (name, mine) = await send(b, 'hej');
        await hand(b, link, radio, echo(name, 'hej', mine.senderTime));
        expect(await b.texts(pratId), ['hej']);
        expect(heard, isEmpty);
      });

      test('handed over after a restart of the app is known by the store', () async {
        final store = MemoryChatStore();
        final first = await bench(store: store);
        final (name, mine) = await send(first, 'hej');
        final b = await bench(store: store);
        final (link, radio) = await second(b);
        await hand(b, link, radio, echo(name, 'hej', mine.senderTime));
        expect(await b.texts(pratId), ['hej']);
      });

      test('heard before the store has it is known all the same', () async {
        final store = GatedStore();
        final b = await bench(store: store);
        final (link, radio) = await second(b);
        store.gate = Completer<void>();
        b.radio.waiting.add(channelMessageFrame(channel: 2, text: 'Bo: före', time: 1));
        b.link.fromRadio([0x83]);
        await pumpEventQueue();
        int? time;
        b.app.outbox.updates.listen((message) => time ??= message.senderTime);
        b.app.sendChannel(b.app.channels.slots.firstWhere((s) => s.index == 2), 'hej');
        await pumpEventQueue();
        expect(await b.texts(pratId), isEmpty, reason: 'the store is still busy with the message before');
        radio.waiting.add(echo(b.app.session.selfInfo!.name, 'hej', time!));
        link.fromRadio([0x83]);
        await pumpEventQueue();
        store.gate!.complete();
        await b.settle();
        expect(await b.texts(pratId), ['före', 'hej']);
      });

      for (final (what, name, text, later) in [
        ('a stranger with the same words in the same second', 'Bo', 'hej', 0),
        ('the owner\'s name with other words', null, 'hej igen', 0),
        ('the owner\'s name and words at another time', null, 'hej', 1),
      ]) {
        test('$what is shown', () async {
          final b = await bench();
          final (link, radio) = await second(b);
          final (own, mine) = await send(b, 'hej');
          await hand(b, link, radio, echo(name ?? own, text, mine.senderTime + later));
          expect(await b.texts(pratId), ['hej', text]);
        });
      }

      for (final name in ['Räven: ficka', '[SE] Räven', 'Räven:']) {
        test('is known when the radio is called $name', () async {
          final radioOne = Radio();
          final link = ScriptedLink();
          final b = await bench(radio: radioOne, link: link, connect: false);
          final answers = link.onSend!;
          link.onSend = (f) => f[0] == cmdAppStart ? [selfInfoFrame(name: name)] : answers(f);
          await b.app.connect();
          await b.settle();
          final (other, radio) = await second(b);
          final (_, mine) = await send(b, 'hej: du');
          await hand(b, other, radio, echo(name, 'hej: du', mine.senderTime));
          expect(await b.texts(pratId), ['hej: du']);
        });
      }

      test('is known when the radio that sent it is off, and when it has a new name', () async {
        final b = await bench();
        final (link, radio) = await second(b);
        final (name, mine) = await send(b, 'hej');
        await b.app.setRadioName('Nytt');
        await hand(b, link, radio, echo(name, 'hej', mine.senderTime));
        b.link.drop();
        await b.settle();
        await hand(b, link, radio, echo(name, 'hej', mine.senderTime));
        expect(await b.texts(pratId), ['hej']);
      });

      test('with one radio nothing is hidden: a namesake with the same words in the same second is shown', () async {
        final b = await bench();
        final (name, mine) = await send(b, 'hej');
        await b.receive(channelMessageFrame(channel: 2, text: '$name: hej', time: mine.senderTime));
        expect(await b.texts(pratId), ['hej', 'hej']);
      });

      test('sent with another app, it was never kept here and is shown', () async {
        final b = await bench();
        final (link, radio) = await second(b);
        await hand(b, link, radio, echo('Bo', 'hej', 7));
        await hand(b, link, radio, echo(b.app.session.selfInfo!.name, 'hej', 7));
        expect(await b.texts(pratId), ['hej', 'hej']);
      });

      test('in another group is shown', () async {
        final b = await bench();
        final (link, radio) = await second(b);
        final (name, mine) = await send(b, 'hej');
        await hand(b, link, radio, channelMessageFrame(channel: 0, text: '$name: hej', time: mine.senderTime));
        final public = (await b.store.conversations()).singleWhere((c) => c.title == 'Public');
        expect(await b.texts(public.id), ['hej']);
      });
    });

    test('put away with the first: no timer is left and nothing more is stored', () async {
      final b = await bench();
      final (link, radio) = await second(b);
      await b.app.dispose();
      radio.waiting.add(channelMessageFrame(channel: 1, text: 'Bo: sent', time: 9));
      final asked = link.sent.length;
      link.fromRadio([0x83]);
      await pumpEventQueue();
      expect(link.sent, hasLength(asked));
      expect(b.timers.pending, 0);
      expect(link.state, LinkState.connected);
    });
  });

  test('put away, it stops every timer, stores nothing more and closes the store', () async {
    final b = await bench();
    var closed = false;
    b.store.changes.listen((_) {}, onDone: () => closed = true);
    await b.app.dispose();
    await pumpEventQueue();
    expect(closed, isTrue);
    expect(b.timers.pending, 0);
    b.radio.waiting.add(directFrame(text: 'för sent'));
    b.link.fromRadio([0x83]);
    await pumpEventQueue();
    expect(b.count(cmdNextMessage), 3, reason: 'only those at the start: the inbox\'s, one before the groups are copied, one before the tidying');
    expect(b.link.state, LinkState.connected, reason: 'the link is not the app state\'s to close');
  });
}

/// A store that cannot keep the favourites while [fails].
class _MarklessStore extends MemoryChatStore {
  bool fails = false;

  /// When set, a save that began waits for it.
  Completer<void>? gate;

  @override
  Future<void> putSetting(String key, String? value) async {
    if (fails && key.startsWith('people.favourites')) throw StateError('full');
    if (gate case final gate?) await gate.future;
    return super.putSetting(key, value);
  }
}
