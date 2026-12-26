import 'dart:async';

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
List<String> phone(
  int? version, {
  handler.PermissionStatus status = handler.PermissionStatus.granted,
  handler.ServiceStatus? location = handler.ServiceStatus.enabled,
}) {
  final asked = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(phoneChannel, (call) async {
    if (call.method == 'androidVersion' && version != null) return version;
    if (call.method == 'openLocationSettings') {
      asked.add('open location settings');
      return null;
    }
    throw MissingPluginException();
  });
  messenger.setMockMethodCallHandler(packageChannel, (call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        asked.add('check ${call.arguments}');
        return status.index;
      case 'checkServiceStatus':
        asked.add('service ${call.arguments}');
        if (location == null) throw PlatformException(code: 'no');
        return location.index;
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

  test('a question that goes away without an answer is a no that can be asked again, or what the phone has given', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const questions = MethodChannel('stafett/permissions');
    Future<void> interrupt() => messenger.handlePlatformMessage(
      questions.name,
      questions.codec.encodeMethodCall(const MethodCall('interrupted')),
      (_) {},
    );
    for (final (status, answer) in [
      (handler.PermissionStatus.denied, Permit.refused),
      (handler.PermissionStatus.granted, Permit.granted),
    ]) {
      phone(36, status: status);
      final permissions = HandlerPermissions();
      for (final ask in [permissions.askBluetooth, permissions.askNotifications]) {
        messenger.setMockMethodCallHandler(packageChannel, (call) {
          // As the package does then: it never answers the request.
          return call.method == 'requestPermissions' ? Completer<Object?>().future : Future.value(status.index);
        });
        final asked = ask();
        await pumpEventQueue();
        await interrupt();
        expect(await asked.timeout(const Duration(seconds: 5)), answer);
        await interrupt(); // nor does it when nothing is asked: the next question waits for its own answer
        var answered = false;
        final next = ask()..then((_) => answered = true);
        await pumpEventQueue();
        expect(answered, isFalse);
        await interrupt();
        expect(await next, answer);
      }
    }
  });

  test('a question that went away before the app was ready to hear it does not end the next one', () async {
    // The real way in, with Flutter's own store of messages that nobody hears, unlike the tests' messenger.
    final store = ServicesBinding.instance.channelBuffers;
    const name = 'stafett/permissions';
    phone(36);
    store.clearListener(name); // of the tests before
    store.push(name, const StandardMethodCodec().encodeMethodCall(const MethodCall('interrupted')), (_) {});
    final permissions = HandlerPermissions();
    await pumpEventQueue();
    final package = Completer<Object?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      packageChannel,
      (call) => call.method == 'requestPermissions' ? package.future : Future.value(handler.PermissionStatus.denied.index),
    );
    final asked = permissions.askNotifications();
    await pumpEventQueue();
    package.complete({handler.Permission.notification.value: handler.PermissionStatus.granted.index});
    expect(await asked, Permit.granted);
  });

  test('location refused on Android 11: refused, and refused for good', () async {
    phone(30, status: handler.PermissionStatus.denied);
    final permissions = HandlerPermissions();
    expect(await permissions.hasBluetooth(), isFalse);
    expect(await permissions.askBluetooth(), Permit.refused);
    phone(30, status: handler.PermissionStatus.permanentlyDenied);
    expect(await HandlerPermissions().askBluetooth(), Permit.refusedForGood);
  });

  test('Android 11 and older: the phone\'s location switch is read, and an unknown answer counts as on', () async {
    for (final (status, on) in [
      (handler.ServiceStatus.enabled, true),
      (handler.ServiceStatus.disabled, false),
      (handler.ServiceStatus.notApplicable, true),
      (null, true),
    ]) {
      final asked = phone(30, location: status);
      expect(await HandlerPermissions().locationIsOn(), on, reason: '$status');
      expect(asked, ['service $location'], reason: '$status');
    }
  });

  test('Android 12 and newer: the location switch is not looked at', () async {
    final asked = phone(31, location: handler.ServiceStatus.disabled);
    expect(await HandlerPermissions().locationIsOn(), isTrue);
    expect(asked, isEmpty);
  });

  test('the location settings are opened by the phone\'s own channel', () async {
    final asked = phone(30);
    await HandlerPermissions().openLocationSettings();
    expect(asked, ['open location settings']);
  });
}
