import 'dart:async';

import '../radio/lou_radio.dart';
import '../radio/radio_exception.dart';
import '../radio/radio_session.dart';

/// The power saving of a lou radio as its `power` line says it:
/// `profile=recommended cpu=1 ble.sleep=1 light=1 idle=0 gps=0 lna.off=0 rx=off`.
/// A radio lists only the switches its chip has, in the radio's own order.
class LouPower {
  const LouPower({required this.profile, required this.switches, required this.rx});

  /// `off`, `recommended`, `extreme`, or `custom` when the switches match none of them.
  final String profile;

  /// Every on/off switch the radio has, by its name on the radio.
  final Map<String, bool> switches;

  /// The LoRa radio's sleep between listening windows: `off`, `on` or `deep`.
  final String rx;

  static const profiles = ['off', 'recommended', 'extreme'];
  static const rxLevels = ['off', 'on', 'deep'];

  /// Null for anything that is not a power line.
  static LouPower? tryParse(String line) {
    String? profile;
    String rx = 'off';
    final switches = <String, bool>{};
    for (final word in line.trim().split(' ')) {
      final at = word.indexOf('=');
      if (at <= 0) return null;
      final key = word.substring(0, at), value = word.substring(at + 1);
      if (key == 'profile') {
        profile = value;
      } else if (key == 'rx') {
        if (!rxLevels.contains(value)) return null;
        rx = value;
      } else if (value == '0' || value == '1') {
        switches[key] = value == '1';
      } else {
        return null;
      }
    }
    return profile == null ? null : LouPower(profile: profile, switches: switches, rx: rx);
  }

  @override
  String toString() => 'LouPower($profile, $switches, rx $rx)';
}

/// The quiet times of a lou radio's own buzzer: `app=on hours=22:00-07:00`.
class LouQuiet {
  const LouQuiet({required this.whileApp, this.from, this.to});

  /// Silent while an app is connected.
  final bool whileApp;

  /// The quiet hours as the radio writes them, `22:00` and `07:00`; both null when off.
  final String? from;
  final String? to;

  static final _hours = RegExp(r'^([0-2]\d:[0-5]\d)-([0-2]\d:[0-5]\d)$');

  static LouQuiet? tryParse(String value) {
    final words = {for (final w in value.trim().split(' ')) if (w.contains('=')) w.substring(0, w.indexOf('=')): w.substring(w.indexOf('=') + 1)};
    final app = words['app'], hours = words['hours'];
    if ((app != 'on' && app != 'off') || hours == null) return null;
    if (hours == 'off') return LouQuiet(whileApp: app == 'on');
    final match = _hours.firstMatch(hours);
    return match == null ? null : LouQuiet(whileApp: app == 'on', from: match.group(1), to: match.group(2));
  }

  @override
  String toString() => 'LouQuiet(app $whileApp, $from-$to)';
}

/// One sender a lou radio throws the chat messages of away.
class LouBlocked {
  const LouBlocked({required this.index, required this.isKey, required this.value});

  /// The number the radio knows it by now; it changes when an earlier one is removed.
  final int index;

  /// True for a contact's key (hex), false for a name written in front of group messages.
  final bool isKey;
  final String value;

  /// From the radio's `0 key 0a1b2c3d4e5f` or `1 name Somebody`.
  static LouBlocked? tryParse(String entry) {
    final match = RegExp(r'^(\d+) (key|name) (.+)$', dotAll: true).firstMatch(entry);
    if (match == null) return null;
    return LouBlocked(index: int.parse(match.group(1)!), isKey: match.group(2) == 'key', value: match.group(3)!);
  }

  @override
  bool operator ==(Object other) => other is LouBlocked && other.index == index && other.isKey == isKey && other.value == value;

  @override
  int get hashCode => Object.hash(index, isKey, value);

  @override
  String toString() => 'LouBlocked($index, ${isKey ? 'key' : 'name'} $value)';
}

/// What went wrong with one setting: the radio's own words when it refused (`Error, ...`), or
/// that it did not answer.
class LouRefused implements Exception {
  const LouRefused(this.line, this.answer);

  /// The console line that was sent.
  final String line;

  /// The radio's answer, or null when there was none.
  final String? answer;

  @override
  String toString() => 'LouRefused($line: ${answer ?? 'no answer'})';
}

/// The settings a lou radio adds, read from the radio and changed on it.
///
/// Every value here is what the radio last SAID, never what was asked for: after a change the
/// radio answers the new state, and that answer is what is kept. Only the parts the radio's
/// `has` words name are read ([LouStatus.has]); the others stay null and their controls are not
/// shown. A change the radio refuses throws [LouRefused] and leaves the value as it was.
class LouSettings {
  LouSettings(this.session, this.status);

  final RadioSession session;

  /// The radio's own line, from the start of the session.
  LouStatus status;

  final StreamController<void> _changed = StreamController<void>.broadcast();

  /// Fires after every value that changed.
  Stream<void> get changed => _changed.stream;

  LouPower? power;

  /// The voltage under which the radio powers itself off, in millivolts; 0 when that is off.
  int? lowBattery;

  /// What the battery had when the settings were read, and the voltage from which the radio
  /// counts it as low, both in millivolts; null when the radio said neither (the power-off is off).
  int? batteryNow;
  int? batteryWarnFrom;

  /// True when the battery was under the radio's own warning voltage at the last read. A radio
  /// with no battery fitted reads 0 and is not warned about.
  bool get batteryLow => batteryNow != null && batteryWarnFrom != null && batteryNow! > 0 && batteryNow! < batteryWarnFrom!;

  /// Metres the shared position is rounded to; 0 for exact.
  int? rounding;
  static const roundings = [0, 100, 500, 1000];

  LouQuiet? quiet;

  /// Quick start-up (`boot.quick`): the radio answers sooner after a start. Takes effect at the
  /// radio's next start. Null when the radio has no such setting or did not answer.
  bool? quickStart;

  /// The blocked senders, and how many the radio has room for.
  List<LouBlocked>? blocked;
  int blockedRoom = 8;

  bool has(String word) => status.has.contains(word);

  /// True when this radio can block senders and the list was read.
  bool get canBlock => has('block') && blocked != null;

  /// The entry that blocks group messages written under exactly [name], or null.
  LouBlocked? blockOfName(String name) {
    for (final entry in blocked ?? const <LouBlocked>[]) {
      if (!entry.isKey && entry.value == name) return entry;
    }
    return null;
  }

  /// The entry that blocks the private messages of the person with [publicKey] (all of it, or the
  /// six bytes a message from somebody unknown carries), or null. An entry is the first bytes of
  /// a key, so it blocks every key that starts with them.
  LouBlocked? blockOfKey(List<int> publicKey) {
    final hex = keyHex(publicKey);
    for (final entry in blocked ?? const <LouBlocked>[]) {
      if (entry.isKey && hex.startsWith(entry.value.toLowerCase())) return entry;
    }
    return null;
  }

  static String keyHex(List<int> key) => key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  bool get blockedFull => (blocked?.length ?? 0) >= blockedRoom;

  /// Reads every part the radio has. A part the radio does not answer for stays as it was.
  Future<void> read() async {
    if (has('power')) await _quietly(_readPower);
    if (has('lowbatt')) await _quietly(_readLowBattery);
    if (has('privacy')) await _quietly(() async => rounding = _metres(await _ask('get pos.round')));
    if (has('quiet')) await _quietly(() async => quiet = LouQuiet.tryParse(await _ask('get quiet')) ?? quiet);
    if (has('block')) await _quietly(_readBlocked);
    if (has('bootquick')) await _quietly(() async => quickStart = _onOff(await _ask('get boot.quick')) ?? quickStart);
    await _quietly(_readStatus);
    _tell();
  }

  /// The battery again, for a warning that comes when it gets low rather than at the next start.
  /// Asks nothing of a radio without the power-off; a radio that does not answer changes nothing.
  Future<void> readBattery() async {
    if (!has('lowbatt')) return;
    await _quietly(_readLowBattery);
    _tell();
  }

  /// `off`, `recommended` or `extreme`.
  Future<void> setProfile(String profile) => _power('power $profile');

  /// One switch by its name on the radio (`cpu`, `ble.sleep`, `idle`, ...).
  Future<void> setSwitch(String name, bool on) => _power('set power.$name ${on ? 'on' : 'off'}');

  /// `off`, `on` or `deep`.
  Future<void> setRx(String level) => _power('set power.rx $level');

  /// [millivolts] 0 switches the power-off off.
  Future<void> setLowBattery(int millivolts) async {
    lowBattery = _millivolts(await _ask('set lowbatt ${millivolts == 0 ? 'off' : millivolts}'));
    _tell();
  }

  /// 0, 100, 500 or 1000 metres.
  Future<void> setRounding(int metres) async {
    rounding = _metres(await _ask('set pos.round ${metres == 0 ? 'off' : metres}'));
    _tell();
  }

  Future<void> setQuickStart(bool on) async {
    quickStart = _onOff(await _ask('set boot.quick ${on ? 'on' : 'off'}')) ?? quickStart;
    _tell();
  }

  Future<void> setQuietWhileApp(bool on) async {
    await _ask('set quiet.app ${on ? 'on' : 'off'}');
    await _readQuiet();
  }

  /// [from] and [to] as `HH:MM`; both null switches the quiet hours off. The radio counts the
  /// hours by its own clock and time zone, so with hours it is told the phone's [zone] first.
  Future<void> setQuietHours(String? from, String? to, {Duration? zone}) async {
    final off = from == null || to == null;
    if (!off && zone != null) await _setZone(zone);
    await _ask('set quiet.hours ${off ? 'off' : '$from-$to'}');
    await _readQuiet();
  }

  /// Tells the radio the phone's time zone when it has quiet hours: they are local hours, and the
  /// zone changes with summer time and with travel. Does nothing without quiet hours.
  Future<void> keepZone(Duration zone) async {
    if (quiet?.from == null) return;
    await _setZone(zone);
  }

  /// `1`, `-3.5`, `5.75`: hours east of UTC, as the radio's `set tz.offset` takes them.
  static String zoneHours(Duration zone) {
    final hours = zone.inMinutes / 60;
    return hours == hours.roundToDouble() ? hours.round().toString() : hours.toString();
  }

  Future<void> _setZone(Duration zone) async {
    final line = 'set tz.offset ${zoneHours(zone)}';
    final answer = await _console(line);
    if (answer != 'OK') throw LouRefused(line, answer);
  }

  /// Blocks the private messages of the contact whose key starts with [hex] (12 to 64 digits).
  Future<void> blockKey(String hex) => _block('block key $hex');

  /// Blocks group messages written under exactly [name].
  Future<void> blockName(String name) => _block('block name $name');

  Future<void> unblock(LouBlocked entry) => _block('block del ${entry.index}');

  /// Sends the alarm on #sos, with the phone's position when there is one. Gives the text that
  /// went out. This transmits: it is only ever called from the hold-to-send control.
  Future<String> sendSos({double? latitude, double? longitude}) async {
    final where = latitude == null || longitude == null ? '' : ' ${latitude.toStringAsFixed(5)},${longitude.toStringAsFixed(5)}';
    final sent = await _transmit('sos$where', '!SOS');
    // Without the place it was given, it is the late answer to an alarm before this one.
    if (where.isNotEmpty && sent.startsWith('!SOS no GPS')) throw LouRefused('sos$where', null);
    return sent;
  }

  /// Sends the all-clear on #sos. This transmits.
  Future<String> sendAllClear() => _transmit('sos clear', '!ALLCLEAR');

  Future<void> dispose() => _changed.close();

  /// The radio's three ways to refuse an alarm or an all-clear. Every other `Error, ...` is about
  /// another command.
  static final RegExp _notSent = RegExp(r'^Error, (sent less than a minute ago|not sent|use: sos)');

  /// The radio answers with the text it sent, or with why it did not, or that it has no such
  /// command. Anything else is the late answer to another one: it says nothing about this one,
  /// so this one has no answer.
  Future<String> _transmit(String line, String mark) async {
    final answer = await _console(line);
    if (_notSent.hasMatch(answer) || answer == 'Unknown command') throw LouRefused(line, answer);
    final value = consoleValue(answer) ?? '';
    if (!value.startsWith('sent: $mark')) throw LouRefused(line, null);
    return value.substring(6);
  }

  Future<void> _power(String line) async {
    final answer = await _console(line);
    final read = LouPower.tryParse(answer);
    if (read == null) throw LouRefused(line, answer);
    power = read;
    await _quietly(_readStatus);
    _tell();
  }

  /// `3300 mV (battery 3900 mV, warn from 3500 mV)`: the power-off voltage, and with it what
  /// the battery has now and from where the radio counts it as low. `off` says neither.
  Future<void> _readLowBattery() async {
    final value = await _ask('get lowbatt');
    lowBattery = _millivolts(value);
    final now = RegExp(r'battery (\d+) mV, warn from (\d+) mV').firstMatch(value);
    batteryNow = now == null ? null : int.parse(now.group(1)!);
    batteryWarnFrom = now == null ? null : int.parse(now.group(2)!);
  }

  Future<void> _readPower() async {
    power = LouPower.tryParse(await _console('power')) ?? power;
  }

  Future<void> _readQuiet() async {
    quiet = LouQuiet.tryParse(await _ask('get quiet')) ?? quiet;
    _tell();
  }

  Future<void> _block(String line) async {
    await _ask(line);
    await _readBlocked();
    _tell();
  }

  /// `2 of 8; ...` gives the count; each entry is then asked for whole, because the list's own
  /// line cuts off what does not fit and a name may hold any character.
  Future<void> _readBlocked() async {
    final head = RegExp(r'^(\d+) of (\d+)').firstMatch(await _ask('block'));
    if (head == null) return;
    final count = int.parse(head.group(1)!);
    final entries = <LouBlocked>[];
    for (var n = 0; n < count; n++) {
      final entry = LouBlocked.tryParse(await _ask('block show $n'));
      if (entry != null) entries.add(entry);
    }
    blockedRoom = int.parse(head.group(2)!);
    blocked = entries;
  }

  /// The radio's line again: what is held back changes with a setting.
  Future<void> _readStatus() async {
    status = LouStatus.tryParse(await _console('lou')) ?? status;
  }

  /// `off` -> 0, `3300 mV (...)` -> 3300.
  static int _millivolts(String value) => value == 'off' ? 0 : _number(value, ' mV');
  static int _metres(String value) => value == 'off' ? 0 : _number(value, ' m');
  /// `on` or `off` (anything after a comma is words for a person); null for anything else.
  static bool? _onOff(String value) => switch (value.split(',').first.trim()) { 'on' => true, 'off' => false, _ => null };

  static int _number(String value, String unit) {
    final match = RegExp('^(\\d+)${RegExp.escape(unit)}(\$| )').firstMatch(value);
    if (match == null) throw LouRefused('', value);
    return int.parse(match.group(1)!);
  }

  /// The value of a `get` or `set`: what follows the console's `> `.
  Future<String> _ask(String line) async {
    final answer = await _console(line);
    final value = consoleValue(answer);
    if (value == null) throw LouRefused(line, answer);
    return value;
  }

  Future<String> _console(String line) async {
    try {
      return await runConsole(session, line);
    } on RadioException {
      throw LouRefused(line, null);
    }
  }

  static Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } on LouRefused {
      // One part that cannot be read does not hide the others.
    }
  }

  void _tell() {
    if (!_changed.isClosed) _changed.add(null);
  }
}
