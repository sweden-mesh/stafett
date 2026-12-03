/// What the phone says about itself and the app. Empty is "not known".
class PhoneFacts {
  const PhoneFacts({this.appVersion = '', this.android = '', this.model = ''});

  final String appVersion;
  final String android;
  final String model;
}

/// The three things the app asks of the phone that lead out of the app. The app itself sends
/// nothing anywhere: it hands a text or a link to the phone, and the person goes on from there.
/// The phone's own is `PhoneOutside`; the tests have a fake.
abstract interface class Outside {
  Future<PhoneFacts> about();

  /// Hands [text] to the phone's share sheet, where the person picks the app to send it with.
  /// With an [email], to a mail app with that address filled in, when the phone has one. False
  /// when the phone has nothing to send it with.
  Future<bool> share(String text, {required String subject, String email = ''});

  /// Opens [link] in the phone's browser. False when the phone has none.
  Future<bool> open(Uri link);
}
