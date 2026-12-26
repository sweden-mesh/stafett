import 'dart:ui';

import 'package:flutter/services.dart';

import '../app/alarm_sender.dart';
import '../store/chat_store.dart';
import 'country.dart';
import 'country_map.dart';

/// Finds the country the phone is in at start ([chooseCountry]). The only file that asks Android
/// for it; the order of the answers is decided in `country.dart`, which the tests cover.
///
/// A phone on a mobile network says its country, and nothing more is asked. A phone without one
/// (no SIM, Wi-Fi only, flight mode) is asked once, ever, for coarse location; the last position
/// Android knows is looked up in the built-in map and then forgotten. It is never stored or sent.
class PhoneCountry {
  PhoneCountry(this.store);

  final ChatStore store;

  static const MethodChannel _phone = MethodChannel('stafett/phone');

  /// Set once the coarse-location question has been shown, so it is shown at most once.
  static const String askedKey = 'country.location.asked';

  Future<String?> find(Locale locale) async {
    final phone = await _call<Map<Object?, Object?>>('phoneCountry') ?? const {};
    final network = phone['network'] as String?;
    String? position;
    if (chooseCountry(network: network) == null) position = await _positionCountry();
    return chooseCountry(network: network, position: position, sim: phone['sim'] as String?, language: countryOf(locale));
  }

  Future<String?> _positionCountry() async {
    // Asked through the app's own code: the permission package would ask for the exact place too.
    var allowed = await _call<bool>('placeAllowed', {'exact': false}) ?? false;
    if (!allowed && await store.setting(askedKey) == null) {
      await store.putSetting(askedKey, '1');
      allowed = await _call<bool>('askPlace', {'exact': false}) ?? false;
    }
    if (!allowed) return null;
    final at = await lastPosition();
    if (at == null) return null;
    final map = CountryMap.parse(await rootBundle.loadString('assets/countries.json'));
    return map.countryAt(at.$1, at.$2);
  }

  /// The last position Android knows, (latitude, longitude), without asking for location: null
  /// unless it is allowed already, and when it was allowed for the alarm only. For the radio check's
  /// county and the map of a message's way; it is not kept or sent.
  Future<(double, double)?> lastPosition() async {
    if (await store.setting(Alarm.onlyAlarmKey) != null) return null;
    final at = await _call<List<Object?>>('lastPosition');
    if (at == null || at.length != 2) return null;
    return ((at[0] as num).toDouble(), (at[1] as num).toDouble());
  }

  static Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _phone.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
