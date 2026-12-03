import '../store/chat_store.dart';

enum RadioKind { bluetooth, usb }

/// The radio the owner chose, kept among the settings so that the next start opens it without the
/// list. [id] is what the phone calls it: a Bluetooth address, or a USB port. [name] is what the
/// list showed.
class KeptRadio {
  const KeptRadio(this.kind, this.id, {this.name = ''});

  static const String settingKey = 'radio.chosen';

  final RadioKind kind;
  final String id;
  final String name;

  /// The kind, the id and the name, one per line. A name may hold any other letter.
  String get written => '${kind == RadioKind.bluetooth ? 'ble' : 'usb'}\n$id\n${name.replaceAll('\n', ' ')}';

  /// Null for nothing saved, and for anything that is not what [written] gives.
  static KeptRadio? read(String? written) {
    if (written == null) return null;
    final lines = written.split('\n');
    if (lines.length != 3 || lines[1].isEmpty) return null;
    final kind = switch (lines[0]) {
      'ble' => RadioKind.bluetooth,
      'usb' => RadioKind.usb,
      _ => null,
    };
    return kind == null ? null : KeptRadio(kind, lines[1], name: lines[2]);
  }

  @override
  bool operator ==(Object other) => other is KeptRadio && other.kind == kind && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(kind, id, name);

  @override
  String toString() => 'KeptRadio(${kind.name}, $id, $name)';
}

String _hex(List<int> key) => key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// What the first run remembers, among the store's settings.
extension FirstRunSettings on ChatStore {
  Future<KeptRadio?> loadKeptRadio() async => KeptRadio.read(await setting(KeptRadio.settingKey));

  Future<void> saveKeptRadio(KeptRadio? radio) => putSetting(KeptRadio.settingKey, radio?.written);

  /// The name the chosen radio gave for itself when it last answered: the person's name. [KeptRadio]
  /// holds what the list of radios showed, which is the radio's Bluetooth name and not this one.
  Future<String?> loadOwnName() => setting('radio.own-name');

  /// Null forgets it.
  Future<void> saveOwnName(String? name) => putSetting('radio.own-name', name);

  /// The setup advert of the radio with this public key went out.
  Future<bool> advertSent(List<int> publicKey) async => await setting('advert.sent.${_hex(publicKey)}') != null;

  Future<void> markAdvertSent(List<int> publicKey) => putSetting('advert.sent.${_hex(publicKey)}', '1');

  /// The owner of the radio with this public key was asked for a name.
  Future<bool> nameAsked(List<int> publicKey) async => await setting('name.asked.${_hex(publicKey)}') != null;

  Future<void> markNameAsked(List<int> publicKey) => putSetting('name.asked.${_hex(publicKey)}', '1');

  /// The three steps were shown.
  Future<bool> stepsShown() async => await setting('firstrun.steps') != null;

  Future<void> markStepsShown() => putSetting('firstrun.steps', '1');

  /// The sentence about notifications was shown.
  Future<bool> notificationsAsked() async => await setting('firstrun.notifications') != null;

  Future<void> markNotificationsAsked() => putSetting('firstrun.notifications', '1');
}
