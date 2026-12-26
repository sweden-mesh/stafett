import 'dart:async';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' as handler;

import 'phone_permissions.dart';

/// The phone's permissions through permission_handler. Thin on purpose: every decision is in the
/// first run, which is tested with a fake; this file only translates.
class HandlerPermissions implements PhonePermissions {
  HandlerPermissions() {
    // Heard all the time: Flutter keeps a message nobody hears, and it would end the next question.
    _questions.setMethodCallHandler((call) async {
      if (call.method == 'interrupted') _open?.complete();
    });
  }

  static const MethodChannel _phone = MethodChannel('stafett/phone');

  /// The last Android version whose Bluetooth scan gives no result without the location permission
  /// (Android 11). The manifest declares that permission up to this version only.
  static const int lastLocationVersion = 30;

  int? _version;

  /// Android's API level. A phone that does not say is taken for a new one: location is not asked for.
  Future<int> _androidVersion() async {
    try {
      return _version ??= await _phone.invokeMethod<int>('androidVersion') ?? lastLocationVersion + 1;
    } on PlatformException {
      return lastLocationVersion + 1;
    } on MissingPluginException {
      return lastLocationVersion + 1;
    }
  }

  @override
  Future<bool> scanNeedsLocation() async => await _androidVersion() <= lastLocationVersion;

  /// Asked of the permission package, which reads the phone's location switch. Only looked at where
  /// the search needs it. A phone that does not say is taken to have it on: the search is tried.
  @override
  Future<bool> locationIsOn() async {
    if (!await scanNeedsLocation()) return true;
    try {
      return !(await handler.Permission.locationWhenInUse.serviceStatus).isDisabled;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  /// Android 12 and newer ask for the two Bluetooth permissions and never for location. On Android
  /// 11 and older the package answers "granted" for those two, and the scan needs the location
  /// permission instead.
  Future<List<handler.Permission>> _bluetooth() async => await scanNeedsLocation()
      ? const [handler.Permission.locationWhenInUse]
      : const [handler.Permission.bluetoothScan, handler.Permission.bluetoothConnect];

  @override
  Future<bool> hasBluetooth() async {
    for (final permission in await _bluetooth()) {
      if (!await permission.isGranted) return false;
    }
    return true;
  }

  /// Says that Android's question went away without an answer; the package never answers then.
  static const MethodChannel _questions = MethodChannel('stafett/permissions');

  /// The question that is open now.
  Completer<void>? _open;

  /// Asks, and takes a question that went away for a no that can be asked again, or for what the
  /// phone has given meanwhile.
  Future<Permit> _ask(List<handler.Permission> wanted) async {
    final open = _open = Completer<void>();
    return Future.any([
      wanted.request().then((answers) => _worst(answers.values)),
      open.future.then((_) async {
        for (final permission in wanted) {
          if (!await permission.isGranted) return Permit.refused;
        }
        return Permit.granted;
      }),
    ]).whenComplete(() {
      if (_open == open) _open = null;
    });
  }

  @override
  Future<Permit> askBluetooth() async => _ask(await _bluetooth());

  @override
  Future<bool> hasNotifications() => handler.Permission.notification.isGranted;

  @override
  Future<Permit> askNotifications() => _ask(const [handler.Permission.notification]);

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

  @override
  Future<void> openLocationSettings() async {
    try {
      await _phone.invokeMethod<void>('openLocationSettings');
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
