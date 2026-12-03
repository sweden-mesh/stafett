import 'package:flutter/services.dart';

import '../outside.dart';

/// The phone's share sheet and browser, through the app's own few lines of Android code
/// (`MainActivity.kt`). Thin on purpose: what is shared and which link is opened is decided by the
/// callers, which are tested with a fake. On a phone that is not Android every call does nothing.
class PhoneOutside implements Outside {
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
  Future<PhoneFacts> about() async {
    final said = await _ask<Map<Object?, Object?>>('about');
    String of(String key) => said?[key] is String ? said![key]! as String : '';
    return PhoneFacts(appVersion: of('app'), android: of('android'), model: of('model'));
  }

  @override
  Future<bool> share(String text, {required String subject, String email = ''}) async =>
      await _ask<bool>('share', {'text': text, 'subject': subject, 'email': email}) ?? false;

  @override
  Future<bool> open(Uri link) async => await _ask<bool>('openLink', {'link': '$link'}) ?? false;
}
