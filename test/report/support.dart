import 'package:stafett/src/report/outside.dart';

/// The phone's share sheet and browser, for a test: it remembers what it was handed.
class FakeOutside implements Outside {
  PhoneFacts facts = const PhoneFacts(appVersion: '0.1.0 (1)', android: '14 (API 34)', model: 'Acme Phone 7');

  /// False: the phone has nothing to send a text with, or no browser.
  bool hasApp = true;

  /// Each text handed over, with its subject and the address it was to go to.
  final List<({String text, String subject, String email})> shared = [];
  final List<Uri> opened = [];

  @override
  Future<PhoneFacts> about() async => facts;

  @override
  Future<bool> share(String text, {required String subject, String email = ''}) async {
    shared.add((text: text, subject: subject, email: email));
    return hasApp;
  }

  @override
  Future<bool> open(Uri link) async {
    opened.add(link);
    return hasApp;
  }
}
