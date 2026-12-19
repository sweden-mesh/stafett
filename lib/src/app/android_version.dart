import 'package:flutter/services.dart';

/// Android's API level, asked of the phone once. Null where the phone does not say: no Android, or
/// no answer. A test puts its own in place of [androidVersion] and puts [askPhone] back after.
Future<int?> Function() androidVersion = askPhone;

Future<int?>? _asked;

/// What [androidVersion] is unless a test changed it: the phone's answer on the app's own channel.
Future<int?> askPhone() => _asked ??= () async {
  try {
    return await const MethodChannel('stafett/phone').invokeMethod<int>('androidVersion');
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}();

/// The first Android version (13) that shows its own note when something is copied.
const int firstOwnCopyNote = 33;

/// Whether Stafett says "Copied." itself after a copy: only where the phone says nothing, on Android
/// older than 13. A phone that does not say its version is taken for a new one.
bool appSaysCopied(int? version) => version != null && version < firstOwnCopyNote;
