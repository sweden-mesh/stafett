import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' as handler;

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
    try {
      var status = await handler.Permission.location.status;
      if (!status.isGranted && await store.setting(askedKey) == null) {
        await store.putSetting(askedKey, '1');
        status = await handler.Permission.location.request();
      }
      if (!status.isGranted) return null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
    final at = await _call<List<Object?>>('lastPosition');
    if (at == null || at.length != 2) return null;
    final map = CountryMap.parse(await rootBundle.loadString('assets/countries.json'));
    return map.countryAt((at[0] as num).toDouble(), (at[1] as num).toDouble());
  }

  /// The last position Android knows, (latitude, longitude), without asking for location: null
  /// unless it is allowed already. For the radio check's county; it is not kept or sent.
  static Future<(double, double)?> lastPosition() async {
    final at = await _call<List<Object?>>('lastPosition');
    if (at == null || at.length != 2) return null;
    return ((at[0] as num).toDouble(), (at[1] as num).toDouble());
  }

  static Future<T?> _call<T>(String method) async {
    try {
      return await _phone.invokeMethod<T>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
