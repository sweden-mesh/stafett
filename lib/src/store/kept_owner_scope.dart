import 'dart:async';

import '../scope/scope_controller.dart';
import '../scope/scope_engine.dart';
import 'chat_store.dart';

/// Keeps the owner's scope choice across restarts: reads it from the store into a
/// [ScopeController], and saves it whenever the owner chooses something else.
///
/// The rules:
/// - [attach] gives the controller the saved choice before it ends. The controller sends nothing to
///   a radio that is not started, so attach BEFORE the session's start: the first scope the radio
///   is given is then the owner's, never the one the app would pick by itself;
/// - after that every change of the controller's choice is looked at, and the owner's part of it
///   (a name, no scope, automatic, or that the radio decides) is saved when it is not what was saved last. A change the app
///   made by itself (a region learned or dropped) leaves the owner's part as it was and saves
///   nothing; nor does the loading;
/// - "the radio decides" is the owner's choice also while a radio is connected that cannot, and
///   the scope is chosen automatically meanwhile: it stays saved;
/// - saves go to the store one at a time, in the order the owner chose.
class KeptOwnerScope {
  KeptOwnerScope._(this._store, this._saved);

  static Future<KeptOwnerScope> attach(ChatStore store, ScopeController controller) async {
    final saved = await store.loadOwnerScope();
    final kept = KeptOwnerScope._(store, saved);
    kept.follow(controller);
    return kept;
  }

  final ChatStore _store;
  final List<ScopeController> _controllers = [];
  final List<StreamSubscription<ScopeChoice>> _choices = [];
  OwnerScope _saved;

  /// The latest save failed.
  bool _lost = false;
  Future<void> _saving = Future<void>.value();

  /// Gives [controller] the owner's choice, now and whenever it is made on another of the owner's radios,
  /// and takes what is chosen on it as the owner's for all. Before its session's start.
  void follow(ScopeController controller) {
    _saved.applyTo(controller);
    _controllers.add(controller);
    _choices.add(controller.choices.listen((choice) => _onChoice(controller, choice)));
  }

  /// Stops following [controller], whose radio was let go of.
  Future<void> leave(ScopeController controller) async {
    final at = _controllers.indexOf(controller);
    if (at < 0) return;
    _controllers.removeAt(at);
    await _choices.removeAt(at).cancel();
  }

  /// What the owner chose last, as it is, or is about to be, in the store.
  OwnerScope get ownerScope => _saved;

  /// Ends when every save asked for so far is in the store.
  Future<void> get saved => _saving;

  /// Stops following the controller. What was saved stays.
  Future<void> dispose() async {
    for (final choices in _choices) {
      await choices.cancel();
    }
    await _saving;
  }

  static OwnerScope _ownerOf(ScopeController controller, ScopeChoice choice) =>
      controller.radioDecides ? const OwnerScope.radioDecides() : OwnerScope.of(choice);

  void _onChoice(ScopeController controller, ScopeChoice choice) {
    final owner = _ownerOf(controller, choice);
    // With several radios, news that is no longer true is left alone: that of a choice given to one radio
    // can come after the owner has made the next on another, and would take that back.
    if (_controllers.length > 1 && owner != _ownerOf(controller, controller.choice)) return;
    if (owner == _saved && !_lost) return;
    _lost = false;
    _saved = owner;
    // One that fails is saved the next time the scope changes, also when the owner chose nothing new.
    _saving = _saving.then((_) => _store.saveOwnerScope(owner)).catchError((Object _) {
      _lost = true;
    });
    for (final other in _controllers) {
      if (!identical(other, controller)) owner.applyTo(other);
    }
  }
}
