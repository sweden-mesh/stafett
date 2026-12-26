import 'dart:async';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import 'contact.dart';
import 'radio_exception.dart';
import 'radio_session.dart';

/// The radio's contacts, kept in step with the radio.
///
/// [refresh] reads the whole list. After that the radio's pushes keep it right:
/// - 0x80, a kept contact advertised, or was kept just now: the frame holds only the key, so that
///   one contact is read again (command 30) and replaced or added;
/// - 0x81, the path to a contact changed: the same;
/// - 0x8F, the radio dropped a contact to make room: it is taken out;
/// - 0x90, the radio has no room for a new contact: [isFull] is set, the list stays;
/// - 0x8A, a node was heard and NOT kept (the radio adds by hand, the node is too far, or there is
///   no room): the frame holds the whole contact. It goes to [heard]. When it is a person (a chat
///   radio) it is also given to the radio to keep (command 9, the same 147 bytes after the code),
///   and when the radio says OK it is put in the list. A radio that refuses (no room) keeps it out.
/// Upstream's client names 0x8A "new contact"; in the firmware (BaseChatMesh::onAdvertRecv) it is
/// only ever sent for a node that was not stored, and the firmware wins. Without the step above a
/// radio set to add by hand never shows a person who advertised: nothing else ever keeps them.
///
/// Everything here happens in the order it was asked for, so a contact dropped while the list is
/// being read is still gone when the reading ends.
class ContactBook {
  ContactBook(this.session) {
    _pushes = session.pushes.listen(_onPush);
  }

  final RadioSession session;

  final StreamController<void> _changed = StreamController<void>.broadcast();
  final StreamController<Contact> _heard = StreamController<Contact>.broadcast();
  late final StreamSubscription<Uint8List> _pushes;
  Future<void> _turn = Future<void>.value();
  List<Contact> _contacts = const [];
  bool _full = false;
  int _lastModified = 0;

  /// The public key of the radio that the list was last read from. Null before the first [refresh].
  Uint8List? get readFrom => _readFrom;
  Uint8List? _readFrom;

  /// Every contact, in the radio's order, new ones last. Cannot be changed.
  List<Contact> get contacts => _contacts;

  /// The contacts the app shows: the ones that are a person's chat radio.
  List<Contact> get people => List.unmodifiable(_contacts.where((c) => c.type == ContactType.chat));

  List<Contact> get repeaters => List.unmodifiable(_contacts.where((c) => c.type == ContactType.repeater));

  /// Rooms, sensors and types this app does not know.
  List<Contact> get others =>
      List.unmodifiable(_contacts.where((c) => c.type != ContactType.chat && c.type != ContactType.repeater));

  /// True when the radio said it has no room for a new contact, or the list read was as long as
  /// the radio can hold.
  bool get isFull => _full;

  /// The newest "last modified" among the contacts at the last [refresh], by the radio's clock.
  int get lastModified => _lastModified;

  /// One event each time [contacts] or [isFull] changed.
  Stream<void> get changed => _changed.stream;

  /// Nodes the radio heard and did not keep.
  Stream<Contact> get heard => _heard.stream;

  /// Reads the whole list from the radio (command 4): a start frame with the count, one frame per
  /// contact, an end frame with the newest "last modified". Throws a [RadioException] and leaves
  /// the list as it was when the radio fails or a frame is too short.
  Future<void> refresh() => _inTurn(() async {
    final from = session.selfInfo?.publicKey;
    final frames = await session.requestMany(
      buildGetContactsFrame(),
      collect: const {respCodeContactsStart, respCodeContact},
      end: const {respCodeEndOfContacts},
    );
    final end = frames.last;
    if (end.length < 5) throw RadioBadFrame('end of contacts', end.length, 5);
    final read = [
      for (final frame in frames)
        if (frame[0] == respCodeContact) Contact.parse(frame),
    ];
    _contacts = List.unmodifiable(read);
    _readFrom = from;
    _lastModified = ByteData.sublistView(end).getUint32(1, Endian.little);
    final room = session.deviceInfo?.maxContacts ?? 0;
    _full = room > 0 && read.length >= room;
    _changed.add(null);
  });

  /// Takes [contact] off the radio (command 15: the code, then the 32 bytes of the key; MyMesh.cpp,
  /// CMD_REMOVE_CONTACT) and, when the radio says OK, out of the list. The radio then has room
  /// again. Throws a [RadioException] and leaves the list as it was when the radio refuses (it
  /// answers "not found" for a contact it does not hold) or does not answer.
  Future<void> remove(Contact contact) => _inTurn(() async {
    await session.request(buildRemoveContactFrame(contact.publicKey), expect: const {respCodeOk});
    _remove(contact.publicKey, noLongerFull: true);
  });

  /// Sets or clears the favourite bit of [contact] (0x01 of its flags) on the radio and, when the
  /// radio says OK, in the list. The radio is given the contact as the list has it, with only that
  /// bit changed (command 9, CMD_ADD_UPDATE_CONTACT, its last-modified time too). A favourite is one
  /// the radio never overwrites when its list is full (BaseChatMesh.cpp). Throws a
  /// [RadioException] and leaves the list as it was when the radio refuses or does not answer.
  Future<void> setFavourite(Contact contact, {required bool on}) => _inTurn(() async {
    final command = buildUpdateContactPathFrame(
      contact.publicKey,
      contact.outPath,
      contact.outPathLength,
      type: contact.typeCode,
      flags: on ? contact.flags | 0x01 : contact.flags & ~0x01,
      name: contact.name,
      lat: contact.latitude,
      lon: contact.longitude,
      lastAdvert: DateTime.fromMillisecondsSinceEpoch(contact.lastAdvert * 1000),
      lastModified: DateTime.fromMillisecondsSinceEpoch(contact.lastModified * 1000),
    );
    await session.request(command, expect: const {respCodeOk});
    _put(Contact.parse(command));
  });

  /// Stops listening to the session.
  Future<void> dispose() async {
    await _pushes.cancel();
    await _changed.close();
    await _heard.close();
  }

  void _onPush(Uint8List frame) {
    switch (frame[0]) {
      case pushCodeAdvert || pushCodePathUpdated:
        if (frame.length < 33) return;
        _quietly(() => _readOne(frame.sublist(1, 33)));
      case pushCodeContactDeleted:
        if (frame.length < 33) return;
        _quietly(() async => _remove(frame.sublist(1, 33), noLongerFull: true));
      case pushCodeContactsFull:
        _quietly(() async {
          if (_full) return;
          _full = true;
          _changed.add(null);
        });
      case pushCodeNewAdvert:
        if (frame.length < Contact.frameLength) return;
        final contact = Contact.parse(frame);
        _heard.add(contact);
        if (contact.type == ContactType.chat) _quietly(() => _keep(frame));
    }
  }

  /// Gives the radio a person it heard and did not keep, and puts them in the list when it says OK.
  Future<void> _keep(Uint8List pushed) async {
    final command = Uint8List(Contact.frameLength)
      ..[0] = cmdAddUpdateContact
      ..setRange(1, Contact.frameLength, pushed, 1);
    await session.request(command, expect: const {respCodeOk});
    _put(Contact.parse(pushed));
  }

  Future<void> _readOne(Uint8List key) async {
    final Contact fresh;
    try {
      fresh = Contact.parse(await session.request(buildGetContactByKeyFrame(key), expect: const {respCodeContact}));
    } on RadioRefused {
      _remove(key);
      return;
    }
    _put(fresh);
  }

  void _put(Contact fresh) {
    final at = _contacts.indexWhere((c) => c.hasKey(fresh.publicKey));
    final next = [..._contacts];
    if (at < 0) {
      next.add(fresh);
    } else {
      next[at] = fresh;
    }
    _contacts = List.unmodifiable(next);
    _changed.add(null);
  }

  void _remove(Uint8List key, {bool noLongerFull = false}) {
    final next = [
      for (final c in _contacts)
        if (!c.hasKey(key)) c,
    ];
    final wasFull = _full;
    if (noLongerFull) _full = false;
    if (next.length == _contacts.length && _full == wasFull) return;
    _contacts = List.unmodifiable(next);
    _changed.add(null);
  }

  /// Work set off by a push: nobody waits for it, so a radio that fails is not an error here. The
  /// next [refresh] puts the list right.
  void _quietly(Future<void> Function() work) {
    _inTurn(work).catchError((Object _) {}, test: (e) => e is RadioException);
  }

  Future<void> _inTurn(Future<void> Function() work) {
    final done = _turn.then((_) => work());
    _turn = done.catchError((Object _) {});
    return done;
  }
}
