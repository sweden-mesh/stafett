import 'dart:async';

import '../store/chat_store.dart';

/// Whether the app is what the person looks at. The phone's own is `WidgetsLifecycle`; the tests
/// have a fake.
abstract interface class AppLifecycle {
  /// The app is on the screen and takes the person's taps. False behind another app, behind the
  /// lock screen, and with the screen off.
  bool get inFront;

  /// Every change of [inFront], and nothing else.
  Stream<bool> get changes;
}

/// An app that is always looked at: for the tests of everything that does not ask.
class AlwaysInFront implements AppLifecycle {
  const AlwaysInFront();

  @override
  bool get inFront => true;

  @override
  Stream<bool> get changes => const Stream<bool>.empty();
}

/// The conversation the person is reading: the one whose chat is the top screen, and only while
/// the app is in front. Null for none.
ConversationId? conversationOnScreen({required ConversationId? topChat, required bool appInFront}) =>
    appInFront ? topChat : null;

/// Which conversation is on the screen, for everything that treats a message there as read: the
/// unread count and the notifications.
///
/// A chat screen says [show] when it is the top screen and [leave] when it is covered or closed.
/// [onScreen] follows [conversationOnScreen].
class Attention {
  Attention(this.lifecycle) {
    _subscription = lifecycle.changes.listen((_) => _tell());
  }

  final AppLifecycle lifecycle;
  final StreamController<ConversationId?> _changes = StreamController<ConversationId?>.broadcast(sync: true);
  late final StreamSubscription<bool> _subscription;
  ConversationId? _top;
  ConversationId? _last;

  ConversationId? get onScreen => conversationOnScreen(topChat: _top, appInFront: lifecycle.inFront);

  /// Every change of [onScreen], said before the call that made it returns.
  Stream<ConversationId?> get changes => _changes.stream;

  /// The chat of [id] is the top screen.
  void show(ConversationId id) {
    _top = id;
    _tell();
  }

  /// The chat of [id] is covered or closed. Another chat that became the top one stays.
  void leave(ConversationId id) {
    if (_top != id) return;
    _top = null;
    _tell();
  }

  void _tell() {
    final now = onScreen;
    if (now == _last) return;
    _last = now;
    if (!_changes.isClosed) _changes.add(now);
  }

  Future<void> dispose() async {
    await _subscription.cancel();
    await _changes.close();
  }
}
