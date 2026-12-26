import 'package:flutter/services.dart';

import '../app/alarm_sender.dart';

/// The phone's exact place, for the alarm: Android's answers through `PhonePlace.kt`. No answer
/// counts as no place, so an alarm is never held up or stopped by it.
class PhonePlaceNow implements PlaceNow {
  const PhonePlaceNow();

  static const MethodChannel _phone = MethodChannel('stafett/phone');

  @override
  Future<bool> allowed() async => await call<bool>('placeAllowed', {'exact': true}) ?? false;

  @override
  Future<bool> ask() async => await call<bool>('askPlace', {'exact': true}) ?? false;

  @override
  Future<((double, double), Duration)?> find(Duration limit) async {
    final at = await call<List<Object?>>('placeNow', {'limit': limit.inMilliseconds});
    if (at == null || at.length != 3) return null;
    return (((at[0] as num).toDouble(), (at[1] as num).toDouble()), Duration(milliseconds: (at[2] as num).toInt()));
  }

  @override
  Future<void> stop() => call<void>('placeStop');

  static Future<T?> call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _phone.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
