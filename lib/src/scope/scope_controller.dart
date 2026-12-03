import 'dart:async';
import 'dart:typed_data';

import '../../connector/meshcore_protocol.dart';
import '../radio/outbox.dart';
import '../radio/radio_exception.dart';
import '../radio/radio_session.dart';
import 'region_announcement.dart';
import 'scope_engine.dart';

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
class ScopeController {
  ScopeController(this.session, this.outbox, {ScopeEngine? engine, this.tick = const Duration(minutes: 1)})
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

  final StreamController<ScopeChoice> _choices = StreamController<ScopeChoice>.broadcast();
  late final List<StreamSubscription<Object?>> _subscriptions;
  late ScopeChoice _choice;
  bool _noScope = false;

  /// Messages whose first flood was not repeated and whose end is not known yet.
  final Set<int> _open = {};

  /// Messages already given to the engine.
  final Set<int> _counted = {};

  /// What the radio holds, as far as is known: read from it, or last sent to it.
  String? _onRadio;
  bool _known = false;
  Future<void> _work = Future<void>.value();

  /// The scope in use and where it came from.
  ScopeChoice get choice => _choice;

  /// Every change of [choice].
  Stream<ScopeChoice> get choices => _choices.stream;

  /// The owner chooses a region. A `#` in front, spaces around and capital letters are taken away.
  /// Throws [ArgumentError] when what is left is not a region's name.
  void chooseScope(String name) {
    var wanted = name.trim().toLowerCase();
    if (wanted.startsWith('#')) wanted = wanted.substring(1);
    if (!RegionAnnouncement.isRegionName(wanted)) throw ArgumentError.value(name, 'name', 'not a region name');
    _noScope = false;
    engine.chosen = wanted;
    _evaluate();
  }

  /// The owner chooses to send without a scope.
  void chooseNoScope() {
    _noScope = true;
    engine.chosen = null;
    _evaluate();
  }

  /// The owner hands the choice back: learned from the repeaters, else the country's, else none.
  void chooseAutomatic() {
    _noScope = false;
    engine.chosen = null;
    _evaluate();
  }

  /// Stops listening. The radio keeps the scope it has.
  Future<void> dispose() async {
    _ticking?.cancel();
    _ticking = null;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _choices.close();
  }

  void _nextTick() {
    _ticking = session.newTimer(tick, () {
      _nextTick();
      _evaluate();
    });
  }

  int _now() => session.now().millisecondsSinceEpoch;

  ScopeChoice _current() => _noScope ? const ScopeChoice(null, ScopeSource.chosen) : engine.choice(_now());

  void _onPush(Uint8List frame) {
    final announcement = RegionAnnouncement.fromPushFrame(frame);
    if (announcement == null) return;
    engine.heardAnnouncement(announcement, _now());
    _evaluate();
  }

  void _onOutcome(FloodOutcome outcome) {
    final id = outcome.messageId;
    if (outcome.attempt >= 2) {
      // The last flood of the message: after it nothing more is said about it.
      final counted = _counted.remove(id);
      _open.remove(id);
      if (!counted) _count(repeated: outcome.repeated);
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
    if (message.attempts >= 2 || !_open.contains(message.id)) return;
    if (message.state == DeliveryState.delivered) {
      _open.remove(message.id);
      _count(repeated: true);
    } else if (message.state == DeliveryState.notConfirmed) {
      _open.remove(message.id);
      _count(repeated: false);
    }
  }

  void _count({required bool repeated}) {
    if (!_noScope) engine.floodOutcome(repeated: repeated, now: _now());
    _evaluate();
  }

  void _evaluate() {
    final next = _current();
    if (next == _choice) return;
    _choice = next;
    if (!_choices.isClosed) _choices.add(next);
    _reconcile();
  }

  void _onStart() {
    _inTurn(() async {
      _known = false;
      final answer = await session.request(buildGetDefaultFloodScopeFrame(), expect: const {respCodeDefaultFloodScope});
      _onRadio = parseDefaultFloodScopeFrame(answer)?.name;
      _known = true;
    });
    _evaluate();
    _reconcile();
  }

  /// Sets the radio's scope when it is not the one wanted. What was sent counts as what the radio
  /// holds, whether the radio took it or not: that is the one attempt.
  void _reconcile() {
    _inTurn(() async {
      final wanted = _choice.scope;
      if (!session.isStarted || (_known && _onRadio == wanted)) return;
      _known = true;
      _onRadio = wanted;
      await session.request(buildSetDefaultFloodScopeFrame(wanted ?? ''), expect: const {respCodeOk});
    });
  }

  /// Sets [scope] as the radio's default (null for none), whatever the choice is, does [work], and
  /// then lets the radio have the chosen scope back. It takes its turn with the other work
  /// on the radio's scope, so nothing changes the scope while [work] runs. Fails as [work] does,
  /// and as the session does when the radio does not take [scope]; then [work] is not done.
  Future<void> during(String? scope, Future<void> Function() work) {
    final done = Completer<void>();
    _work = _work.then((_) async {
      try {
        if (!session.isStarted) throw const RadioNotStarted();
        // Always sent, also when the radio is thought to hold it: what was sent to the radio once
        // counts as held even if the radio refused it, and [work] must not run on a guess.
        _known = false;
        await session.request(buildSetDefaultFloodScopeFrame(scope ?? ''), expect: const {respCodeOk});
        _onRadio = scope;
        _known = true;
        await work();
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    _reconcile();
    return done.future;
  }

  /// One piece of work with the radio at a time, in the order asked. A radio that fails is not an
  /// error here.
  void _inTurn(Future<void> Function() work) {
    _work = _work.then((_) => work()).catchError((Object _) {}, test: (e) => e is RadioException);
  }
}
