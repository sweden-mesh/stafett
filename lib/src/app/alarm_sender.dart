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

  /// The place and how old it is, as soon as there is a good one. Null when none was found within
  /// [limit], when it is not allowed, and at [stop].
  Future<((double, double), Duration)?> find(Duration limit);

  Future<void> stop();
}

/// What became of the place of an alarm that went out without one.
enum AlarmFollow { none, looking, sent, notFound }

/// What the alarm last did.
enum AlarmState {
  none,
  sending,
  sent,
  sentPlace,

  /// The radio sends one alarm a minute, and one went out just before this.
  tooSoon,

  /// It did not go out, and is tried again until it does.
  waiting,

  /// The same, but the radio took the command and gave no answer: it may have gone out.
  waitingUnsure,

  /// Given up after [Alarm.limit].
  gaveUp,
  clearing,
  cleared,
  notCleared,

  /// The radio took the all-clear and gave no answer: it may have gone out.
  clearedUnsure,
}

enum _Went { out, tooSoon, no, unsure }

/// The alarm from the phone: it goes out at once, with the phone's place when the owner has
/// switched that on and the place is known in that moment. When it is not, the search goes on, and
/// a second alarm carries the place. The alarm itself never waits for the search. One that cannot
/// go out, since the radio is away, is tried again until it does.
///
/// Everything is kept here and not on the page that shows it: the page goes when the radio does,
/// and an alarm must not.
class Alarm {
  Alarm(this._store, {this.place, required this.radio, this.now = DateTime.now});

  final ChatStore _store;

  /// None in a test that needs none, and on a phone that has no answer.
  PlaceNow? place;

  /// The radio that sends. Asked for at each try: it may have come back as a new one since.
  final LouSettings? Function() radio;

  final DateTime Function() now;

  static const String placeKey = 'alarm.place';

  /// Set for good once Android's question was asked because of this switch, whatever the answer: a
  /// rough place, or one allowed later in the phone's settings, is given for the alarm too. The
  /// other parts of the app that read a position then leave it alone.
  static const String onlyAlarmKey = 'alarm.place.only';

  /// What the next start takes up again, since Android can end the app at any time: `try=` when the
  /// alarm that is being tried was asked for, `out` when one is out that no all-clear has followed
  /// or `maybe` when nobody knows whether it went, `lost=` when one that never went was asked for,
  /// and `cleared=` when an all-clear last went, or may have.
  static const String noteKey = 'alarm.note';

  /// How long an alarm is tried and its place looked for, and the radio's own rest between two alarms.
  static const Duration limit = Duration(minutes: 10);
  static const Duration rest = Duration(seconds: 61);

  /// How long a start still says that an alarm never went. It is never sent for that.
  static const Duration told = Duration(days: 1);

  /// Between two tries of an alarm that did not go out, and between two searches that found
  /// nothing because the phone's location is switched off.
  static const Duration again = Duration(seconds: 5);
  static const Duration pause = Duration(seconds: 10);

  /// How long an alarm waits for a place the phone already has.
  static const Duration glance = Duration(milliseconds: 500);

  /// The oldest a place may be when it goes. One found earlier is used when no newer one is found
  /// within [fresh]: a phone gives none any more once its screen is off.
  static const Duration keep = Duration(minutes: 2);
  static const Duration fresh = Duration(seconds: 15);

  final StreamController<void> _changed = StreamController<void>.broadcast();
  Stream<void> get changed => _changed.stream;

  /// One event each time an alarm was tried for [limit] and given up. None for one the person stopped.
  final StreamController<void> _givenUp = StreamController<void>.broadcast();
  Stream<void> get givenUp => _givenUp.stream;

  /// When the alarm that was given up was asked for. Null when the clock says that it is yet to come.
  DateTime? get givenUpFrom => _givenUpFrom;
  DateTime? _givenUpFrom;

  /// The app was ended during the ten minutes and started again after them.
  bool get overAtStart => _overAtStart;
  bool _overAtStart = false;

  /// The owner wants the place in an alarm, and Android allows it.
  bool get withPlace => _wanted && _allowed;
  bool _wanted = false, _allowed = false;

  /// The switch was turned on, and Android said no.
  bool get refused => _refused;
  bool _refused = false;

  AlarmFollow get follow => _follow;
  AlarmFollow _follow = AlarmFollow.none;

  AlarmState get state => _state;
  AlarmState _state = AlarmState.none;

  /// An alarm is out, or may be, and no all-clear has followed it.
  bool get out => _out;
  bool _out = false;

  /// When the newest alarm was asked for, and whether the radio said that this one went, whatever
  /// is known of one before it.
  DateTime? _askedAt;
  bool _gone = false;

  /// What the store holds, and the writes to it, one at a time.
  String? _keptNote;
  Future<void> _saving = Future<void>.value();

  /// An alarm did not go out and is tried again.
  bool get waiting => _state == AlarmState.waiting || _state == AlarmState.waitingUnsure;

  /// An alarm is being sent, tried or cleared, its place is looked for, or no all-clear has followed it:
  /// the radio that has it is not to be changed for another.
  bool get unfinished =>
      _out || waiting || _state == AlarmState.sending || _state == AlarmState.clearing || _follow == AlarmFollow.looking;

  Future<(double, double)?>? _search;

  /// Searches under way.
  int _finding = 0;

  /// The newest place found for an alarm, and when the phone was there.
  ((double, double), DateTime)? _kept;

  /// Counts the alarms, the all-clears and the stops, and the times the place was switched off:
  /// what still runs for an older one sends nothing more. What the radio answers to it still
  /// counts, since it was sent.
  int _turn = 0, _places = 0;

  /// Alarms the radio was given and has not answered, and the turn that was stopped during one.
  int _asked = 0;
  int? _stopped;

  /// When an all-clear, and an alarm, last went out, or may have.
  DateTime? _clearedAt, _alarmAt;

  /// When each all-clear was given to the radio that has not answered it: a new alarm lets a
  /// second one start before the first is answered.
  final List<DateTime> _clearing = [];

  DateTime? get _lastClear => _clearing.isEmpty ? _clearedAt : _clearing.last;

  /// When the last alarm went, if it said where the phone was.
  DateTime? _placeAt;

  /// Reads the switch, and whether Android still allows it: the owner can take that back at any
  /// time. The first time it also takes up an alarm from before the app was ended.
  Future<void> read() async {
    _wanted = await _store.setting(placeKey) == 'on';
    _allowed = _wanted && (await place?.allowed() ?? false);
    final note = await _store.setting(noteKey);
    if (_turn == 0) _takeUp(note);
    _tell();
  }

  void _takeUp(String? note) {
    _keptNote = note;
    final said = {for (final word in (note ?? '').split(' ')) word.split('=').first: word.split('=').last};
    _clearedAt = _time(said['cleared']);
    // From a clock that was ahead: it would count as just now until the clock is there again.
    if (_clearedAt?.isAfter(now()) ?? false) _clearedAt = now();
    _gone = said.containsKey('out');
    _out = _gone || said.containsKey('maybe');
    final asked = _askedAt = _time(said['try']);
    if (asked == null) {
      if (_out) _state = _gone ? AlarmState.sent : AlarmState.gaveUp;
      var lost = _time(said['lost']);
      if (lost == null) return;
      // The phone's clock was ahead then, nobody knows by how much: the day counts from now.
      if (lost.isAfter(now())) lost = now();
      if (now().difference(lost) >= told) return;
      _askedAt = lost;
      _set(AlarmState.gaveUp);
      return;
    }
    // A phone that corrects its clock can be a little before the asking. Further back, nobody knows
    // how old the alarm is.
    final age = now().difference(asked);
    if (age < -rest || age >= limit) {
      _overAtStart = true;
      return _giveUp();
    }
    _set(_out ? AlarmState.waitingUnsure : AlarmState.waiting);
    unawaited(_again(++_turn));
  }

  static DateTime? _time(String? written) {
    final ms = int.tryParse(written ?? '');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Keeps what the next start must know, all of it in one write, so that the app cannot be ended
  /// between two parts of it. The alarm never waits for it. One the radio has just been given may be
  /// out until the radio has answered.
  void _remember() {
    final trying = !_gone && (waiting || (_state == AlarmState.sending && _stopped == null));
    final cleared = _lastClear;
    final note = [
      if (trying) 'try=${_askedAt!.millisecondsSinceEpoch}',
      if (_out || _asked > 0) _out && _gone ? 'out' : 'maybe',
      if (_state == AlarmState.gaveUp && !_out && _asked == 0) 'lost=${_askedAt!.millisecondsSinceEpoch}',
      if (cleared != null) 'cleared=${cleared.millisecondsSinceEpoch}',
    ].join(' ');
    if (note == (_keptNote ?? '')) return;
    _keptNote = note;
    _save(note);
  }

  /// One that fails is tried again as long as it is the newest: the store may still hold an alarm
  /// that was stopped since, and the next start would send it.
  void _save(String note) {
    _saving = _saving.then((_) => _store.putSetting(noteKey, note)).catchError((Object _) {
      Timer(again, () {
        if (note == _keptNote && !_changed.isClosed) _save(note);
      });
    });
  }

  Future<void> setWithPlace(bool on) async {
    if (!on) _forgetPlace();
    if (on && !(await place?.allowed() ?? false)) await _store.putSetting(onlyAlarmKey, '1');
    _allowed = on && (await place?.ask() ?? false);
    _refused = on && !_allowed;
    _wanted = _allowed;
    await _store.putSetting(placeKey, _wanted ? 'on' : null);
    _tell();
  }

  /// Switched off: the search stops, and nothing found goes out. The alarm itself goes on.
  void _forgetPlace() {
    _wanted = false;
    _places++;
    _endSearch();
    if (_follow == AlarmFollow.looking) _follow = AlarmFollow.none;
  }

  void _endSearch() {
    _search = null;
    _kept = null;
    unawaited(place?.stop());
  }

  /// The finger is on the control: the search starts now, so the place may be there at the end.
  /// It takes over from one that runs for an alarm that is out, which then looks again by itself.
  void prepare() {
    if (withPlace && _state != AlarmState.sending) _search = _find(rest);
  }

  /// The finger let go before the end.
  void letGo() {
    if (_search == null) return;
    _search = null;
    // An alarm that is out or on its way still needs the place: this search goes on for that one.
    if (waiting || _follow == AlarmFollow.looking) return;
    unawaited(place?.stop());
  }

  Future<(double, double)?> _find(Duration limit) async {
    final places = _places;
    _finding++;
    final found = await place?.find(limit);
    _finding--;
    if (places != _places || found == null) return null; // switched off meanwhile, or none
    _kept = (found.$1, now().subtract(found.$2));
    return found.$1;
  }

  /// The place found last, while it is young enough to go with an alarm.
  (double, double)? get _young {
    final kept = _kept;
    if (kept == null) return null;
    final age = now().difference(kept.$2);
    return age.isNegative || age > keep ? null : kept.$1;
  }

  /// Sends the alarm; [state] says what came of it. A second call while one is being sent does
  /// nothing, unless the person stopped that one.
  Future<void> send() async {
    if (_state == AlarmState.sending && _stopped == null) return;
    // From here on this alarm is the one that is followed, not one before it.
    final turn = ++_turn;
    _stopped = null;
    final search = _search ?? (withPlace ? _find(rest) : null);
    _search = null;
    _askedAt = now();
    _gone = false;
    _set(AlarmState.sending);
    final at = await search?.timeout(glance, onTimeout: () => null);
    if (turn != _turn) return;
    final went = await _try(at);
    if (turn != _turn) return;
    switch (went) {
      case _Went.out:
        _wentOut(turn, at != null);
      case _Went.tooSoon:
        // The one before it is out, and its place still follows when it had none.
        _followUp(turn);
        _set(AlarmState.tooSoon);
      case _Went.no || _Went.unsure:
        _follow = AlarmFollow.none;
        _notOut(went);
        unawaited(_again(turn));
    }
  }

  void _giveUp() {
    _givenUpFrom = _askedAt!.isAfter(now()) ? null : _askedAt;
    _askedAt = now(); // a next start says it for a day from here, also when the clock jumped
    _set(AlarmState.gaveUp);
    _givenUp.add(null);
  }

  void _notOut(_Went went) {
    final unsure = went == _Went.unsure || _state == AlarmState.waitingUnsure;
    _set(unsure ? AlarmState.waitingUnsure : AlarmState.waiting);
  }

  void _wentOut(int turn, bool placed) {
    _followUp(turn);
    _set(placed ? AlarmState.sentPlace : AlarmState.sent);
  }

  /// The alarm that is out is followed by one with the place, unless one with it went within the
  /// radio's rest: that is then the one that is out.
  void _followUp(int turn) {
    final at = _placeAt;
    final look = withPlace && (at == null || now().difference(at) >= rest);
    if (!look) _endSearch();
    _follow = look ? AlarmFollow.looking : AlarmFollow.none;
    if (look) unawaited(_sendPlace(turn));
  }

  /// Does [work], which asks whether [time] is over. The phone's clock and a timer both count it:
  /// a clock that is set back must not stretch it, and a timer stands still while the phone sleeps.
  Future<void> _within(Duration time, Future<void> Function(bool Function() over) work) async {
    final end = now().add(time);
    final timer = Timer(time, () {});
    try {
      await work(() => !timer.isActive || now().isAfter(end));
    } finally {
      timer.cancel();
    }
  }

  /// Tries an alarm that did not go out, until it does or [limit] has passed since it was asked
  /// for. The phone looks for the place all the while.
  ///
  /// The time of the asking follows a clock that is set back, not one that is set forwards: that
  /// looks like a phone that slept, and ends the tries early rather than late.
  Future<void> _again(int turn) {
    if (_askedAt!.isAfter(now())) {
      _askedAt = now(); // set back during the first try
      _remember();
    }
    return _within(limit - now().difference(_askedAt!), (over) async {
      var seen = now();
      while (true) {
        if (withPlace && _finding == 0 && _young == null) unawaited(_find(rest));
        await Future<void>.delayed(again);
        if (turn != _turn) return;
        // The clock was set back: so is the time of the asking, or the next start would give the
        // alarm that much longer.
        final clock = now(), back = seen.difference(clock);
        seen = clock;
        if (back > Duration.zero) {
          _askedAt = _askedAt!.subtract(back);
          _remember();
        }
        if (over()) {
          _endSearch();
          return _giveUp();
        }
        if (!_ready) continue;
        final at = withPlace ? _young : null;
        final went = await _try(at);
        if (turn != _turn) return;
        switch (went) {
          case _Went.out:
            return _wentOut(turn, at != null);
          case _Went.tooSoon:
            // An alarm is out: the try before this one, whose answer was lost.
            return _wentOut(turn, false);
          case _Went.no || _Went.unsure:
            _notOut(went);
        }
      }
    });
  }

  /// The radio is there to be asked. Its settings are still known for a while after it went.
  bool get _ready => radio()?.session.isStarted ?? false;

  /// Gives the radio an alarm. What it answers is noted here, also when the person has done
  /// something else since.
  Future<_Went> _try((double, double)? at) async {
    if (!_ready) return _Went.no;
    final asked = _askedAt;
    _asked++;
    _remember();
    var went = _Went.unsure;
    try {
      await radio()!.sendSos(latitude: at?.$1, longitude: at?.$2);
      went = _Went.out;
    } on LouRefused catch (refusal) {
      final answer = refusal.answer;
      if (answer != null) went = answer.contains('less than a minute ago') && !_justCleared ? _Went.tooSoon : _Went.no;
    } on Object {
      // A cable pulled in the middle of it, or anything else: nobody knows whether it went.
    }
    _asked--;
    if (went == _Went.out || went == _Went.unsure) _alarmAt = now();
    if (went == _Went.out) _placeAt = at == null ? null : now();
    if (went != _Went.no) {
      // Too soon: one is out, though perhaps not from this phone.
      // Not when a newer alarm was asked for since. And one that went stays so, also when nobody
      // answers for the place that follows it.
      if (went != _Went.unsure && asked == _askedAt) _gone = true;
      _out = true;
    }
    _remember();
    if (_stopped == _turn && _asked == 0) {
      _stopped = null;
      _set(went == _Went.out || went == _Went.tooSoon ? AlarmState.sent : _afterStop);
    }
    return went;
  }

  /// An all-clear went out within the radio's rest. "Less than a minute ago" can then mean an alarm
  /// from before it, which nobody acts on any more: the new one must be tried again.
  bool get _justCleared {
    final at = _lastClear;
    return at != null && now().difference(at) < rest;
  }

  /// The second alarm, with the place. It is read anew just before it goes, since the person may
  /// have moved, and tried again until it went out or [limit] has passed.
  Future<void> _sendPlace(int turn) => _within(limit, (over) async {
    final places = _places;
    bool mine() => turn == _turn && places == _places;
    var unsure = false;
    final last = _alarmAt, gone = last == null ? rest : now().difference(last);
    await Future<void>.delayed(gone.isNegative || gone >= rest ? rest : rest - gone);
    while (mine() && !over()) {
      final at = await _find(_young == null ? rest : fresh) ?? _young;
      if (!mine()) return;
      if (over()) break; // the search itself can take a minute
      final there = _ready;
      final went = at == null || !there ? null : await _try(at);
      if (!mine()) return;
      // Too soon just after a try whose answer was lost: that one went.
      if (went == _Went.out || (unsure && went == _Went.tooSoon)) {
        _endSearch();
        _follow = AlarmFollow.sent;
        return _tell();
      }
      // A try without an answer is made again soon: within the radio's rest its answer tells whether
      // the first one went. Only the radio's own no settles it. A radio that is away for longer than
      // that is given the place once more: twice is better than not at all.
      if (went != null) unsure = went == _Went.unsure;
      await Future<void>.delayed(went == _Went.unsure || !there ? again : (went == null ? pause : rest));
    }
    if (!mine()) return;
    _endSearch();
    _follow = AlarmFollow.notFound;
    _tell();
  });

  /// Stops trying to send an alarm that did not go out. One the radio was just given can still go:
  /// its answer is waited for and said.
  void cancel() {
    if (!waiting) return;
    _turn++;
    _endSearch();
    _stopped = _asked > 0 ? _turn : null;
    _set(_asked > 0 ? AlarmState.sending : _afterStop);
  }

  AlarmState get _afterStop => _out ? AlarmState.gaveUp : AlarmState.none;

  /// Sends that all is well. No alarm and no place follows after it, unless it is known that the
  /// all-clear did not go out: then the search for the place goes on.
  Future<void> allClear() async {
    if (_state == AlarmState.clearing) return;
    final looked = _follow == AlarmFollow.looking;
    // First, so that nothing which is found meanwhile lines up behind the all-clear.
    final turn = ++_turn;
    _stopped = null;
    _endSearch();
    _follow = AlarmFollow.none;
    _set(AlarmState.clearing);
    var said = AlarmState.clearedUnsure;
    if (!_ready) {
      said = AlarmState.notCleared;
    } else {
      // Noted first: the app can be ended before the answer, and the next start must not take the
      // radio's rest after this all-clear for a new alarm that went.
      final given = now();
      _clearing.add(given);
      _remember();
      try {
        await radio()!.sendAllClear();
        said = AlarmState.cleared;
      } on LouRefused catch (refusal) {
        if (refusal.answer != null) said = AlarmState.notCleared;
      } on Object {
        // As for an alarm: nobody knows whether it went.
      }
      _clearing.remove(given);
    }
    if (said == AlarmState.cleared) _out = false;
    if (said != AlarmState.notCleared) _clearedAt = now();
    _remember(); // also when a new alarm was asked for meanwhile
    if (turn != _turn) return;
    if (said == AlarmState.notCleared && looked) _followUp(turn);
    _set(said);
  }

  void _set(AlarmState state) {
    _state = state;
    _remember();
    _tell();
  }

  void _tell() {
    if (!_changed.isClosed) _changed.add(null);
  }

  Future<void> dispose() async {
    _turn++;
    await place?.stop();
    await _changed.close();
    await _givenUp.close();
  }
}
