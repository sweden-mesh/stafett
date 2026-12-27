import '../radio/contact.dart';

/// Words kept encrypted on this phone only: a repeater's admin password that its owner asked
/// Stafett to remember (NEWCOMER-APP-27, answer 6), and the keys of private groups (`GroupKeys`). Never in the app's database, so never in a
/// problem report, and never in a backup: the app allows none, and the phone's keystore keeps its
/// key to itself. The phone's own is `PhoneSecrets`; the tests have [MemorySecrets].
abstract interface class Secrets {
  Future<String?> read(String name);

  Future<void> write(String name, String value);

  /// True only when it is known to be gone.
  Future<bool> delete(String name);
}

/// The name a repeater's admin password is kept under: its whole public key.
String adminPasswordName(Contact repeater) =>
    'admin.${repeater.publicKey.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';

/// Kept in memory only, for a test and for a phone with no keystore.
class MemorySecrets implements Secrets {
  final Map<String, String> kept = {};

  @override
  Future<String?> read(String name) async => kept[name];

  @override
  Future<void> write(String name, String value) async => kept[name] = value;

  @override
  Future<bool> delete(String name) async {
    kept.remove(name);
    return true;
  }
}
