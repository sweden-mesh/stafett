// Checks assets/presets.json before a release: every record by the rules the app reads it with
// (two sources for any preset, values in the firmware's ranges, a checked date, a country scope),
// and lists records older than six months for re-checking. No network.
// Usage: dart run tool/check_presets.dart [path]     Exit code 1 when a record has a problem.
import 'dart:convert';
import 'dart:io';

import 'package:stafett/src/radio/preset_table.dart';

void main(List<String> args) {
  final path = args.isEmpty ? 'assets/presets.json' : args.first;
  final problems = fileProblems(File(path).readAsStringSync());
  for (final problem in problems) {
    stderr.writeln(problem);
  }
  final root = jsonDecode(File(path).readAsStringSync());
  if (root is Map && root['countries'] is Map) {
    final stale = staleRecords((root['countries'] as Map).cast<String, Object?>(), DateTime.now());
    if (stale.isNotEmpty) stdout.writeln('checked more than 6 months ago, re-check: ${stale.join(' ')}');
  }
  stdout.writeln(problems.isEmpty ? '$path: fine' : '$path: ${problems.length} problems');
  exitCode = problems.isEmpty ? 0 : 1;
}
