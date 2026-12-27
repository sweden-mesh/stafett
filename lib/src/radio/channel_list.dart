import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../connector/meshcore_protocol.dart';
import 'device_info.dart';
import 'group_link.dart';
import 'radio_exception.dart';
import 'radio_session.dart';

/// One of the radio's channel slots. The channel's secret is read from the frame only to tell an
/// empty slot from a used one and to work out [hash], and is not kept.
///
/// The layout is the companion firmware's (MyMesh.cpp, CMD_GET_CHANNEL), response 18:
/// ```
///  0       18
///  1       slot index
///  2..33   name, text, zero ended; the bytes after the zero are leftovers and mean nothing
/// 34..49   secret, 16 bytes
/// ```
/// A frame shorter than 50 bytes is refused. The firmware has no word for "empty": it answers for
/// every slot it has. A slot with no name and a secret of only zeros is empty, as in upstream's
/// client.
class ChannelSlot {
  const ChannelSlot({
    required this.index,
    required this.name,
    required this.isEmpty,
    required this.hash,
    required this.id,
    this.isPrivate = false,
    Uint8List? secret,
  }) : _secret = secret;

  static const int frameLength = 50;

  final int index;
  final String name;
  final bool isEmpty;

  /// The byte that every packet of the channel starts with on the air: the first byte of the
  /// SHA-256 of the secret (BaseChatMesh::setChannel). Anyone in range can read it; it is how a
  /// repeat of a sent message is told from other channels' traffic.
  final int hash;

  /// What the channel is, whatever slot it sits in and whatever it is called: the first 8 bytes of
  /// the same SHA-256, as 16 hex digits. Two slots with the same secret are the same channel. The
  /// secret cannot be worked out from it.
  final String id;

  /// A group that is entered with a key, not by a name anyone can type: its name has no `#`, and
  /// it is not MeshCore's "Public", whose key everybody has.
  final bool isPrivate;

  /// The key of MeshCore's public group, the same on every radio.
  static const List<int> publicGroupSecret = [
    0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72,
  ];

  final Uint8List? _secret;

  /// The group as it can be handed to someone else: its name and key. Only for a private group,
  /// and only for showing its code on the owner's own screen. The key goes nowhere else.
  GroupLink? get invitation {
    final secret = _secret;
    return isPrivate && secret != null ? GroupLink.fromParts(name, base64.encode(secret)) : null;
  }

  /// Throws [RadioBadFrame] when [frame] is too short.
  static ChannelSlot parse(Uint8List frame) {
    if (frame.length < frameLength) throw RadioBadFrame('channel info', frame.length, frameLength);
    final name = fixedText(frame, 2, 32);
    return ChannelSlot(
      index: frame[1],
      name: name,
      isEmpty: name.isEmpty && frame.sublist(34, 50).every((b) => b == 0),
      hash: sha256.convert(frame.sublist(34, 50)).bytes[0],
      id: sha256.convert(frame.sublist(34, 50)).toString().substring(0, 16),
      isPrivate: name.isNotEmpty && !name.startsWith('#') && !_same(frame.sublist(34, 50), publicGroupSecret),
      secret: Uint8List.fromList(frame.sublist(34, 50)),
    );
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  String toString() => isEmpty ? 'ChannelSlot($index, empty)' : 'ChannelSlot($index, $name)';
}

/// What was known of a slot when a message was taken from the radio ([ChannelList.seen]): the channel in it, null
/// when that was not known or there was none, how many times the app had given the slot a channel, and the
/// public key of the radio.
class SlotSeen {
  const SlotSeen(this.channel, this.given, this.radio);
  final ChannelSlot? channel;
  final int given;
  final Uint8List? radio;
}

/// The radio's channel slots.
///
/// [read], [joinHashtag], [joinPrivate], [leave] and [atSlot] run one at a time, in the order they were asked
/// for: each decides from the whole list what to write, so two at once could take the same slot. One
/// that waits when the link goes fails with [RadioNotStarted], and nothing of it reaches the radio
/// that is started next: a start waits for the radio's answers, and its turn comes before them.
///
/// When one of them leaves the list not [isCurrent] while the radio is started, the slots are read again by
/// themselves: after [readAgainAfter], then after twice as long each time, [readAgainMost] at most. It is a
/// question to the owner's own radio, and nothing goes on the air.
class ChannelList {
  ChannelList(this.session);

  /// The firmware's "not found": the answer for a slot index it does not have.
  static const int errorNotFound = 2;

  static const Duration readAgainAfter = Duration(seconds: 10);
  static const Duration readAgainMost = Duration(minutes: 5);

  final RadioSession session;

  Timer? _again;
  Duration _wait = readAgainAfter;

  /// The [RadioSession.startCount] that [_wait] is about.
  int? _waitIn;

  /// Takes every message that waits in the radio, before a free slot gets a channel. A message says only which
  /// slot it came in on: one from the slot's last channel would else be read as one from the new. While the slot
  /// is empty no more of them come.
  Future<void> Function() takeWaiting = () async {};

  /// How many times each slot of each radio was given a channel here. The app gives all its lists the same one: a
  /// message can wait while another radio is behind its list, and its own radio come back behind another.
  Map<(String, int), int> given = {};

  static (String, int) _place(Uint8List? radio, int index) => (base64.encode(radio ?? const []), index);

  final StreamController<void> _changed = StreamController<void>.broadcast();
  Future<void> _turn = Future<void>.value();
  List<ChannelSlot> _slots = const [];

  /// The public key of the radio that [_slots] were read from.
  Uint8List? _readFrom;

  /// The [RadioSession.startCount] that [_slots] were read in. Null when what the radio has now is not
  /// known: before the first reading, and after a slot was written and could not be read back.
  int? _readIn;

  /// Whether the list was read since the radio's last start. One read earlier may be out of date:
  /// another phone can have changed the radio's groups meanwhile.
  bool get isCurrent => _readIn == session.startCount;

  /// Every slot read, empty ones too, in order. Cannot be changed. Empty when another radio has
  /// been started since: a slot can be another group there, so its own slots are read first. While
  /// no radio is started it is the list last read.
  List<ChannelSlot> get slots {
    final now = session.selfInfo?.publicKey, then = _readFrom;
    return now == null || then == null || listEquals(now, then) ? _slots : const [];
  }

  /// The public key of the radio that the list was last read from. Null before the first reading.
  Uint8List? get readFrom => _readFrom;

  /// The slots that hold a channel.
  List<ChannelSlot> get inUse => List.unmodifiable(slots.where((s) => !s.isEmpty));

  ChannelSlot? _channelIn(int index) => slots.where((slot) => slot.index == index && !slot.isEmpty).firstOrNull;

  /// To be asked for when a message is taken from the radio, and given to [channelOf] when it is stored. [from] is
  /// the public key of the radio it came from: the link can be gone when it is handed on, and the key with it.
  SlotSeen seen(int index, {Uint8List? from}) {
    final radio = from ?? session.selfInfo?.publicKey;
    return SlotSeen(isCurrent ? _channelIn(index) : null, given[_place(radio, index)] ?? 0, radio);
  }

  /// The channel of a message that came in on slot [index] when that was as [then]. Null when the radio no longer
  /// has that channel, when the slot is empty, when the slot got another channel after the message, and when the slots are
  /// another radio's.
  ChannelSlot? channelOf(int index, SlotSeen then) {
    final channel = then.channel;
    if (channel != null) return inUse.where((slot) => slot.id == channel.id).firstOrNull;
    if (then.radio == null || !listEquals(then.radio, _readFrom)) return null;
    return then.given == (given[_place(then.radio, index)] ?? 0) ? _channelIn(index) : null;
  }

  /// One event each time [slots] changed.
  Stream<void> get changed => _changed.stream;

  /// Reads the slots one by one (command 31), from 0 up to the number the device info gives. The
  /// firmware answers "not found" for an index past its last slot, and the reading stops there
  /// without an error. Any other failure throws a [RadioException] and leaves [slots] as it was.
  Future<void> read() => _inTurn(_read);

  Future<void> _read() async {
    final count = session.deviceInfo?.maxChannels;
    if (count == null) throw const RadioNotStarted();
    final from = session.selfInfo!.publicKey, start = session.startCount;
    final read = <ChannelSlot>[];
    for (var index = 0; index < count; index++) {
      try {
        read.add(ChannelSlot.parse(await session.request(buildGetChannelFrame(index), expect: const {respCodeChannelInfo})));
      } on RadioRefused catch (refused) {
        if (refused.errorCode != errorNotFound) rethrow;
        break;
      }
    }
    _slots = List.unmodifiable(read);
    _readFrom = from;
    _readIn = start;
    _changed.add(null);
  }

  /// A hashtag channel's name as it is kept, from what a person typed: lower case, with one `#` in
  /// front, then letters a to z, digits and single hyphens. Null when [typed] is no such name or is
  /// longer than the radio's 31 bytes.
  static String? hashtagName(String typed) {
    var name = typed.trim().toLowerCase();
    if (!name.startsWith('#')) name = '#$name';
    return name.length <= 31 && _hashtag.hasMatch(name) ? name : null;
  }

  static final RegExp _hashtag = RegExp(r'^#[a-z0-9]+(-[a-z0-9]+)*$');

  /// The [ChannelSlot.id] that the hashtag channel [typed] has in any slot, worked out from its name
  /// alone, as [joinHashtag] works out its secret. Null when [typed] is no hashtag name.
  static String? hashtagId(String typed) {
    final name = hashtagName(typed);
    return name == null ? null : idOf(_hashtagSecret(name));
  }

  /// The [ChannelSlot.id] of the channel whose key is [secret].
  static String idOf(List<int> secret) => sha256.convert(secret).toString().substring(0, 16);

  static Uint8List _hashtagSecret(String name) => Uint8List.fromList(sha256.convert(utf8.encode(name)).bytes.sublist(0, 16));

  /// Puts the hashtag channel [typed] in the first empty slot (command 32: the slot, the name in 32
  /// bytes, the secret in 16) and gives the slot. A hashtag channel's secret is the first 16 bytes
  /// of the SHA-256 of its name, `#` included, so anyone who knows the name can read it. The secret
  /// is worked out, sent, and not kept.
  ///
  /// When a slot holds the channel already, that slot is given and nothing is sent. Throws
  /// [ArgumentError] when [typed] is no hashtag name, [RadioNoRoom] when no slot is empty, and a
  /// [RadioException] when the radio fails; [slots] is then as it was.
  Future<ChannelSlot> joinHashtag(String typed) async {
    final name = hashtagName(typed);
    if (name == null) throw ArgumentError.value(typed, 'typed', 'not a hashtag channel name');
    return _join(name, _hashtagSecret(name));
  }

  /// Joins a private group from its name and key, in a free slot. One the radio already has (the
  /// same key) is returned as it is, under the name it has there.
  Future<ChannelSlot> joinPrivate(GroupLink group) => _join(group.name, group.secret);

  Future<ChannelSlot> _join(String name, Uint8List secret) => _inTurn(() async {
    // Asked for before the radio's groups were read (a link opened right after connecting): an
    // unread list is not a full radio, and an old one can call a slot free that is not.
    if (!isCurrent) await _read();
    final id = idOf(secret);
    for (final slot in _slots) {
      if (!slot.isEmpty && slot.id == id) return slot;
    }
    final free = _slots.indexWhere((slot) => slot.isEmpty);
    if (free < 0) throw const RadioNoRoom();
    final index = _slots[free].index;
    await takeWaiting();
    given.update(_place(session.selfInfo?.publicKey, index), (times) => times + 1, ifAbsent: () => 1);
    final set = await _write(index, name, secret);
    _slots = List.unmodifiable([..._slots]..[free] = set);
    _changed.add(null);
    return set;
  });

  /// Empties the slot that holds [channel] (command 32 with no name and a secret of zeros, which is
  /// how a slot reads when empty) and reads the slot back. Nothing is sent when no slot holds it.
  /// Throws a [RadioException] when the radio fails; [slots] is then as it was.
  Future<void> leave(ChannelSlot channel) => _inTurn(() async {
    // An old list can name a slot that another phone has given another group.
    if (!isCurrent) await _read();
    final at = slots.indexWhere((slot) => !slot.isEmpty && slot.id == channel.id);
    if (at < 0) return;
    final index = _slots[at].index;
    final read = await _write(index, '', Uint8List(16));
    _slots = List.unmodifiable([..._slots]..[at] = read);
    _changed.add(null);
  });

  /// Runs [send] with the slot that [channel] is in now, null when the radio does not have it. The slots are
  /// read first when they are not known, and none is read or written until [send] is done: what is sent
  /// to a slot number then cannot reach another group. Fails as [read] does.
  Future<void> atSlot(ChannelSlot channel, Future<void> Function(int? slot) send) => _inTurn(() async {
    if (!isCurrent) await _read();
    await send(_slots.where((slot) => !slot.isEmpty && slot.id == channel.id).firstOrNull?.index);
  });

  /// Writes a slot and gives what the radio then has in it. When that fails the slot can hold either,
  /// and the list is no longer [isCurrent].
  Future<ChannelSlot> _write(int index, String name, Uint8List secret) async {
    final readIn = _readIn;
    _readIn = null;
    await session.request(buildSetChannelFrame(index, name, secret), expect: const {respCodeOk});
    final slot = ChannelSlot.parse(await session.request(buildGetChannelFrame(index), expect: const {respCodeChannelInfo}));
    _readIn = readIn;
    return slot;
  }

  Future<T> _inTurn<T>(Future<T> Function() work) {
    final done = _turn.then((_) {
      if (!session.isStarted) throw const RadioNotStarted();
      return work();
    });
    _turn = done.then((_) => _readAgain(), onError: (Object _) => _readAgain());
    return done;
  }

  void _readAgain() {
    _again?.cancel();
    _again = null;
    final start = session.startCount;
    if (isCurrent || _waitIn != start) _wait = readAgainAfter;
    _waitIn = start;
    if (isCurrent || !session.isStarted || _changed.isClosed) return;
    // Only a try of its own makes the next wait longer, not one that somebody else asked for.
    _again = session.newTimer(_wait, () {
      // Whoever starts the radio reads it.
      if (!session.isStarted || session.startCount != start) return;
      _wait *= 2;
      if (_wait > readAgainMost) _wait = readAgainMost;
      _inTurn(() async {
        if (!isCurrent) await _read();
      }).ignore();
    });
  }

  Future<void> dispose() {
    _again?.cancel();
    return _changed.close();
  }
}
