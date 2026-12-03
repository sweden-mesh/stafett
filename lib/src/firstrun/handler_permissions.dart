import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' as handler;

import 'phone_permissions.dart';

/// The phone's permissions through permission_handler. Thin on purpose: every decision is in the
/// first run, which is tested with a fake; this file only translates.
class HandlerPermissions implements PhonePermissions {
  static const MethodChannel _phone = MethodChannel('stafett/phone');

  /// Android 12 and newer ask for these two. On Android 11 and older the package answers "granted"
  /// for both, and the scan itself then fails for want of the location permission the app does not
  /// ask for: the link layer says that as "permission missing".
  static const List<handler.Permission> _bluetooth = [handler.Permission.bluetoothScan, handler.Permission.bluetoothConnect];

  @override
  Future<bool> hasBluetooth() async {
    for (final permission in _bluetooth) {
      if (!await permission.isGranted) return false;
    }
    return true;
  }

  @override
  Future<Permit> askBluetooth() async => _worst((await _bluetooth.request()).values);

  @override
  Future<bool> hasNotifications() => handler.Permission.notification.isGranted;

  @override
  Future<Permit> askNotifications() async => _worst([await handler.Permission.notification.request()]);

  @override
  Future<void> openAppSettings() async {
    await handler.openAppSettings();
  }

  @override
  Future<void> openBluetoothSettings() async {
    try {
      await _phone.invokeMethod<void>('openBluetoothSettings');
    } on PlatformException {
      await handler.openAppSettings();
    } on MissingPluginException {
      await handler.openAppSettings();
    }
  }

  static Permit _worst(Iterable<handler.PermissionStatus> answers) {
    if (answers.any((a) => a.isPermanentlyDenied || a.isRestricted)) return Permit.refusedForGood;
    if (answers.every((a) => a.isGranted || a.isLimited || a.isProvisional)) return Permit.granted;
    return Permit.refused;
  }
}
