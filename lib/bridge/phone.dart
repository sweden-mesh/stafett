import 'package:flutter/services.dart';

/// The phone's own clock and place, at one moment.
class Look {
  const Look(this.elapsed, [this.fix]);

  /// Milliseconds since the phone started, sleep counted. Nobody can set it.
  final int elapsed;

  /// The newest fix, in the words of the server's format: `t`, `lat`, `lon`, `acc`, `alt_sea`, `alt_acc`,
  /// `kmh`, `course`. What the phone doesn't say is not there.
  final Map<String, double>? fix;
}

abstract class Phone {
  /// Keeps the app awake with the screen off, and starts the phone's GPS.
  Future<void> start();
  Future<void> stop();
  Future<Look> look();
}

/// Android's side: BridgeService.kt, which only the bridge's build has.
class AndroidPhone implements Phone {
  const AndroidPhone();

  static const MethodChannel _channel = MethodChannel('stafett/bridge');

  @override
  Future<void> start() => _channel.invokeMethod('start');

  @override
  Future<void> stop() => _channel.invokeMethod('stop');

  @override
  Future<Look> look() async {
    final said = (await _channel.invokeMapMethod<String, Object?>('look'))!;
    final fix = said['fix'] as Map?;
    return Look(said['elapsed'] as int, fix?.map((name, value) => MapEntry(name as String, (value as num).toDouble())));
  }
}
