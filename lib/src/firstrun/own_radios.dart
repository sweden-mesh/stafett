import 'dart:async';
import 'dart:convert';

import '../app/app_state.dart';
import '../app/radio_parts.dart';
import '../link/chosen_link.dart';
import '../link/link.dart';
import 'kept_radio.dart';
import 'start_connect.dart';

/// One of the owner's radios: what the app holds of it, its link, and what is remembered.
class OwnRadio {
  OwnRadio._(this.parts, this.link, this.kept);

  final RadioParts parts;
  final ChosenLink link;

  /// What is remembered. Null for none, and for a radio being set up for the first time.
  KeptRadio? kept;

  /// The radio its link is on while it is set up, in place of [kept].
  KeptRadio? _trying;

  /// The public key that is saved for [kept]. Null until that is done.
  String? _noted;

  /// Its link was there when it last said something.
  bool _there = false;
}

/// The owner's radios: those the app holds ([AppState.radios]) together with those remembered
/// ([KeptRadio]). Adding, replacing, ordering and letting go of one is done here, and touches no other.
///
/// The rules:
/// - there is always one, without a radio before the first is chosen and after the last is let go of;
/// - a radio is remembered when it has answered ([keep]), and one that did not leaves everything as it
///   was ([giveBack]);
/// - the public key of each is kept, so that what it knew can be forgotten with it also when it has not been
///   there since the app started. When another radio answers in its place, a reset one or another on
///   the same cable, the first one's contacts are forgotten too. What the app was closed in the middle of is
///   done at its next start;
/// - one radio at most is on a cable: the phone names a cable anew each time it is plugged in, so two could not be
///   told apart, and the phone's serial service holds one;
/// - a radio on a cable that is pulled out is opened again when it is back, also when it is not the first;
/// - one thing at a time, in the order they are asked for.
class OwnRadios {
  OwnRadios._(this.app, this._linkFor);

  /// [link] is the one [app] was opened on, with the first remembered radio chosen, or none. The others are
  /// added here, and opened by the app's first "Connect".
  static Future<OwnRadios> open(AppState app, ChosenLink link, {required Link Function(KeptRadio) linkFor}) async {
    final own = OwnRadios._(app, linkFor);
    final kept = link.hasRadio ? await app.store.loadKeptRadios() : const <KeptRadio>[];
    own._take(OwnRadio._(app.radios.first, link, kept.firstOrNull));
    for (final radio in kept.skip(1)) {
      await own._add(radio, waits: true);
    }
    if (own._byParts.length == 1) app.onlyOneLeft();
    await own._forgetLeftovers();
    await own._sayWho();
    return own;
  }

  final AppState app;
  final Link Function(KeptRadio) _linkFor;
  final Map<RadioParts, OwnRadio> _byParts = {};
  final Map<RadioParts, List<StreamSubscription<void>>> _listening = {};
  final StreamController<void> _choices = StreamController<void>.broadcast();
  Future<void> _turn = Future<void>.value();

  /// All of them, in the owner's order.
  List<OwnRadio> get all => [for (final parts in app.radios) ?_byParts[parts]];

  /// The one that sends now.
  OwnRadio get inUse => _byParts[app.radioInUse]!;

  /// A radio was chosen.
  bool get hasRadio => all.any((radio) => radio.link.hasRadio);

  /// One event after every radio that was chosen, let go of or moved.
  Stream<void> get choices => _choices.stream;

  /// The one the app's status is about: the one in use, or while that is away another that is there or that the
  /// person has to do something about.
  OwnRadio get shown => _byParts[app.radioShown]!;

  /// The one whose parts are [parts]. Null when it is let go of.
  OwnRadio? of(RadioParts parts) => _byParts[parts];

  /// Whether [radio] is one of them, apart from [but]. Any radio on a cable is, when one is.
  bool holds(KeptRadio radio, {OwnRadio? but}) =>
      all.any((own) => !identical(own, but) && (_isSame(own.kept, radio) || _isSame(own._trying, radio)));

  static bool _isSame(KeptRadio? a, KeptRadio b) => a != null && a.kind == b.kind && (a.id == b.id || a.kind == RadioKind.usb);

  /// Puts [radio] behind a link of its own, or behind that of [instead], for whoever sets it up. Its link is not
  /// opened here. [keep] or [giveBack] comes next, with the same [radio]: a place can have been begun anew
  /// meanwhile, from another screen, and what the first one learns is then not about the second one's radio.
  Future<OwnRadio> begin(KeptRadio radio, {OwnRadio? instead}) => _inTurn(() async {
    // One that is remembered already, as a list on a screen was old, is set up anew in its own place. So is one more
    // that is still being set up, from a screen that was left.
    final place = all.where((own) => _isSame(own.kept, radio)).firstOrNull ?? (instead != null && _byParts.containsValue(instead)
        ? instead
        : all.where((own) => !own.link.hasRadio || own.kept == null && _isSame(own._trying, radio)).firstOrNull);
    // Any other try of the same radio is over: it is in one place at a time.
    for (final other in all) {
      if (!identical(other, place) && _isSame(other._trying, radio)) await _endTry(other);
    }
    if (place == null) return _add(null, trying: radio);
    place._trying = radio;
    await app.handOver(place.parts);
    await place.link.choose(_linkFor(radio));
    return place;
  });

  /// The [radio] [begin] gave [place] answered: it is remembered. False when that try is over: it was given back, or
  /// the place was begun anew.
  Future<bool> keep(OwnRadio place, KeptRadio radio) => _inTurn(() async {
    final before = place.kept;
    if (!identical(place._trying, radio) || !_byParts.containsValue(place)) return false;
    place
      ..kept = radio
      .._noted = null
      .._trying = null;
    // The cable can have gone since it answered.
    _reopen(place);
    try {
      await _save();
      if (before != null && _entry(before) != _entry(radio)) await _forget(before);
      await _noteKey(place);
    } catch (_) {
      // A full phone: the radio answered, and is the owner's until the app is closed. What is left to forget
      // is forgotten at the app's next start.
    }
    return true;
  });

  /// The [radio] [begin] gave [place] did not answer, or is not wanted: the one before it is there again, or none.
  /// Nothing when that try is over, also as the radio was kept.
  Future<void> giveBack(OwnRadio place, KeptRadio radio) => _inTurn(() async {
    if (identical(place._trying, radio) && _byParts.containsValue(place)) await _endTry(place);
  });

  Future<void> _endTry(OwnRadio place) async {
    place._trying = null;
    final before = place.kept;
    if (before == null && _byParts.length > 1) return _drop(place);
    await app.handOver(place.parts);
    await place.link.choose(before == null ? null : _linkFor(before));
    if (before != null) app.reconnect(place.parts);
  }

  /// Lets go of [place]: it is not remembered, its link is closed, and those only it knew are forgotten. The
  /// others are left as they are. The last one leaves its place without a radio.
  Future<void> letGo(OwnRadio place) => _inTurn(() async {
    if (!_byParts.containsValue(place)) return;
    final kept = place.kept, key = place.parts.lastKnown?.key;
    // First: a phone that cannot save it lets go of nothing.
    await _save(but: place);
    place
      ..kept = null
      .._trying = null;
    if (_byParts.length > 1) {
      await _drop(place);
    } else {
      await app.handOver(place.parts);
      await place.link.choose(null);
    }
    if (kept == null) return;
    try {
      await _forget(kept, key: key);
    } catch (_) {
      // The radio is gone all the same, and the app's next start forgets what it knew.
    }
  });

  /// Gives them the owner's order, the first choice first, and remembers it. It counts at once. One that was let go
  /// of meanwhile is left out, and one that came meanwhile is last.
  Future<void> order(List<OwnRadio> order) => _inTurn(() async {
    final now = all;
    app.orderRadios([for (final radio in {...order.where(now.contains), ...now}) radio.parts]);
    _choices.add(null);
    await _save();
  });

  Future<void> dispose() async {
    for (final listening in [..._listening.values]) {
      for (final subscription in listening) {
        await subscription.cancel();
      }
    }
    await _choices.close();
  }

  Future<OwnRadio> _add(KeptRadio? kept, {KeptRadio? trying, bool waits = false}) async {
    final link = ChosenLink();
    await link.choose(_linkFor((trying ?? kept)!));
    final place = OwnRadio._(await app.addRadio(link, waits: waits), link, kept).._trying = trying;
    _take(place);
    _choices.add(null);
    return place;
  }

  void _take(OwnRadio place) {
    _byParts[place.parts] = place;
    _listening[place.parts] = [
      place.link.choices.listen(_choices.add),
      place.link.states.listen((state) => _onLink(place, state)),
      place.parts.session.starts.listen((_) => _inTurn(() => _noteKey(place)).ignore()),
      // The phone can have been full at the start: tried again with its news, or those it knows could not be forgotten
      // with it when it never comes back.
      place.parts.contacts.changed.listen((_) {
        if (place._noted != place.parts.key) _inTurn(() => _noteKey(place)).ignore();
      }),
    ];
  }

  /// The app opens a radio again when its link was there, went off and does not try by itself: one on a cable, when
  /// that is plugged in again. Not one that is being set up, and not the first,
  /// which `StartConnect` opens: told by both, it would be tried twice.
  void _onLink(OwnRadio place, LinkState state) {
    final wasThere = place._there;
    place._there = state == LinkState.connected;
    if (wasThere && place._trying == null) _reopen(place);
  }

  void _reopen(OwnRadio place) {
    final link = place.link;
    if (identical(app.link, link)) return;
    if (StartConnect.reopens(link.state, link.fault, reconnectsItself: link.reconnectsItself)) app.reconnect(place.parts);
  }

  Future<void> _drop(OwnRadio place) async {
    _byParts.remove(place.parts);
    // Now, not when its link is closed: that can take seconds, and it is nobody's radio from here on.
    _choices.add(null);
    for (final subscription in _listening.remove(place.parts) ?? const <StreamSubscription<void>>[]) {
      await subscription.cancel();
    }
    await app.removeRadio(place.parts);
    _choices.add(null);
  }

  Future<void> _save({OwnRadio? but}) =>
      app.store.saveKeptRadios([for (final radio in all) if (!identical(radio, but)) ?radio.kept]);

  /// The setting with the public key each remembered radio had last.
  static const String keysSetting = 'radio.keys';
  static String _entry(KeptRadio radio) => '${radio.kind.name} ${radio.id}';

  Future<Map<String, String>> _keys() async => {
    ...?(jsonDecode(await app.store.setting(keysSetting) ?? 'null') as Map<String, dynamic>?)?.cast<String, String>(),
  };

  /// Tells the app the key and name of each radio, before any of them has been there.
  Future<void> _sayWho() async {
    try {
      final keys = await _keys();
      for (final place in all) {
        final kept = place.kept, key = kept == null ? null : keys[_entry(kept)];
        if (key != null) place.parts.noted = (key: key, name: kept!.name.trim());
      }
    } on Object {
      // Not what is written here: a radio is then named when it has been there.
    }
  }

  Future<void> _saveKeys(Map<String, String> keys) =>
      app.store.putSetting(keysSetting, keys.isEmpty ? null : jsonEncode(keys));

  Future<void> _noteKey(OwnRadio place) async {
    final kept = place.kept, key = place.parts.key;
    if (kept == null || place._trying != null || key == null) return;
    final keys = await _keys(), entry = _entry(kept), before = keys[entry];
    if (before == key) {
      place._noted = key;
      return;
    }
    // Before the new one takes its place: closed in between, the app does it again.
    if (before != null) await _forgetKey(before, keys..remove(entry));
    await _saveKeys({...keys, entry: key});
    place._noted = key;
  }

  /// [key]: what the radio last said it was, as the phone may not have noted it.
  Future<void> _forget(KeptRadio radio, {String? key}) async {
    final keys = await _keys(), noted = keys.remove(_entry(radio));
    for (final gone in {?key, ?noted}) {
      await _forgetKey(gone, keys);
    }
    if (noted != null) await _saveKeys(keys);
  }

  /// Not when it is another of the owner's, by [keys] or by what it says: the same radio can be known over
  /// Bluetooth and by its cable.
  Future<void> _forgetKey(String key, Map<String, String> keys) async {
    if (keys.containsValue(key) || all.any((own) => own.parts.key == key)) return;
    await app.forgetContactsOf(key);
  }

  /// Those whose radio is not remembered any more: the app was closed, or the phone was full, before what they
  /// knew was forgotten.
  Future<void> _forgetLeftovers() async {
    try {
      final entries = {for (final own in all) if (own.kept case final kept?) _entry(kept)};
      final keys = await _keys(), left = {...keys}..removeWhere((entry, _) => !entries.contains(entry));
      if (left.length == keys.length) return;
      for (final key in {...keys.values}) {
        await _forgetKey(key, left);
      }
      await _saveKeys(left);
    } catch (_) {
      // Next time then: a full phone is no reason not to start.
    }
  }

  Future<T> _inTurn<T>(Future<T> Function() work) {
    final done = _turn.then((_) => work());
    _turn = done.then((_) {}, onError: (Object _) {});
    return done;
  }
}
