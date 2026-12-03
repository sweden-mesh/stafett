import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart' as handler;
import 'package:stafett/src/firstrun/handler_permissions.dart';
import 'package:stafett/src/firstrun/phone_permissions.dart';

const phoneChannel = MethodChannel('stafett/phone');
const packageChannel = MethodChannel('flutter.baseflow.com/permissions/methods');

final int location = handler.Permission.locationWhenInUse.value;
final int scan = handler.Permission.bluetoothScan.value;
final int connect = handler.Permission.bluetoothConnect.value;

/// A phone with Android [version], on which the permission package is answered with [status] for
/// everything. Returns what the package was asked: `check <permission>` and `request <permissions>`.
List<String> phone(int? version, {handler.PermissionStatus status = handler.PermissionStatus.granted}) {
  final asked = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(phoneChannel, (call) async {
    if (call.method == 'androidVersion' && version != null) return version;
    throw MissingPluginException();
  });
  messenger.setMockMethodCallHandler(packageChannel, (call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        asked.add('check ${call.arguments}');
        return status.index;
      case 'requestPermissions':
        final permissions = (call.arguments as List).cast<int>();
        asked.add('request $permissions');
        return {for (final permission in permissions) permission: status.index};
    }
    return null;
  });
  return asked;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android 11 (API 30) and older: the search asks for location, and for nothing else', () async {
    for (final version in [24, 30]) {
      final asked = phone(version);
      final permissions = HandlerPermissions();
      expect(await permissions.scanNeedsLocation(), isTrue, reason: 'API $version');
      expect(await permissions.hasBluetooth(), isTrue);
      expect(await permissions.askBluetooth(), Permit.granted);
      expect(asked, ['check $location', 'request [$location]'], reason: 'API $version');
    }
  });

  test('Android 12 (API 31) and newer: location is never asked for, nor looked at', () async {
    for (final version in [31, 36]) {
      final asked = phone(version);
      final permissions = HandlerPermissions();
      expect(await permissions.scanNeedsLocation(), isFalse, reason: 'API $version');
      expect(await permissions.hasBluetooth(), isTrue);
      expect(await permissions.askBluetooth(), Permit.granted);
      expect(asked, ['check $scan', 'check $connect', 'request [$scan, $connect]'], reason: 'API $version');
    }
  });

  test('a phone that does not say its version is taken for a new one', () async {
    final asked = phone(null);
    final permissions = HandlerPermissions();
    expect(await permissions.scanNeedsLocation(), isFalse);
    await permissions.askBluetooth();
    expect(asked, ['request [$scan, $connect]']);
  });

  test('location refused on Android 11: refused, and refused for good', () async {
    phone(30, status: handler.PermissionStatus.denied);
    final permissions = HandlerPermissions();
    expect(await permissions.hasBluetooth(), isFalse);
    expect(await permissions.askBluetooth(), Permit.refused);
    phone(30, status: handler.PermissionStatus.permanentlyDenied);
    expect(await HandlerPermissions().askBluetooth(), Permit.refusedForGood);
  });
}
