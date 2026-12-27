import 'dart:async';

import '../app/problem_report.dart';
import '../radio/device_info.dart';
import '../store/chat_store.dart';
import 'outside.dart';

/// The reports of the app: the one kept when something went wrong, and the one a person sends by
/// hand. Nothing here sends anything: a report leaves the phone only when the person has read it
/// and picked an app to send it with.
///
/// The rules:
/// - [keep] writes the report of an error nobody caught among the store's settings, as the text
///   the person will read. One is kept: a later error takes the place of an earlier one;
/// - [waiting] is the report that was there when the app started, and stays the same for this
///   run: an error of this run is offered at the next start;
/// - [clearWaiting] takes it away, from the store too, unless this run has kept one of its own
///   meanwhile;
/// - a report that cannot be written is dropped without a word: the keeping must never be the
///   next thing that goes wrong.
class Reports {
  Reports._(this.store, this.outside, this._radio, this._others, this.email, this._now);

  /// [radio] gives what the radio in use said about itself, or null, and [others] the same for each of the
  /// owner's other radios. [email] is where a report
  /// goes when the build names an address; empty, the person picks where.
  static Future<Reports> start(
    ChatStore store,
    Outside outside, {
    required DeviceInfo? Function() radio,
    List<DeviceInfo?> Function() others = _none,
    String email = '',
    DateTime Function() now = DateTime.now,
  }) async {
    final reports = Reports._(store, outside, radio, others, email, now);
    reports._waiting = await store.setting(settingKey);
    reports._phone = await outside.about();
    return reports;
  }

  /// Where the kept report is, among the settings.
  static const String settingKey = 'report.waiting';

  final ChatStore store;
  final Outside outside;
  final String email;
  final DeviceInfo? Function() _radio;
  final List<DeviceInfo?> Function() _others;
  final DateTime Function() _now;
  PhoneFacts _phone = const PhoneFacts();
  DeviceInfo? _lastRadio;
  String? _waiting;
  String? _toWrite;
  bool _writing = false;
  bool _keptHere = false;
  Future<void> _written = Future<void>.value();

  /// The report an earlier run kept. Null when there is none, and after [clearWaiting].
  String? get waiting => _waiting;

  /// Ends when what [keep] took so far is in the store.
  Future<void> get settled => _written;

  /// The radio is asked each time, and what it last said is remembered for when it is away.
  ReportFacts get facts {
    final radio = _lastRadio = _radio() ?? _lastRadio;
    return ReportFacts(
      appVersion: _phone.appVersion,
      android: _phone.android,
      phoneModel: _phone.model,
      radioModel: radio?.model ?? '',
      radioFirmware: radio == null ? '' : _firmware(radio),
      otherRadios: [for (final other in _others()) other == null ? '' : '${other.model}, ${_firmware(other)}'],
    );
  }

  static List<DeviceInfo?> _none() => const [];

  static String _firmware(DeviceInfo radio) => '${radio.version} (${radio.buildDate})';

  /// The report a person sends by hand, with the two lines they wrote.
  String written({String did = '', String happened = ''}) => reportText(facts, at: _now(), did: did, happened: happened);

  /// Keeps the report of [error] for the next start. [where] is the part of Flutter that caught it.
  void keep(Object error, StackTrace? stack, {String where = ''}) {
    try {
      _toWrite = reportText(facts, at: _now(), error: error, stack: stack, where: where);
    } on Object {
      return;
    }
    _keptHere = true;
    if (_writing) return;
    _writing = true;
    _written = _write();
  }

  Future<void> _write() async {
    try {
      while (_toWrite != null) {
        final text = _toWrite;
        _toWrite = null;
        await store.putSetting(settingKey, text);
      }
    } on Object {
      _toWrite = null;
    } finally {
      _writing = false;
    }
  }

  Future<void> clearWaiting() async {
    _waiting = null;
    if (_keptHere) return;
    try {
      await store.putSetting(settingKey, null);
    } on Object {
      // It is offered once more at the next start.
    }
  }

  /// Hands [text] to the phone, for the person to send. False when the phone has nothing to send it with.
  Future<bool> send(String text) => outside.share(text, subject: reportSubject, email: email);
}
