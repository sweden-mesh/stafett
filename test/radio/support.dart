import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/radio/radio_session.dart';

const cmdAppStart = 1;
const cmdSetTime = 6;
const cmdSetName = 8;
const cmdDeviceQuery = 22;

List<int> u32(int v) => (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
List<int> i32(int v) => (ByteData(4)..setInt32(0, v, Endian.little)).buffer.asUint8List();
List<int> padded(String text, int size) => [...utf8.encode(text), ...List.filled(size - utf8.encode(text).length, 0)];

final publicKey = List<int>.generate(32, (i) => 0xA0 + i);

/// Response 13 as companion firmware 1.17.1 writes it: 82 bytes.
List<int> deviceInfoFrame({int halfContacts = 175, int channels = 40, String version = 'v1.17.1'}) => [
  13, 14, halfContacts, channels, ...u32(123456),
  ...padded('14 Aug 2026', 12),
  ...padded('Heltec V3', 40),
  ...padded(version, 20),
  1, 2,
];

/// Response 5 as companion firmware 1.17.1 writes it.
List<int> selfInfoFrame({String name = 'Räven', int spreadingFactor = 8}) => [
  5, 1, 0xFE, 22, ...publicKey,
  ...i32(57782614), ...i32(-14161900),
  3, 1, 0x25, 1,
  ...u32(869618), ...u32(62500), spreadingFactor, 8,
  ...utf8.encode(name),
];

const ok = [0];

/// A radio that answers the start, and a name change with OK. [answers] replaces the answer to a
/// command code.
Iterable<List<int>> Function(Uint8List) radio([Map<int, List<List<int>>> answers = const {}]) {
  return (frame) =>
      answers[frame[0]] ??
      switch (frame[0]) {
        cmdDeviceQuery => [deviceInfoFrame()],
        cmdAppStart => [selfInfoFrame()],
        cmdSetTime => [ok],
        cmdSetName => [ok],
        _ => const <List<int>>[],
      };
}

final phoneTime = DateTime.utc(2026, 12, 3, 12, 0, 0, 900);

RadioSession sessionOn(ScriptedLink link, {Duration timeout = const Duration(milliseconds: 40)}) =>
    RadioSession(link, now: () => phoneTime, timeout: timeout);

Future<(ScriptedLink, RadioSession)> started([Map<int, List<List<int>>> answers = const {}]) async {
  final link = ScriptedLink()..onSend = radio(answers);
  await link.open();
  final session = sessionOn(link);
  await session.start();
  return (link, session);
}

const cmdGetContacts = 4;
const cmdNextMessage = 10;
const cmdContactByKey = 30;
const cmdGetChannel = 31;
const cmdSetChannel = 32;

List<int> key(int seed) => List<int>.generate(32, (i) => (seed + i) & 0xFF);

/// A contact as companion firmware 1.17.1 writes it: 148 bytes. [code] 3 as an answer, 0x8A as a push.
List<int> contactFrame({
  int code = 3,
  int seed = 1,
  int type = 1,
  int flags = 0,
  int pathLength = 0xFF,
  List<int> path = const [],
  String name = 'Ada',
  int lastAdvert = 1700000000,
  int lat = 0,
  int lon = 0,
  int lastModified = 1700000100,
}) => [
  code, ...key(seed), type, flags, pathLength,
  ...path, ...List.filled(64 - path.length, 0xEE),
  ...padded(name, 32),
  ...u32(lastAdvert), ...i32(lat), ...i32(lon), ...u32(lastModified),
];

List<List<int>> contactList(List<List<int>> contacts, {int newest = 1700000100}) => [
  [2, ...u32(contacts.length)],
  ...contacts,
  [4, ...u32(newest)],
];

/// Response 18. The bytes after the name's zero are leftovers, as the firmware's strcpy leaves them.
List<int> channelFrame(int index, String name, {List<int>? secret}) => [
  18, index,
  ...utf8.encode(name), 0, ...List.filled(31 - utf8.encode(name).length, 0x55),
  ...(secret ?? List.filled(16, 0)),
];

List<int> directFrame({
  bool v3 = true,
  int snr = 0,
  int seed = 1,
  int pathLength = 0xFF,
  int type = 0,
  int time = 1700000200,
  List<int> extra = const [],
  String text = 'hej',
}) => [
  ...(v3 ? [16, snr, 0, 0] : [7]),
  ...key(seed).sublist(0, 6), pathLength, type, ...u32(time), ...extra, ...utf8.encode(text),
];

List<int> channelMessageFrame({
  bool v3 = true,
  int snr = 0,
  int flags = 0,
  int channel = 0,
  int pathLength = 0xFF,
  List<int> path = const [],
  int type = 0,
  int time = 1700000300,
  String text = 'Ada: hej',
}) => [
  ...(v3 ? [17, snr, flags, 0] : [8]),
  channel, pathLength, ...path, type, ...u32(time), ...utf8.encode(text),
];

const noMoreMessages = [10];

/// Timers that fire when a test says time has passed, so no test waits.
class FakeTimers {
  Duration time = Duration.zero;
  final List<FakeTimer> _waiting = [];

  /// How many timers wait to fire.
  int get pending => _waiting.length;

  Timer call(Duration wait, void Function() then) {
    final timer = FakeTimer(this, time + wait, then);
    _waiting.add(timer);
    return timer;
  }

  /// Lets [span] pass and fires what falls due, earliest first.
  void elapse(Duration span) {
    final until = time + span;
    while (true) {
      final due = _waiting.where((t) => t.due <= until).toList()..sort((a, b) => a.due.compareTo(b.due));
      if (due.isEmpty) break;
      _waiting.remove(due.first);
      time = due.first.due;
      due.first.then();
    }
    time = until;
  }
}

class FakeTimer implements Timer {
  FakeTimer(this.timers, this.due, this.then);

  final FakeTimers timers;
  final Duration due;
  final void Function() then;

  @override
  void cancel() => timers._waiting.remove(this);

  @override
  bool get isActive => timers._waiting.contains(this);

  @override
  int get tick => 0;
}

const cmdSendDirect = 2;
const cmdSendChannel = 3;
const cmdResetPath = 13;

/// Response 6: the radio sent a direct message.
List<int> sentFrame({bool flood = false, int code = 0x11223344, int wait = 4000}) => [6, flood ? 1 : 0, ...u32(code), ...u32(wait)];

/// Push 0x82: the receiver confirmed.
List<int> confirmedFrame(int code) => [0x82, ...u32(code), ...u32(1234)];

/// Push 0x88: a packet heard on the air. Route 1 is a flood, 2 direct, 0 and 3 carry transport codes.
List<int> heardFrame({
  int snr = 0,
  int rssi = 0xA6,
  int route = 1,
  int type = 5,
  List<int> path = const [0x4C],
  int? pathLength,
  required List<int> payload,
}) => [
  0x88, snr, rssi, (type << 2) | route,
  if (route == 0 || route == 3) ...[1, 2, 3, 4],
  pathLength ?? path.length, ...path, ...payload,
];
