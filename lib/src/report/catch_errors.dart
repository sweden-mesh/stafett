import 'package:flutter/foundation.dart';

/// Hands every error nobody caught to [keep], and then on to whoever had it before: Flutter's own
/// (an error while building, laying out or painting a screen), and the phone's (an error in work
/// that no screen waited for). The third place, the zone the app runs in, is `main`'s.
///
/// [keep] gets the error, its stack, and for Flutter's own the part of Flutter that caught it,
/// which is a fixed word such as "widgets library". The error's description is not passed on: it
/// can hold what is on the screen.
void catchErrors(void Function(Object error, StackTrace? stack, {String where}) keep) {
  final shown = FlutterError.onError;
  FlutterError.onError = (details) {
    keep(details.exception, details.stack, where: details.library ?? '');
    shown?.call(details);
  };
  final before = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    keep(error, stack);
    return before?.call(error, stack) ?? false;
  };
}
