import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app_lifecycle.dart';

/// Flutter's word for where the app is, as [AppLifecycle] asks it. Before Flutter has said
/// anything the app was just opened, so it is in front. "Inactive" is not in front: something of
/// the phone's lies over the app (the notification shade, a question from Android).
bool isInFront(AppLifecycleState? state) => state == null || state == AppLifecycleState.resumed;

/// The app's place on the phone, from Flutter. Thin: the rule is [isInFront].
class WidgetsLifecycle with WidgetsBindingObserver implements AppLifecycle {
  WidgetsLifecycle() : _inFront = isInFront(WidgetsBinding.instance.lifecycleState) {
    WidgetsBinding.instance.addObserver(this);
  }

  final StreamController<bool> _changes = StreamController<bool>.broadcast();
  bool _inFront;

  @override
  bool get inFront => _inFront;

  @override
  Stream<bool> get changes => _changes.stream;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final now = isInFront(state);
    if (now == _inFront) return;
    _inFront = now;
    _changes.add(now);
  }
}
