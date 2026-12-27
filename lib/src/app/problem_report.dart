import '../radio/radio_exception.dart';

/// What a report says about the app, the phone and the radio. Nothing here is about the person:
/// no name, no message, no key or address, no position. Empty is "not known".
class ReportFacts {
  const ReportFacts({
    this.appVersion = '',
    this.android = '',
    this.phoneModel = '',
    this.radioModel = '',
    this.radioFirmware = '',
    this.otherRadios = const [],
  });

  /// The app's version and build number, as "0.1.0 (1)".
  final String appVersion;

  /// The Android version, as "14 (API 34)".
  final String android;

  /// The phone's maker and model, as "Google Pixel 7". Not the name its owner gave it.
  final String phoneModel;

  /// The radio's board, as it says it itself.
  final String radioModel;

  /// The radio's firmware version, as it says it itself.
  final String radioFirmware;

  /// The board and firmware of each of the owner's other radios. An empty one has not said.
  final List<String> otherRadios;
}

/// The first line of every report, and the subject of the mail it may become.
const String reportSubject = 'Stafett problem report';

/// The most lines of a stack a report holds.
const int reportStackLines = 60;

const String _notKnown = 'not known';

/// A line of a stack that names a place in the code, a gap between two of them, or the head of a
/// stack that is to be read with the build's symbols. Nothing else of a stack is kept.
final RegExp _stackLine = RegExp(
  r'^(#\d+\s|<asynchronous suspension>$|\*\*\* |pid: |build_id: |os: |isolate_dso_base: |vm_dso_base: |isolate_instructions: |vm_instructions: )',
);

/// What went wrong, without the error's own sentence: that sentence can hold what the person typed
/// or was sent. It is the error's kind and no more. A [RadioException] is the one that is also
/// written out, as it holds only the numbers of a command, a length or an error code.
String errorKind(Object error) => error is RadioException ? '$error' : '${error.runtimeType}';

/// The lines of [stack] that are places in the code, [reportStackLines] at most.
List<String> stackLines(StackTrace? stack) => [
  for (final line in '${stack ?? ''}'.split('\n'))
    if (_stackLine.hasMatch(line)) line.trimRight(),
].take(reportStackLines).toList();

/// One value on one line, and not a long one: a radio says its model itself.
String _oneLine(String value) {
  final line = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (line.isEmpty) return _notKnown;
  return line.length > 80 ? line.substring(0, 80) : line;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// The whole text of a report, as the person reads it before it leaves the phone. In English in
/// every language: it is written for whoever mends the app.
///
/// What is in it: the time in UTC (the phone's own time zone would say where the phone is), the
/// app's version, the Android version and the phone's model, each radio's model and firmware, and
/// for an error its kind ([errorKind]), where Flutter caught it, and the places in the code it
/// went through ([stackLines]).
///
/// What is never in it: a message, a name, a key or an address, a position. The error's own
/// sentence is left out for that reason, and so is every line of a stack that is not a place in
/// the code.
///
/// Without an [error] it is the report a person sends by hand: [did] and [happened] are the two
/// lines they wrote themselves, as they wrote them.
String reportText(
  ReportFacts facts, {
  required DateTime at,
  Object? error,
  StackTrace? stack,
  String where = '',
  String did = '',
  String happened = '',
}) {
  final utc = at.toUtc();
  final lines = [
    reportSubject,
    'Time: ${utc.year}-${_two(utc.month)}-${_two(utc.day)} ${_two(utc.hour)}:${_two(utc.minute)} UTC',
    'Stafett: ${_oneLine(facts.appVersion)}',
    'Android: ${_oneLine(facts.android)}',
    'Phone: ${_oneLine(facts.phoneModel)}',
    'Radio: ${_oneLine(facts.radioModel)}',
    'Radio firmware: ${_oneLine(facts.radioFirmware)}',
    for (final (at, radio) in facts.otherRadios.indexed) 'Radio ${at + 2}: ${_oneLine(radio)}',
    '',
  ];
  if (error == null) {
    lines
      ..add('What I was doing: ${did.trim()}')
      ..add('What went wrong: ${happened.trim()}');
  } else {
    lines.add('Error: ${errorKind(error)}');
    if (where.trim().isNotEmpty) lines.add('Caught by: ${_oneLine(where)}');
    lines.addAll(stackLines(stack));
  }
  return lines.join('\n');
}
