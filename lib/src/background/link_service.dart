import 'dart:async';

import '../app/app_state.dart';
import '../link/chosen_link.dart';
import '../link/link.dart';
import '../store/chat_store.dart';
import '../ui/status_line.dart';
import '../ui/strings.dart';
import 'notifier.dart';

/// What the service's notification says: the link's state in the status line's words, with the
/// radio's name where the status line counts repeaters, and for a fault what to do about it.
NoticeWords serviceWords(AppStatus status) {
  if (status.link == LinkState.connected && status.isStarted) {
    final name = status.radioName!;
    return NoticeWords(name.isEmpty ? Strings.connected : Strings.serviceConnectedTo(name));
  }
  final line = statusWords(status, hasRadio: true).words;
  return switch (status.link == LinkState.off ? status.fault : null) {
    null => NoticeWords(line),
    LinkFault.bluetoothOff => NoticeWords(line, Strings.doBluetoothOn),
    LinkFault.staleBond || LinkFault.pairingRefused || LinkFault.permissionMissing => NoticeWords(line, Strings.serviceOpenToFix),
    LinkFault.outOfRange || LinkFault.radioGone || LinkFault.other => NoticeWords(line, Strings.doOutOfRange),
  };
}

/// The service runs while a radio is chosen and the owner has not switched it off.
bool serviceWanted({required bool hasRadio, required bool switchedOn}) => hasRadio && switchedOn;

/// The owner's switch among the settings. On when nothing was saved.
extension ServiceSetting on ChatStore {
  static const String key = 'service.on';

  Future<bool> loadServiceOn() async => await setting(key) != 'off';

  Future<void> saveServiceOn(bool on) => putSetting(key, on ? null : 'off');
}

/// Keeps the foreground service in step with the app: running while [serviceWanted], with
/// [serviceWords] in its notification.
///
/// The rules:
/// - it is looked at again whenever a radio is chosen or let go, the status changes, or the owner
///   turns the switch;
/// - the notification is written again only when its words change;
/// - a start that Android has not confirmed is asked for again at the next of those moments: the
///   phone refuses a start while the radio's permission is not given yet;
/// - the app is never started by this: after the phone restarts, nothing runs until the owner
///   opens Stafett.
class LinkService {
  LinkService._(this.app, this.link, this.notifier, this._on);

  static Future<LinkService> start(AppState app, ChosenLink link, Notifier notifier) async {
    final service = LinkService._(app, link, notifier, await app.store.loadServiceOn());
    service._subscriptions = [
      link.choices.listen((_) => service._look()),
      app.statuses.listen((_) => service._look()),
    ];
    await service._look();
    return service;
  }

  final AppState app;
  final ChosenLink link;
  final Notifier notifier;
  late final List<StreamSubscription<Object?>> _subscriptions;
  bool _on;
  NoticeWords? _shown;
  bool _running = false;
  Future<void> _work = Future<void>.value();

  /// The owner's switch.
  bool get on => _on;

  /// Ends when the service is as the app's state so far wants it.
  Future<void> get settled => _work;

  /// Turns the switch, and remembers it.
  Future<void> setOn(bool on) async {
    _on = on;
    await app.store.saveServiceOn(on);
    await _look();
  }

  /// One look at a time, each at the state as it is when its turn comes.
  Future<void> _look() => _work = _work.then((_) => _apply());

  Future<void> _apply() async {
    if (!serviceWanted(hasRadio: link.hasRadio, switchedOn: _on)) {
      _shown = null;
      if (!_running) return;
      _running = false;
      await notifier.letGo();
      return;
    }
    final words = serviceWords(app.status);
    if (words == _shown) return;
    _running = true;
    _shown = await notifier.keepAlive(words) ? words : null;
  }

  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }
}
