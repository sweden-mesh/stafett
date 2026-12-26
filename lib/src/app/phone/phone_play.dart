import 'package:flutter/services.dart';

import '../app_update.dart';
import '../play_update.dart';

/// [PlayStore] through the Play build's Android code (android/app/src/play/kotlin, StoreUpdate.kt).
/// The sideloaded build has none of it: there every call answers "nothing".
class PhonePlay implements PlayStore {
  static const MethodChannel _play = MethodChannel('stafett/play');

  Future<T?> _ask<T>(String method) async {
    try {
      return await _play.invokeMethod<T>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<({int code, bool fetched})?> newer() async {
    final found = await _ask<Map<Object?, Object?>>('newer');
    final code = found?['code'];
    return code is int ? (code: code, fetched: found?['fetched'] == true) : null;
  }

  @override
  Future<PlayFetch> fetch(UpdateProgress progress) async {
    _play.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final [int received, int total] = (call.arguments as List).cast<int>();
      progress(received, total);
    });
    final how = await _ask<String>('fetch');
    _play.setMethodCallHandler(null);
    return switch (how) {
      'fetched' => PlayFetch.fetched,
      'declined' => PlayFetch.declined,
      _ => PlayFetch.failed,
    };
  }

  @override
  Future<bool> restart() async => await _ask<bool>('restart') ?? false;
}
