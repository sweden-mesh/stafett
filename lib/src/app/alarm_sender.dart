import 'dart:async';

import '../store/chat_store.dart';
import 'lou_settings.dart';

/// Where the phone is now. The phone gives only an exact place at most a minute old
/// (`PhonePlace.kt`); a test gives a fake one.
abstract interface class PlaceNow {
  /// Whether Android lets the app read the exact place.
  Future<bool> allowed();

  /// Shows Android's question, and gives the answer.
  Future<bool> ask();

  /// The place, as soon as there is a good one. Null when none was found within [limit], when it
  /// is not allowed, and at [stop].
  Future<(double, double)?> find(Duration limit);

  Future<void> stop();
}

/// What became of the place of an alarm that went out without one.
enum AlarmFollow { none, looking, sent, notFound }

/// The alarm from the phone: it goes out at once, with the phone's place when the owner has
/// switched that on and the place is known in that moment. When it is not, the search goes on, and
/// a second alarm carries the place. The alarm itself never waits for the search.
class Alarm {
  Alarm(this._store, {this.place, required this.radio});

  final ChatStore _store;

  /// None in a test that needs none, and on a phone that has no answer.
  PlaceNow? place;

  /// The radio that sends. Asked for at each try: it may have come back as a new one since.
  final LouSettings? Function() radio;

  static const String placeKey = 'alarm.place';

  /// How long the search goes on after an alarm, and the radio's own rest between two alarms.
  static const Duration limit = Duration(minutes: 10);
  static const Duration rest = Duration(seconds: 61);

  /// Between two searches that found nothing, when the phone's location is switched off.
  static const Duration pause = Duration(seconds: 10);

  /// How long an alarm waits for a place the phone already has.
  static const Duration glance = Duration(milliseconds: 500);

  final StreamController<void> _changed = StreamController<void>.broadcast();
  Stream<void> get changed => _changed.stream;

  /// The owner wants the place in an alarm, and Android allows it.
  bool get withPlace => _wanted && _allowed;
  bool _wanted = false, _allowed = false;

  /// The switch was turned on, and Android said no.
  bool get refused => _refused;
  bool _refused = false;

  AlarmFollow get follow => _follow;
  AlarmFollow _follow = AlarmFollow.none;

  Future<(double, double)?>? _search;

  /// Counts the alarms and the all-clears: a search for an older one sends nothing.
  int _turn = 0;

  /// Reads the switch, and whether Android still allows it: the owner can take that back at any time.
  Future<void> read() async {
    _wanted = await _store.setting(placeKey) == 'on';
    _allowed = _wanted && (await place?.allowed() ?? false);
    _tell();
  }

  Future<void> setWithPlace(bool on) async {
    _allowed = on && (await place?.ask() ?? false);
    _refused = on && !_allowed;
    _wanted = _allowed;
    await _store.putSetting(placeKey, _wanted ? 'on' : null);
    _tell();
  }

  /// The finger is on the control: the search starts now, so the place may be there at the end.
  /// It takes over from one that runs for an alarm that is out, which then looks again by itself.
  void prepare() {
    if (withPlace) _search = place?.find(rest);
  }

  /// The finger let go before the end.
  void letGo() {
    if (_search == null) return;
    _search = null;
    unawaited(place?.stop());
  }

  /// Sends the alarm; [LouRefused] when it did not go out. True when the place went with it.
  Future<bool> send() async {
    final search = _search ?? (withPlace ? place?.find(rest) : null);
    _search = null;
    final at = await search?.timeout(glance, onTimeout: () => null);
    try {
      await _send(at);
    } on LouRefused {
      unawaited(place?.stop());
      rethrow;
    }
    final turn = ++_turn;
    _set(search == null || at != null ? AlarmFollow.none : AlarmFollow.looking);
    if (_follow == AlarmFollow.looking) unawaited(_sendPlace(turn, place!, search!));
    return at != null;
  }

  Future<void> _send((double, double)? at) async {
    final lou = radio();
    if (lou == null) throw const LouRefused('sos', null);
    await lou.sendSos(latitude: at?.$1, longitude: at?.$2);
  }

  /// The second alarm, with the place. It is read anew just before it goes, since the person may
  /// have moved, and tried again until it went out or [limit] has passed.
  Future<void> _sendPlace(int turn, PlaceNow place, Future<(double, double)?> search) async {
    var over = false;
    final end = Timer(limit, () => over = true);
    await Future.wait([search, Future<void>.delayed(rest)]);
    var how = AlarmFollow.notFound;
    while (!over && turn == _turn) {
      final at = await place.find(rest);
      if (turn != _turn) break;
      if (at != null) {
        try {
          await _send(at);
          how = AlarmFollow.sent;
          break;
        } on LouRefused {
          // The radio is away, or an alarm went out less than a minute ago: once more after its rest.
        }
      }
      await Future<void>.delayed(at == null ? pause : rest);
    }
    end.cancel();
    if (turn == _turn) _set(how);
  }

  /// Sends that all is well; no place follows after it.
  Future<void> allClear() async {
    final lou = radio();
    if (lou == null) throw const LouRefused('sos clear', null);
    await lou.sendAllClear();
    _turn++;
    _search = null;
    unawaited(place?.stop());
    _set(AlarmFollow.none);
  }

  void _set(AlarmFollow how) {
    _follow = how;
    _tell();
  }

  void _tell() {
    if (!_changed.isClosed) _changed.add(null);
  }

  Future<void> dispose() async {
    _turn++;
    await place?.stop();
    await _changed.close();
  }
}
