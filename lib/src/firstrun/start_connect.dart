import 'dart:async';

import '../app/app_state.dart';
import '../link/ble_link.dart';
import '../link/link.dart';

/// Opens the remembered radio's link when the app starts, again while the radio is not found, and
/// again after a link that does not reconnect by itself has dropped.
///
/// The rules:
/// - a try that fails because the radio is away (out of reach, gone, anything unnamed) is made
///   again after [delays], the last of which repeats: there is no last try. The schedule is
///   [BleLink.reconnectDelays], which says all of it;
/// - a failure the person has to act on (Bluetooth off, permission, pairing) ends the tries: the
///   status line says what to do;
/// - once the link is open the tries end. A Bluetooth link then reconnects by itself;
/// - a link that does not ([Link.reconnectsItself], a USB cable's) and goes off by a fault the
///   person need not act on is tried again from the first wait: the radio is opened when it is
///   plugged back in;
/// - a link that is not off when [start] is called is left as it is, and watched, unless a "Disconnect" is on its
///   way: it is opened after that;
/// - with several radios it is one of them whose link this is about, and the app makes the tries of the others.
///   When that one is let go of, the tries go on with the link that is [AppState.link] then;
/// - [stop] ends the tries and the watching at once.
class StartConnect {
  StartConnect(this.app, {TimerFactory timer = Timer.new, this.delays = BleLink.reconnectDelays}) : _newTimer = timer;

  final AppState app;
  final List<Duration> delays;
  final TimerFactory _newTimer;
  StreamSubscription<LinkState>? _watch;
  StreamSubscription<void>? _change;

  /// The wait before the next try.
  Timer? _timer;

  /// The try under way. It outlives [stop]: nobody can call it back, and a [start] for the same link takes it
  /// over, since a link that is opening cannot be opened once more.
  _Try? _under;
  int _tries = 0;
  bool _asked = true;

  /// A try is running or waiting.
  bool get trying => _watch != null && (_timer != null || _under != null);

  static bool needsPerson(LinkFault fault) => fault.needsPerson;

  /// Whether a link that is [state] with [fault] is opened again from here.
  static bool reopens(LinkState state, LinkFault? fault, {required bool reconnectsItself}) =>
      state == LinkState.off && fault != null && !needsPerson(fault) && !reconnectsItself;

  /// [asked]: the person, or the start of the app. Without it nothing is opened that waits for the person.
  void start({bool asked = true}) {
    if (_watch == null) _follow();
    // "Disconnect" in the notification came while a try ran or waited: that one is over, and this is a new start.
    if (app.heldByYou) {
      _stopWaiting();
      _under = null;
    }
    if (trying || app.link.state != LinkState.off && !app.isLeaving || !asked && (app.link.fault?.needsPerson ?? false)) return;
    _begin(asked: asked);
  }

  /// A radio's setup is over, finished or left, for which the tries were stopped. [several]: there were several
  /// radios before it.
  void afterSetup({required bool several}) {
    if (app.heldByYou) return;
    // Of several radios, one that waits for its "Connect" goes on waiting: this was about another.
    start(asked: !several);
    // But a permission that was given here is for all of them.
    for (final radio in app.radios) {
      if (radio.link.fault == LinkFault.permissionMissing) app.reconnect(radio);
    }
  }

  void stop() {
    _stopWaiting();
    _watch?.cancel();
    _watch = null;
    _change?.cancel();
    _change = null;
  }

  void _stopWaiting() {
    _timer?.cancel();
    _timer = null;
  }

  void _follow() {
    // A try for a radio that was let go of says nothing about the next one.
    if (!identical(_under?.link, app.link)) _under = null;
    _watch = app.link.states.listen((_) => _dropped());
    _change = app.firstChanged.listen((_) => _changed());
  }

  /// The link is another radio's now, or it is to be tried from here.
  void _changed() {
    stop();
    _follow();
    if (!app.heldByYou && !app.firstNeedsPerson && app.link.state == LinkState.off) _begin(asked: false);
  }

  /// [asked]: the person, or the start of the app, not a link that dropped.
  void _begin({bool asked = true}) {
    _asked = asked;
    _tries = 0;
    _try();
  }

  void _dropped() {
    final link = app.link;
    if (trying || app.heldByYou || !reopens(link.state, link.fault, reconnectsItself: link.reconnectsItself)) return;
    _begin(asked: false);
  }

  Future<void> _try() async {
    LinkFault? fault;
    final mine = _under = _Try(app.link);
    try {
      await app.connect(again: _tries > 0 || !_asked);
    } on LinkException catch (error) {
      fault = error.fault;
    }
    // Another try took its place, or its radio was let go of.
    if (!identical(mine, _under)) return;
    _under = null;
    // Stopped.
    if (_watch == null) return;
    // It can have opened and gone off again before the radio answered, and nobody else heard of that.
    if (fault == null) return _dropped();
    if (needsPerson(fault)) return;
    // An old try of another radio behind the same link: this one is there already.
    if (app.link.state != LinkState.off) return;
    final delay = delays[_tries < delays.length ? _tries : delays.length - 1];
    _tries++;
    _timer = _newTimer(delay, () {
      _timer = null;
      // "Disconnect" in the notification can come between two tries, and a setup can have opened the link.
      if (!app.heldByYou && app.link.state == LinkState.off) _try();
    });
  }
}

/// One try to open [link].
class _Try {
  _Try(this.link);

  final Link link;
}
