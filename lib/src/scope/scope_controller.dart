import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import '../radio/channel_list.dart';
import '../radio/outbox.dart';
import '../radio/radio_exception.dart';
import '../radio/radio_session.dart';
import 'group_region.dart';
import 'region_announcement.dart';
import 'scope_engine.dart';

/// What a radio is owed after an advert: its own [scope] (null for none), the [command] that sets it, the
/// scope it was [lent], and whether it [learns] by itself.
typedef ScopeDebt = ({String? scope, Uint8List command, String? lent, bool learns});

/// Keeps the radio's default flood scope the same as the scope engine's choice.
///
/// What it feeds the engine:
/// - every region announcement among the radio's pushes (0x8E);
/// - every relayed packet the outbox hears;
/// - each flood message's outcome, ONCE per message: repeated when a repeat was heard on either
///   send, or the receiver confirmed it; a miss when the message was sent twice and no repeat was
///   heard, or its one retry never went out. So two different messages in a row drop a scope, not
///   one message and its retry.
///
/// What it does with the choice:
/// - the choice is worked out again at every one of those events, at a start, when the owner
///   chooses, and once every [tick]: a choice that only time changes (three hours with no
///   announcement, the end of a block) takes effect with no event from the radio. A tick that
///   finds the same choice sends nothing;
/// - at every start of the session the radio's scope is read (command 64). If it is the scope
///   wanted, nothing is sent;
/// - when the scope wanted is not what the radio holds, it is set with command 63: ONE attempt. If
///   the radio refuses or does not answer, nothing more is sent until the choice changes again or
///   the session starts again.
///
/// Command 63 is `63, name (31 bytes, zero ended), key (16 bytes)`, and `63` alone for no scope
/// (MyMesh.cpp, CMD_SET_DEFAULT_FLOOD_SCOPE). The answer to command 64 is `28` alone for no scope,
/// else `28, name (31), key (16)` and, in this firmware, one more byte.
///
/// The owner's choice under "Advanced" is a region's name or "no scope". The engine never drops a
/// chosen name. "No scope" is kept here, because the engine reads "none chosen" as "decide
/// yourself"; while it holds, flood outcomes are not passed on, as no scope is being tried.
///
/// "Let the radio decide" ([letRadioDecide]) hands the scope to the radio's own learning, which a
/// companion with auto-scope has (MyMesh.cpp, AutoScope.h):
/// - whether the radio can is read from its answer to command 64 at the start, never tried. A
///   firmware with the learning ends that answer with one byte after the key: 1 for learning, 0
///   for pinned. Stock firmware (companion v1.17.1) answers name and key and no byte more, and
///   would take `<auto>` for a region's name, so it is never sent there ([radioCanDecide]);
/// - `28` alone is what stock firmware answers with no scope, and also what a radio with the
///   learning answers once its owner cleared the scope (learning off). The two cannot be told
///   apart, so it counts as "cannot" until a start whose answer has the byte;
/// - on a radio that cannot, the choice does nothing: the scope is chosen as if the owner had said
///   "automatic", for as long as that radio is the one connected;
/// - on a radio that can, command 63 with the name `<auto>` turns the learning on. The radio keeps
///   the scope it holds until it hears a better one, and asks the repeaters once (at most once a
///   minute). The scope is then read back: its name is the scope learned, or `<auto>` while
///   nothing is learned yet;
/// - while it holds, nothing else is set on the radio: not at a start when the radio says it
///   learns, not at a tick, not when the engine's choice changes. Flood outcomes are not passed on;
/// - [choice] is then what the radio said it holds when it was last asked, from the source
///   [ScopeSource.radio]. The radio does not say when it learns another, so it is right at a start;
/// - any other choice of the owner ends it, and the scope then wanted is always sent: a name pins
///   it (learning off), and no scope clears it (learning off).
///
/// "Decide for me" ([chooseAutomatic]) takes the best source there is (operator 2026-12-19):
/// - on a radio that can learn, the radio's own learning, which hears the repeaters' announcements
///   that a lou-22 companion does not pass on to the app. The app gives the radio a starting
///   scope, the engine's choice (the country's, or what the app heard announced), and then `<auto>`:
///   the radio keeps that scope until it hears a better one. A scope the radio holds that is not the
///   one it was given is the radio's own, from [ScopeSource.learned]. When the radio holds none
///   again (it drops a learned scope after three hours of silence), it is given the starting scope
///   again;
/// - on a radio that cannot, the engine alone, as before.
///
/// A scope the radio says at a start that it learned is believed only with a vote for it in the app
/// (backlog NEWCOMER-APP-16): a lou-22 companion keeps a learned scope on flash, so a reflash keeps a
/// region alive that no repeater announces any more. Otherwise it counts as nothing learned: the
/// radio is given the engine's choice to start from, or has the scope cleared when there is none,
/// then `<auto>`, which asks the repeaters again. The engine's choice is first the region the app
/// keeps across restarts ([ScopeEngine.learned], operator 2026-12-19), with no time limit: a radio
/// that holds that one already is sent nothing. What the radio learns after that is its own, and
/// the app keeps it like one it learned.
///
/// A learned region, the app's or the radio's, is dropped on evidence only: another region's
/// election, or two sends with it that no repeater passed on while repeaters were heard relaying.
/// Such a drop blocks the region for 30 minutes; on a radio that learns, the radio is then given the
/// engine's choice (or none) and `<auto>`, which asks the repeaters once (the radio asks at most once
/// a minute). The owner's region and a group's own region are never dropped: a message with a
/// group's own region is not counted at all.
///
/// The radio does not say when it learns another scope, so while its learning is in use it is asked
/// again ([rereadInFront] while the app is on the screen, [rereadBehind] behind it, and at once at
/// every announcement it passes on). Asking costs no airtime: it is a question over Bluetooth or USB.
class ScopeController {
  ScopeController(
    this.session,
    this.outbox, {
    ScopeEngine? engine,
    this.tick = const Duration(minutes: 1),
    this.rereadInFront = const Duration(minutes: 1),
    this.rereadBehind = const Duration(minutes: 5),
  })
    : engine = engine ?? ScopeEngine() {
    _choice = _current();
    _subscriptions = [
      session.pushes.listen(_onPush),
      session.starts.listen((_) => _onStart()),
      outbox.relaysHeard.listen((_) {
        this.engine.heardRelay(_now());
        _evaluate();
      }),
      outbox.floodOutcomes.listen(_onOutcome),
      outbox.updates.listen(_onUpdate),
    ];
    _nextTick();
  }

  final RadioSession session;
  final Outbox outbox;
  final ScopeEngine engine;

  /// How often the choice is worked out again with no event. The timer is the session's.
  final Duration tick;
  Timer? _ticking;

  /// How often the radio is asked which scope it holds while its own learning is in use: with the
  /// app on the screen, and behind it. Checked at every [tick].
  final Duration rereadInFront;
  final Duration rereadBehind;

  /// Whether the app is on the screen. Set by whoever knows; coming to the front asks the radio at
  /// once when its learning is in use.
  bool get inFront => _inFront;
  set inFront(bool value) {
    if (value == _inFront) return;
    _inFront = value;
    if (value) _reread();
  }

  bool _inFront = true;
  DateTime? _lastRead;

  /// The scope the app last gave a learning radio to start from. A scope the radio holds that is
  /// not this one, it learned itself.
  String? _seeded;

  /// A starting scope the radio did not keep: it is not given again until the choice changes or
  /// the session starts again, so a radio that refuses it is not asked every minute.
  String? _seedRefused;
  bool _seedFailed = false;

  /// A scope the radio said it had learned when it was read at a start, with no vote for it in the
  /// engine: not believed until the radio was given another scope.
  String? _doubted;

  final StreamController<ScopeChoice> _choices = StreamController<ScopeChoice>.broadcast();
  late final List<StreamSubscription<Object?>> _subscriptions;
  late ScopeChoice _choice;
  bool _noScope = false;
  bool _radioDecides = false;

  /// The scope the radio said it holds when it was last asked. Null for none, and when not known.
  String? _radioScope;

  /// The scope [during] took from the radio and has not given back yet, null name for none, and the
  /// command that gives it back. Nothing may turn the radio's learning on before that, since
  /// `<auto>` keeps what the radio holds. Kept for each radio by its public key: one that lost its
  /// link before it got its scope back gets it when it returns, and no other radio does. Not if it
  /// then learns, or holds anything but the scope it was lent: it never took that, or was set since.
  Map<String, ScopeDebt> _debts = {};

  /// Keeps [debts] across a restart, called whenever they change. [during] waits for it before the radio is
  /// lent a scope, so the app can be ended at any moment after that.
  Future<void> Function()? keepDebts;

  /// What each radio is owed, by its public key.
  Map<String, ScopeDebt> get debts => Map.unmodifiable(_debts);

  /// Takes back what was owed before a restart.
  void restoreDebts(Map<String, ScopeDebt> kept) => _debts.addAll(kept);

  /// Keeps one list of debts with [first], and saves it as [first] does: two lists would overwrite each
  /// other where they are kept. Before this one's session starts.
  void sharesDebtsWith(ScopeController first) {
    _debts = first._debts;
    keepDebts = first.keepDebts;
  }

  void _settle(String radio) {
    if (_debts.remove(radio) != null) unawaited(_keepDebts());
  }

  /// A store that fails or does not answer costs nothing but this: the radio is still owed its scope while
  /// the app runs, and the work goes on.
  Future<void> _keepDebts() async {
    try {
      await keepDebts?.call().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  String get _radioKey => base64.encode(session.selfInfo?.publicKey ?? const []);

  /// The command that sets the scope the radio said it holds when it was last asked: its own name
  /// and key, byte for byte, also when the app could not write that name itself.
  Uint8List _setHeld = buildSetDefaultFloodScopeFrame('');

  /// The radio said it learns by itself when its scope was last read, and nothing was set since.
  bool _handedOver = false;

  /// The radio's last answer to "get scope" had the byte that only a firmware with the learning sends.
  bool _canLearn = false;

  /// The owner chose a region, or none. It is set also on a radio that has not said what it holds.
  bool get _ownerChose => _noScope || engine.chosen != null;

  /// Whether "let the radio decide" can be chosen for the radio connected now. False until the
  /// radio's scope was read at a start.
  bool get radioCanDecide => _canLearn;

  /// The radio of this start has said which scope it holds, and whether it learns.
  bool get radioWasRead => session.isStarted && !_unread;

  /// [radioWasRead] became true, also when [choice] stayed as it was.
  Stream<void> get firstReads => _firstReads.stream;
  final StreamController<void> _firstReads = StreamController<void>.broadcast();

  /// The owner chose "let the radio decide", whether this radio can or not.
  bool get radioDecides => _radioDecides;

  /// The radio's own learning has the scope: chosen, and this radio can.
  bool get _radioHolds => _radioDecides && _canLearn;

  /// "Decide for me" on a radio that learns: the radio's learning is the first source.
  bool get _radioHelps => !_radioDecides && !_noScope && engine.chosen == null && _canLearn;

  /// The scope the radio learned by itself, when it is learning and holds one it was not given.
  String? get _learnedByRadio =>
      _handedOver && _radioScope != null && _radioScope != _seeded && _radioScope != _doubted && !engine.isBlocked(_radioScope!, _now())
          ? _radioScope
          : null;

  /// The region "Decide for me" would use now, whatever the owner chose: on a radio that learns the
  /// one it learned by itself, else the engine's own. Null for none.
  String? get automaticScope => (_canLearn ? _learnedByRadio : null) ?? engine.automaticChoice(_now()).scope;

  /// The region the radio holds by its own learning, when this radio can learn and it is known.
  String? get radioOwnScope => !_canLearn ? null : (_radioHolds ? _radioScope : _learnedByRadio);

  /// Whether the engine holds a vote for [region] that still counts.
  bool _voteFor(String region) => engine.heardVotes(_now()).any((v) => v.region == region);

  /// Messages whose first flood was not repeated and whose end is not known yet.
  final Set<int> _open = {};

  /// Messages already given to the engine.
  final Set<int> _counted = {};

  /// What the radio holds, as far as is known: read from it, or last sent to it.
  String? _onRadio;
  bool _known = false;

  /// The radio of this start has not said whether it learns its scope: what [_canLearn] says is about
  /// the radio before it. Until it has, only the owner's own choice is set: a radio that does not
  /// learn would keep `<auto>` as a name, and one that does would lose its learning to a region.
  bool _unread = false;
  Future<void> _work = Future<void>.value();

  /// The scope in use and where it came from.
  ScopeChoice get choice => _choice;

  /// Every change of [choice].
  Stream<ScopeChoice> get choices => _choices.stream;

  final StreamController<void> _heard = StreamController<void>.broadcast();

  /// Each region announcement taken into the engine's votes.
  Stream<void> get heard => _heard.stream;

  final StreamController<RegionAnnouncement> _announcements = StreamController<RegionAnnouncement>.broadcast();

  /// Each region announcement this radio itself heard.
  Stream<RegionAnnouncement> get announcements => _announcements.stream;

  /// Takes in what another of the owner's radios heard: they are carried together, and the one that is to
  /// send next must know the region as well as the one that sent until now.
  void heardByAnother(RegionAnnouncement announcement) {
    engine.heardAnnouncement(announcement, _now());
    if (!_heard.isClosed) _heard.add(null);
    _evaluate();
  }

  /// The votes that still count, to keep across a restart.
  List<HeardVote> heardVotes() => engine.heardVotes(_now());

  /// Takes back votes kept from before a restart.
  void restoreVotes(Iterable<HeardVote> votes) {
    engine.restoreVotes(votes, _now());
    _evaluate();
  }

  /// The region learned and when it was last confirmed, to keep across a restart: null for none.
  (String?, int?) get learnedRegion => (engine.learned, engine.learnedAt);

  /// Takes over the region the radio in use until now had, confirmed at [at], unless this one's own is as
  /// new: a radio can learn one by itself, with no announcement the other could hear.
  void learnedByAnother(String region, int at) {
    if (at <= (engine.learnedAt ?? -1) || engine.isBlocked(region, _now())) return;
    engine.adopt(region, at);
    _evaluate();
  }

  /// Takes back the region learned before a restart ([ScopeEngine.restoreLearned]).
  void restoreLearned(String region, int at) {
    engine.restoreLearned(region, at, _now());
    _evaluate();
  }

  /// A group's own region (backlog NEWCOMER-APP-15): [of] gives it for each channel, and the outbox
  /// asks at every send of a channel message. A group whose region is not the one in use now gets
  /// it for that message alone, whoever chose the one in use: the owner, the app, or the radio's
  /// own learning. Direct messages are not touched.
  void regionsOfGroups(GroupRegionInUse Function(ChannelSlot channel) of) {
    outbox.channelScope = (channel) => sendScopeFor(of(channel));
  }

  /// The scope a group's message carries in the place of the radio's default: null when the group
  /// follows the app, or its region is the one in use anyway.
  SendScope? sendScopeFor(GroupRegionInUse group) {
    final region = group.region;
    if (group.followsApp || region == _choice.scope) return null;
    return region == null ? const SendScope.none() : SendScope.region(region);
  }

  /// Done when the work on the radio's scope asked for so far is done: what a choice sent has
  /// reached the radio, so that a read of the scope after it reads what the choice set.
  Future<void> get settled => _work;

  /// The owner chooses a region. A `#` in front, spaces around and capital letters are taken away.
  /// Throws [ArgumentError] when what is left is not a region's name.
  void chooseScope(String name) {
    var wanted = name.trim().toLowerCase();
    if (wanted.startsWith('#')) wanted = wanted.substring(1);
    if (!RegionAnnouncement.isRegionName(wanted)) throw ArgumentError.value(name, 'name', 'not a region name');
    _takeBack();
    _noScope = false;
    engine.chosen = wanted;
    _evaluate();
  }

  /// The owner chooses to send without a scope.
  void chooseNoScope() {
    _takeBack();
    _noScope = true;
    engine.chosen = null;
    _evaluate();
  }

  /// The owner hands the choice back: learned from the repeaters, else the country's, else none.
  void chooseAutomatic() {
    _takeBack();
    _noScope = false;
    engine.chosen = null;
    _evaluate();
  }

  /// The owner leaves the scope to the radio's own learning. Nothing is set by the app until the
  /// owner chooses otherwise.
  void letRadioDecide() {
    _radioDecides = true;
    _noScope = false;
    engine.chosen = null;
    _evaluate();
  }

  /// The word that turns the radio's own learning on, in the place of a region's name.
  static const String radioDecidesWord = '<auto>';

  /// Whether the radio's own learning is in use now ("Let the radio decide", or "Decide for me" on
  /// a radio that learns), so that [askRadios] means something.
  bool get radioLearns => _radioHolds || _radioHelps;

  /// When the radio is asked again after [askRadios], to see what the radios nearby answered.
  static const List<Duration> askedRereads = [Duration(seconds: 30), Duration(seconds: 65)];
  final List<Timer> _askedTimers = [];

  /// "Ask the relays now" (operator 2026-12-19): sends `<auto>` once, which has a learning radio ask
  /// the radios nearby for their region with one transmission that no one passes on (the radio asks
  /// at most once a minute). The radio keeps what it holds until a better answer comes. What it holds
  /// is read at once, and again after [askedRereads], so that an answer shows without waiting for
  /// the regular question. Ends when the radio took the word; throws [RadioException] when it refused
  /// it or is not connected, and [StateError] when its learning is not in use.
  Future<void> askRadios() {
    if (!radioLearns) return Future.error(StateError('the radio does not learn the region'));
    final done = Completer<void>();
    _work = _work.then((_) async {
      try {
        if (_unread) await _read();
        if (!_canLearn) throw StateError('the radio does not learn the region');
        await _giveBack();
        await session.request(buildSetDefaultFloodScopeFrame(radioDecidesWord), expect: const {respCodeOk});
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
        return;
      }
      _askedTimers.removeWhere((timer) => !timer.isActive);
      for (final after in askedRereads) {
        _askedTimers.add(session.newTimer(after, _reread));
      }
      try {
        await _read(keepOnFailure: true);
      } catch (_) {
        return;
      }
      _evaluate();
    });
    return done.future;
  }

  /// Ends "let the radio decide". What the radio holds then counts as not known, so that the scope
  /// wanted is sent even when the radio learned the same name: only that turns the learning off.
  void _takeBack() {
    if (_radioHolds || _radioHelps) _known = false;
    _radioDecides = false;
  }

  /// Stops listening. The radio keeps the scope it has.
  Future<void> dispose() async {
    await _announcements.close();
    _ticking?.cancel();
    _ticking = null;
    for (final timer in _askedTimers) {
      timer.cancel();
    }
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _choices.close();
    await _firstReads.close();
    await _heard.close();
  }

  void _nextTick() {
    _ticking = session.newTimer(tick, () {
      _nextTick();
      _evaluate();
      final every = _inFront ? rereadInFront : rereadBehind;
      final last = _lastRead;
      if (!_unread && _debts.containsKey(_radioKey)) {
        _reconcile(); // a scope that could not be given back
      } else if (last == null || !session.now().isBefore(last.add(every - const Duration(seconds: 1)))) {
        _reread();
      }
    });
  }

  int _now() => session.now().millisecondsSinceEpoch;

  ScopeChoice _current() {
    if (_radioHolds) return ScopeChoice(_radioScope, ScopeSource.radio);
    if (_noScope) return const ScopeChoice(null, ScopeSource.chosen);
    final learned = _radioHelps ? _learnedByRadio : null;
    return learned != null ? ScopeChoice(learned, ScopeSource.learned) : engine.choice(_now());
  }

  void _onPush(Uint8List frame) {
    final announcement = RegionAnnouncement.fromPushFrame(frame);
    if (announcement == null) return;
    heardByAnother(announcement);
    if (!_announcements.isClosed) _announcements.add(announcement);
    _reread();
  }

  void _onOutcome(FloodOutcome outcome) {
    // A message with a group's own region does not carry the one in use: it says nothing about it.
    if (outcome.ownScope) return;
    final id = outcome.messageId;
    if (outcome.attempt >= 2) {
      // The last flood of the message: after it nothing more is said about it.
      final counted = _counted.remove(id);
      _open.remove(id);
      if (!counted && (outcome.repeated || !outcome.nearby)) _count(repeated: outcome.repeated);
    } else if (outcome.repeated) {
      _counted.add(id);
      _count(repeated: true);
    } else {
      _open.add(id);
    }
  }

  /// A message whose first flood was not repeated ends without a second flood's outcome when the
  /// receiver confirms it, or when its retry never goes out.
  void _onUpdate(OutgoingMessage message) {
    if (!_open.contains(message.id)) return;
    // The app's own retry ends with its flood's outcome; a message the radio tries again by itself
    // gives none for its later attempts, so its end is counted here (backlog L22-X14).
    if (message.attempts >= 2 && !message.byRadio) return;
    if (message.state == DeliveryState.delivered) {
      _open.remove(message.id);
      _count(repeated: true);
    } else if (message.state == DeliveryState.notConfirmed) {
      _open.remove(message.id);
      _count(repeated: false);
    }
  }

  void _count({required bool repeated}) {
    if (!_noScope && !_radioHolds) {
      final inUse = _choice.scope;
      final dropped = engine.floodOutcome(repeated: repeated, now: _now(), scope: inUse);
      // The radio holds the dropped region: it is replaced, by nothing when nothing is wanted.
      if (dropped && _radioHelps) _doubted = inUse;
    }
    _evaluate();
  }

  void _evaluate() {
    // A region the radio learned itself and the app believes is kept like one the app learned.
    final byRadio = _radioHelps ? _learnedByRadio : null;
    if (byRadio != null && byRadio != engine.learned) engine.adopt(byRadio, _now());
    final next = _current();
    if (next == _choice) return;
    _choice = next;
    if (!_choices.isClosed) _choices.add(next);
    _reconcile();
  }

  void _onStart() {
    _unread = true;
    _lastRead = null; // a first answer that is lost is asked for again at the next tick
    _seedRefused = null;
    _seedFailed = false;
    _known = false;
    _inTurn(_firstRead);
    _evaluate();
    _reconcile();
  }

  /// The first look at the radio of this start.
  Future<void> _firstRead() async {
    await _read(keepOnFailure: true); // what was set meanwhile is not set again
    final held = _handedOver ? _radioScope : null;
    _doubted = held != null && !_voteFor(held) ? held : null;
    _evaluate();
  }

  /// Asks the radio again which scope it holds, while its learning is in use and the session runs.
  /// A radio that does not answer keeps what was known.
  void _reread() {
    if (!(_unread || _radioHolds || _radioHelps) || !session.isStarted) return;
    _lastRead = session.now();
    if (_unread) {
      _inTurn(() async {
        if (_unread) await _firstRead();
      });
      _reconcile();
      return;
    }
    _inTurn(() async {
      // What the radio holds is not its own scope until that is given back: this tries it again.
      if (_debts.containsKey(_radioKey)) return _radioHolds ? _handOver() : _seed();
      await _read(keepOnFailure: true);
      _evaluate();
      _reconcile();
    });
  }

  /// Asks the radio which scope it holds, and whether it learns it by itself. A radio that can learn
  /// answers with the code alone while it holds no scope and its learning is off, as one that cannot
  /// does: that answer counts only at a start, where the radio may be another. A radio that refuses
  /// the question has a firmware from before the scope, which does not learn.
  Future<void> _read({bool keepOnFailure = false}) async {
    final wasKnown = _known;
    _known = false;
    final Uint8List answer;
    try {
      answer = await session.request(buildGetDefaultFloodScopeFrame(), expect: const {respCodeDefaultFloodScope});
    } catch (error) {
      if (error is RadioRefused && _unread) {
        _unread = _canLearn = _handedOver = false;
        _radioScope = null;
        _sayRead();
      }
      if (keepOnFailure) _known = wasKnown;
      rethrow;
    }
    _lastRead = session.now();
    final held = parseDefaultFloodScopeFrame(answer)?.name;
    final saysLearning = answer.length > _learningAt;
    // One that was lent no region answers with the code alone too, and can learn as before.
    if (answer.length > 1 || _unread) _canLearn = saysLearning || (answer.length == 1 && (_debts[_radioKey]?.learns ?? false));
    final first = _unread;
    _unread = false;
    _handedOver = held != null && saysLearning && answer[_learningAt] == 1;
    _radioScope = held == radioDecidesWord ? null : held;
    if (_handedOver || _radioScope != _debts[_radioKey]?.lent) _settle(_radioKey);
    _setHeld = _radioScope == null
        ? buildSetDefaultFloodScopeFrame('')
        : Uint8List.fromList([cmdSetDefaultFloodScope, ...answer.sublist(1, _learningAt)]);
    _onRadio = held;
    _known = true;
    if (first) _sayRead();
  }

  void _sayRead() {
    if (!_firstReads.isClosed) _firstReads.add(null);
  }

  /// Where the answer to command 64 says whether the radio learns: the byte after name and key.
  static const int _learningAt = 1 + defaultFloodScopeNameSize + floodScopeKeySize;

  /// Sets the radio's scope when it is not the one wanted, or when the radio still learns and could
  /// change it. What was sent counts as what the radio holds, whether the radio took it or not: that
  /// is the one attempt, but for a radio that is owed its scope ([_debts]).
  void _reconcile() {
    _inTurn(() async {
      if (_unread && !_ownerChose) return; // the next [_reread] goes on
      if (_radioHolds) {
        await _handOver();
        return;
      }
      if (_radioHelps) {
        await _seed();
        return;
      }
      final wanted = _choice.scope;
      final settled = _known && !_handedOver && _onRadio == wanted && !_debts.containsKey(_radioKey);
      if (!session.isStarted || settled) return;
      _known = true;
      _onRadio = wanted;
      _handedOver = false;
      await session.request(buildSetDefaultFloodScopeFrame(wanted ?? ''), expect: const {respCodeOk});
      _settle(_radioKey);
    });
  }

  /// Turns the radio's own learning on, unless the radio said it is on, and asks what it holds.
  /// Only for a radio that can ([_radioHolds]). Like every other change of the radio's scope it is
  /// tried once: when the choice changes, at a start, and after [during]. On a session that is not
  /// started the request fails, which is not an error here.
  Future<void> _handOver() async {
    if (_known && _handedOver) return;
    await _giveBack();
    await session.request(buildSetDefaultFloodScopeFrame(radioDecidesWord), expect: const {respCodeOk});
    await _read();
    _evaluate();
  }

  /// "Decide for me" on a radio that learns. While the radio holds a scope it learned itself, its
  /// learning is only kept on. Otherwise it is given the engine's choice to start from, then
  /// `<auto>`, and asked what it holds. Tried once, like every other change of the radio's scope.
  Future<void> _seed() async {
    if (!session.isStarted) return;
    await _giveBack();
    if (_learnedByRadio != null) {
      if (_known && _handedOver) return;
      await session.request(buildSetDefaultFloodScopeFrame(radioDecidesWord), expect: const {respCodeOk});
    } else {
      final wanted = _choice.scope;
      if (_known && _handedOver && _onRadio == (wanted ?? radioDecidesWord)) return;
      if (_known && _handedOver && _seedFailed && _seedRefused == wanted) return;
      // A doubted scope is replaced, by nothing when nothing is wanted: `<auto>` alone would keep it.
      final start = wanted ?? (_doubted != null ? '' : null);
      if (start != null && !(_known && _onRadio == wanted)) {
        await session.request(buildSetDefaultFloodScopeFrame(start), expect: const {respCodeOk});
      }
      _doubted = null;
      _seeded = wanted;
      _handedOver = _known = false; // what it said before does not count any more: it is asked below
      await session.request(buildSetDefaultFloodScopeFrame(radioDecidesWord), expect: const {respCodeOk});
      await _read();
      _seedFailed = _radioScope != wanted;
      _seedRefused = _seedFailed ? wanted : null;
      _evaluate();
      return;
    }
    await _read();
    _evaluate();
  }

  /// Sets [scope] as the radio's default (null for none), whatever the choice is, does [work], and
  /// gives the radio the scope it held before. It takes its turn with the other work on the radio's
  /// scope, so nothing changes the scope while [work] runs. What the radio holds is read first, not
  /// guessed: it may have learned another since the last look. A radio that holds [scope] already is
  /// left as it is, since every change is a write to its flash. Fails as [work] does, and as the
  /// session does when the radio does not say what it holds or does not take [scope]; then [work] is
  /// not done.
  Future<void> during(String? scope, Future<void> Function() work) {
    final done = Completer<void>();
    _work = _work.then((_) async {
      try {
        if (!session.isStarted) throw const RadioNotStarted();
        if (_unread) await _read(); // whether the radio is still owed its scope
        await _giveBack();
        await _read(keepOnFailure: true);
        _evaluate();
      } catch (error, stack) {
        done.completeError(error, stack);
        return;
      }
      try {
        if (_radioScope != scope) {
          _debts[_radioKey] = (scope: _radioScope, command: _setHeld, lent: scope, learns: _canLearn);
          final radio = _radioKey;
          await _keepDebts();
          if (!session.isStarted || _radioKey != radio) {
            _settle(radio); // it was lent nothing, and the one connected now is not to be
            throw const RadioLinkLost();
          }
          _handedOver = false;
          await session.request(buildSetDefaultFloodScopeFrame(scope ?? ''), expect: const {respCodeOk});
        }
        await work();
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      }
      try {
        await _giveBack();
      } catch (_) {
        _known = false; // so that the choice, or the radio's learning, is sent again
      }
    });
    _reconcile();
    return done.future;
  }

  /// Gives the radio the scope that [during] took from it, if it is still owed. Fails as the session
  /// does, and then it is still owed.
  Future<void> _giveBack() async {
    final radio = _radioKey, owed = _debts[radio];
    if (owed == null) return;
    await session.request(owed.command, expect: const {respCodeOk});
    _settle(radio);
    _onRadio = _radioScope = owed.scope;
    _handedOver = false;
    _known = true;
  }

  /// One piece of work with the radio at a time, in the order asked. A radio that fails is not an
  /// error here, and no error may stop the work that comes after.
  void _inTurn(Future<void> Function() work) {
    _work = _work.then((_) => work()).catchError((Object _) {});
  }
}
