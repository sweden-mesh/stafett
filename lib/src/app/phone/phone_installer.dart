import 'package:flutter/services.dart';

import '../app_update.dart';

/// Android's package installer, through the app's own few lines of Android code (`MainActivity.kt`).
/// Thin on purpose: what is installed is decided and checked by [Updates], which is tested with a
/// fake. On a phone that is not Android every call does nothing.
class PhoneInstaller implements Installer {
  static const MethodChannel _phone = MethodChannel('stafett/phone');

  static Future<T?> _ask<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _phone.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<String?> folder() => _ask<String>('updateFolder');

  @override
  Future<InstallStart> install(String path) async => switch (await _ask<String>('installUpdate', {'path': path})) {
    'started' => InstallStart.started,
    'allow' => InstallStart.allow,
    _ => InstallStart.failed,
  };

  @override
  Future<bool> canInstall() async => await _ask<bool>('canInstallUpdate') ?? false;
}
