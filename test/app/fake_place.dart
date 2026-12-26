import 'dart:async';

import 'package:stafett/src/app/alarm_sender.dart';

/// The phone's place as `PhonePlace.kt` gives it: at once when [here] is set, otherwise when
/// [arrive] is called, and null at the limit, at a stop, and when a new search takes over.
class FakePlace implements PlaceNow {
  FakePlace({this.here, this.allows = true});

  (double, double)? here;

  /// How old the place is when the phone gives it.
  Duration age = Duration.zero;

  /// What Android says when asked, and what the owner's settings say now.
  bool allows;

  /// The person says yes to Android's question.
  bool allowsWhenAsked = false;

  /// A place that was already on its way when the search was stopped: it comes all the same.
  bool late = false;
  int asked = 0, searches = 0, stops = 0;
  Completer<((double, double), Duration)?>? _running;
  Timer? _end;

  bool get searching => _running != null;

  @override
  Future<bool> allowed() async => allows;

  @override
  Future<bool> ask() async {
    asked++;
    if (allowsWhenAsked) allows = true;
    return allows;
  }

  @override
  Future<((double, double), Duration)?> find(Duration limit) {
    _finish(null);
    searches++;
    if (!allows) return Future.value(null);
    if (here != null) return Future.value((here!, age));
    final running = _running = Completer();
    _end = Timer(limit, () => _finish(null));
    return running.future;
  }

  void arrive((double, double) at) {
    here = at;
    _finish(at);
  }

  void _finish((double, double)? at) {
    _end?.cancel();
    _running?.complete(at == null ? null : (at, age));
    _running = null;
  }

  @override
  Future<void> stop() async {
    stops++;
    if (!late) _finish(null);
  }
}
