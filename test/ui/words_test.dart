import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/ui/strings.dart';

/// A second language is one more file beside the English one, and no line of code. The proof:
/// a copy of the app's own settings for the words (`l10n.yaml`) and of its English file, with one
/// small file in a second language beside it, goes through Flutter's own generator in a folder of
/// its own. What comes out has the second language in the list the app shows its screens by, with
/// its words, its counted forms, and English wherever the small file is silent.
///
/// The second file is made here and is nowhere in the app. Its words are in brackets: it is no
/// translation.
void main() {
  test('one more file beside the English one is a second language, with no change to the code', () async {
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root == null) fail('no Flutter to make the words with: FLUTTER_ROOT is not set');
    final work = Directory.systemTemp.createTempSync('stafett-words-');
    addTearDown(() => work.deleteSync(recursive: true));
    Directory('${work.path}/lib/l10n').createSync(recursive: true);
    File('${work.path}/pubspec.yaml').writeAsStringSync('name: words\nenvironment:\n  sdk: ^3.9.2\nflutter:\n  generate: true\n');
    File('l10n.yaml').copySync('${work.path}/l10n.yaml');
    File('lib/l10n/app_en.arb').copySync('${work.path}/lib/l10n/app_en.arb');
    File('${work.path}/lib/l10n/app_sv.arb').writeAsStringSync(
      jsonEncode({
        '@@locale': 'sv',
        'newChat': '[Ny chatt]',
        'statusConnected':
            '{radios, plural, =0{[Ansluten. Inga hörda.]} one{[Ansluten. {radios} radio i närheten.]} other{[Ansluten. {radios} radior i närheten.]}}',
        'senderInGroup': '[{name} i {group}]',
      }),
    );

    final made = await Process.run('$root/bin/flutter', ['gen-l10n'], workingDirectory: work.path);
    expect(made.exitCode, 0, reason: '${made.stdout}\n${made.stderr}');

    final all = File('${work.path}/lib/src/ui/l10n/app_localizations.dart').readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
    // English stays first: it is what a phone in a language the app does not have is shown.
    expect(all, contains("supportedLocales = <Locale>[ Locale('en'), Locale('sv'), ]"));
    expect(all, contains("case 'sv': return AppLocalizationsSv();"));

    final second = File('${work.path}/lib/src/ui/l10n/app_localizations_sv.dart').readAsStringSync();
    expect(second, contains("String get newChat => '[Ny chatt]';"));
    expect(second, contains("one: '[Ansluten. \$radios radio i närheten.]'"));
    expect(second, contains("other: '[Ansluten. \$radios radior i närheten.]'"));
    expect(second, contains("zero: '[Ansluten. Inga hörda.]'"));
    expect(second, contains("return '[\$name i \$group]';"));
    // What the small file does not say is said in English.
    expect(second, contains("String get statusNotConnected => 'Not connected.';"));
  });

  test('the app names no language: its list of them is the generated one', () {
    final app = File('lib/src/ui/stafett_app.dart').readAsStringSync();
    expect(app, contains('supportedLocales: AppLocalizations.supportedLocales'));
    expect(app, contains('localizationsDelegates: AppLocalizations.localizationsDelegates'));
    // The one language named in the code is English, in one place: what is said before the phone's
    // languages are known.
    final naming = <String>[
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') && !file.path.contains('/l10n/'))
          for (final line in file.readAsLinesSync())
            if (line.contains("Locale('")) '${file.path}: ${line.trim()}',
    ];
    expect(naming, ["lib/src/ui/strings.dart: AppLocalizations _strings = lookupAppLocalizations(const Locale('en'));"]);
  });

  test('the words are picked by the phone\'s languages in their order, and are English when the app has none of them', () {
    expect(stringsFor(const [Locale('sv', 'SE'), Locale('en', 'GB')]).localeName, 'en');
    expect(stringsFor(const [Locale('fi')]).localeName, 'en');
    expect(stringsFor(const []).localeName, 'en');
    expect(AppLocalizations.supportedLocales.first, const Locale('en'));
  });

  test('the details of a fault are put in words here, from the values the link gives', () {
    expect(faultDetailWords(null), isNull);
    expect(faultDetailWords(const FaultDetail.notMeshCore()), 'This does not answer as a MeshCore radio.');
    expect(faultDetailWords(const FaultDetail.bluetooth(code: 77)), 'Bluetooth failed (code 77).');
    expect(faultDetailWords(const FaultDetail.bluetooth(text: 'startScan: busy')), 'Bluetooth failed: startScan: busy');
    expect(faultDetailWords(const FaultDetail.bluetooth()), 'Bluetooth failed.');
  });

  test('a day and a time are written with the names of the language and in the order of its file', () {
    final now = DateTime(2026, 12, 3, 12);
    expect(strings.chatDay(DateTime(2026, 11, 28, 9, 12), now), 'Saturday 28 November');
    expect(strings.chatDay(DateTime(2025, 6, 2), now), 'Monday 2 June 2025');
    expect(strings.listTime(DateTime(2026, 11, 30, 9), now, use24Hour: true), 'Monday');
    expect(strings.listTime(DateTime(2026, 9, 5), now, use24Hour: true), '5 Sep');
    expect(strings.listTime(DateTime(2025, 5, 5), now, use24Hour: true), '5 May 2025');
    expect(strings.clock(DateTime(2026, 12, 3, 0, 5), use24Hour: false), '12:05 am');
    expect(strings.clock(DateTime(2026, 12, 3, 15, 5), use24Hour: false), '3:05 pm');
    expect(strings.clock(DateTime(2026, 12, 3, 7, 5), use24Hour: true), '07:05');
  });

  test('the generated words are not kept in git: only the files of words are', () {
    expect(File('.gitignore').readAsLinesSync(), contains('/lib/src/ui/l10n/'));
    final files = Directory('lib/l10n').listSync().map((file) => file.uri.pathSegments.last).toList();
    expect(files, contains('app_en.arb'));
    expect(files.where((name) => !RegExp(r'^app_[a-z]{2,3}(_[A-Z]{2})?\.arb$').hasMatch(name)), isEmpty);
  });
}
