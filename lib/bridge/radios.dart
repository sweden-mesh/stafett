import 'gps_bridge.dart';
import 'sender.dart';

/// The radios this app may measure: the name each one shows over Bluetooth, and the name its readings
/// are stored under. A radio that is not here is refused, since its readings would count as another's.
class Radios {
  /// [said] is `Bluetooth name=stored name`, with `;` between two of them.
  factory Radios.parse(String said) {
    final names = <String, String>{};
    for (final pair in said.split(';')) {
      final cut = pair.lastIndexOf('=');
      final shown = cut < 0 ? '' : pair.substring(0, cut).trim();
      final device = pair.substring(cut + 1).trim();
      if (shown.isEmpty || device.isEmpty) throw ArgumentError('Each radio has to be written as Bluetooth name=stored name');
      if (names.containsKey(shown) || names.containsValue(device)) throw ArgumentError('A name is there twice');
      names[shown] = device;
    }
    return Radios._(names);
  }

  const Radios._(this._names);

  final Map<String, String> _names;

  Iterable<String> get devices => _names.values;

  /// The name to store under, null for a radio that is not on the list.
  String? deviceOf(String shown) => _names[shown.trim()];
}

/// Hands over what waits from the radios that are not measured now, so that nothing stays on the
/// phone until its radio is chosen again.
class Others {
  Others(this._senders);

  final Map<String, Sender> _senders;

  /// The radio that is measured: its own bridge hands over.
  String? measured;

  Iterable<Sender> get _others => [for (final MapEntry(:key, :value) in _senders.entries) if (key != measured) value];

  int get waiting => _others.fold(0, (sum, one) => sum + one.waiting);

  int get refused => _others.fold(0, (sum, one) => sum + one.refused);

  /// At the app's start: what was refused is sent once more, from every radio.
  Future<void> tryAgain() async {
    for (final one in _senders.values) {
      await tried(() async {
        await one.shelf.tryAgain();
        return one.count();
      });
    }
  }

  /// One that fails is not in the way of the next.
  Future<void> send() async {
    for (final one in _others) {
      await tried(() async {
        await one.count();
        return one.send();
      });
    }
  }
}
