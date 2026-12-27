import 'dart:async';

import 'package:flutter/services.dart';

import '../secrets.dart';

/// Android's keystore, through the app's own few lines of Android code (`Secrets.kt`): each value is
/// encrypted with a key that never leaves the keystore, and kept in the app's folder that is never
/// backed up. A phone where that fails, or that does not answer in [patience], keeps nothing: [read] gives null.
class PhoneSecrets implements Secrets {
  static const MethodChannel _phone = MethodChannel('stafett/secrets');

  PhoneSecrets({this.patience = const Duration(seconds: 5)});

  final Duration patience;

  Future<T?> _ask<T>(String method, Map<String, Object?> arguments) async {
    try {
      return await _phone.invokeMethod<T>(method, arguments).timeout(patience);
    } on TimeoutException {
      return null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<String?> read(String name) => _ask<String>('read', {'name': name});

  @override
  Future<void> write(String name, String value) => _ask<void>('write', {'name': name, 'value': value});

  @override
  Future<bool> delete(String name) async => await _ask<bool>('delete', {'name': name}) ?? false;
}
