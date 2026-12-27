import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/app/secrets.dart';
import 'package:stafett/src/firstrun/start_connect.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/radio/radio_session.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../radio/support.dart';
import '../scope/scope_controller_test.dart' show announcement, cmdGetScope, cmdSetScope, setScope;

const cmdAddUpdateContact = 9;
const cmdRemoveContact = 15;

final secret = List<int>.generate(16, (i) => 0xC0 + i);
final otherSecret = List<int>.generate(16, (i) => 0x30 + i);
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
  ScriptedLink? link,
  ChatStore? store,
  String? country,
  bool connect = true,
  Radio? radio,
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

/// A store whose next [failures] calls to store an incoming message fail.
class FailingStore extends MemoryChatStore {
  int failures = 0;

  @override
  Future<bool> addIncoming(ConversationId id, IncomingMessage message, {required String title, Uint8List? hops, double? snr, int? rssi}) {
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

/// A store that takes its time to store an incoming message.
class SlowStore extends MemoryChatStore {
  @override
  Future<bool> addIncoming(ConversationId id, IncomingMessage message, {required String title, Uint8List? hops, double? snr, int? rssi}) async {
    await pumpEventQueue();
    return super.addIncoming(id, message, title: title);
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
    List<int> hashtagSecret(String name) => sha256.convert(utf8.encode(name)).bytes.sublist(0, 16);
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

    test('a private group stays on its radio: it is not written to another, and is listed only with it', () async {
      final hemlig = channelFrame(1, 'Hemlig', secret: otherSecret.reversed.toList());
      final hemligId = idOf(hemlig);
      final radio1 = Radio()..slots = {0: publicFrame, 1: hemlig, 2: channelFrame(2, '#prat', secret: secret)};
      final b = await bench(radio: radio1);
      expect(await kept(b), containsAll([hemligId, pratId]));
      final radio2 = Radio()..slots = {0: publicFrame};
      final sentBefore = b.count(cmdSetChannel);
      await switchTo(b, radio2);
      expect(b.count(cmdSetChannel), sentBefore, reason: 'a private group, and a # name whose key is not its name');
      expect(names(radio2), ['Public']);
      expect(b.app.lists(hemligId, 'Hemlig'), isFalse);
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

    test('on another radio a message sent again waits until that one\'s groups are read, and goes to its place there', () async {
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
      expect(places(), [1, 2]);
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
    expect(b.count(cmdNextMessage), 2, reason: 'only those at the start: the inbox\'s, and one more before the tidying');
    expect(b.link.state, LinkState.connected, reason: 'the link is not the app state\'s to close');
  });
}
