import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/problem_report.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/radio/radio_exception.dart';
import 'package:stafett/src/store/chat_store.dart';

import '../radio/support.dart';
import 'app_state_test.dart' show bench;

const facts = ReportFacts(
  appVersion: '0.1.0 (1)',
  android: '14 (API 34)',
  phoneModel: 'Acme Phone 7',
  radioModel: 'Heltec V3',
  radioFirmware: 'v1.17.1 (14 Aug 2026)',
);

final at = DateTime.utc(2026, 12, 3, 11, 5);

/// A stack as Dart writes one, with a line in it that is no place in the code.
StackTrace stackWith(String strange) => StackTrace.fromString(
  '#0      ChatScreen.build (package:stafett/src/ui/screens/chat_screen.dart:120:7)\n'
  '$strange\n'
  '<asynchronous suspension>\n'
  '#1      main (package:stafett/main.dart:40:3)\n',
);

void main() {
  test('the report of an error, line by line', () {
    final text = reportText(facts, at: at, error: RangeError.index(5, [1, 2]), stack: stackWith('x'), where: 'widgets library');
    expect(text.split('\n'), [
      'Stafett problem report',
      'Time: 2026-12-03 11:05 UTC',
      'Stafett: 0.1.0 (1)',
      'Android: 14 (API 34)',
      'Phone: Acme Phone 7',
      'Radio: Heltec V3',
      'Radio firmware: v1.17.1 (14 Aug 2026)',
      '',
      'Error: IndexError',
      'Caught by: widgets library',
      '#0      ChatScreen.build (package:stafett/src/ui/screens/chat_screen.dart:120:7)',
      '<asynchronous suspension>',
      '#1      main (package:stafett/main.dart:40:3)',
    ]);
  });

  test('the time is said in UTC whatever the phone\'s own zone is: a zone says where the phone is', () {
    final local = DateTime(2026, 7, 1, 9, 30);
    final utc = local.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    expect(
      reportText(facts, at: local).split('\n')[1],
      'Time: ${utc.year}-${two(utc.month)}-${two(utc.day)} ${two(utc.hour)}:${two(utc.minute)} UTC',
    );
    expect(reportText(facts, at: DateTime.utc(2027, 1, 2, 3, 4)).split('\n')[1], 'Time: 2027-01-02 03:04 UTC');
  });

  test('each of the other radios has a line of its own, also one that has not said what it is', () {
    const several = ReportFacts(radioModel: 'Heltec V3', radioFirmware: 'v1', otherRadios: ['RAK 4631, v2 (1 Jan 2026)', '']);
    expect(reportText(several, at: at).split('\n').sublist(5, 10), [
      'Radio: Heltec V3',
      'Radio firmware: v1',
      'Radio 2: RAK 4631, v2 (1 Jan 2026)',
      'Radio 3: not known',
      '',
    ]);
  });

  test('what is not known is said so, and a value is one line of 80 letters at most', () {
    final text = reportText(
      ReportFacts(radioModel: 'A  board\nwith a second line', radioFirmware: 'v' * 200),
      at: at,
      error: StateError('x'),
    );
    final lines = text.split('\n');
    expect(lines.sublist(2, 7), [
      'Stafett: not known',
      'Android: not known',
      'Phone: not known',
      'Radio: A board with a second line',
      'Radio firmware: ${'v' * 80}',
    ]);
    expect(lines.sublist(7), ['', 'Error: StateError'], reason: 'no stack, and nothing about who caught it');
  });

  test('the report written by hand has the two lines of the person, and no error', () {
    final text = reportText(facts, at: at, did: '  Opened the chat with my sister ', happened: 'The screen went grey');
    expect(text.split('\n').sublist(7), [
      '',
      'What I was doing: Opened the chat with my sister',
      'What went wrong: The screen went grey',
    ]);
    expect(text, isNot(contains('Error:')));
    expect(reportText(facts, at: at).split('\n').sublist(8), ['What I was doing: ', 'What went wrong: ']);
  });

  test('an error is said by its kind: its own sentence is left out', () {
    expect(errorKind(StateError('Karin wrote: the key is in the shed')), 'StateError');
    expect(errorKind(ArgumentError.value('my secret text', 'text', 'longer than 156 bytes')), 'ArgumentError');
    expect(errorKind(const FormatException('a0a1a2a3')), 'FormatException');
    // A radio's fault holds the numbers of a command and of an answer, and is written out.
    expect(errorKind(const RadioRefused(7, 2)), 'RadioRefused(command 7, error 2)');
    expect(errorKind(const RadioBadFrame('contact', 12, 147)), 'RadioBadFrame(contact: 12 bytes, needs 147)');
  });

  test('of a stack only the places in the code are kept, 60 at most', () {
    expect(stackLines(null), isEmpty);
    expect(stackLines(stackWith('Karin: the key is in the shed')), [
      '#0      ChatScreen.build (package:stafett/src/ui/screens/chat_screen.dart:120:7)',
      '<asynchronous suspension>',
      '#1      main (package:stafett/main.dart:40:3)',
    ]);
    // A stack that is read with the build's symbols keeps the head it is read by.
    final symbols = StackTrace.fromString(
      'Warning: this is not a place\n'
      '*** *** *** *** *** *** *** *** *** *** *** *** *** *** *** ***\n'
      'pid: 4321, tid: 4400, name 1.ui\n'
      'os: android arch: arm64 comp: no sim: no\n'
      'build_id: \'0123abcd\'\n'
      'isolate_dso_base: 7000000000, vm_dso_base: 7000000000\n'
      'isolate_instructions: 7000001000, vm_instructions: 7000000800\n'
      '    #00 abs 0000007000012345 virt 0000000000012345 _kDartIsolateSnapshotInstructions+0x11345\n'
      '#01 abs 0000007000012399 virt 0000000000012399 _kDartIsolateSnapshotInstructions+0x11399\n',
    );
    expect(stackLines(symbols), hasLength(7));
    expect(stackLines(symbols).first, startsWith('*** ***'));
    expect(stackLines(symbols).last, startsWith('#01 abs'));
    final long = StackTrace.fromString([for (var i = 0; i < 200; i++) '#$i      f (package:stafett/a.dart:$i:1)'].join('\n'));
    expect(stackLines(long), hasLength(reportStackLines));
    expect(stackLines(long).last, '#59      f (package:stafett/a.dart:59:1)');
  });

  test('a message, a name, a key and a position that the app holds are not in a report', () async {
    // A radio with people and a message from one of them, as the app holds them while it runs.
    final radio = bench();
    final b = await radio;
    final karin = Contact.parse(Uint8List.fromList(contactFrame(seed: 1, name: 'Karin Lund')));
    const message = 'The key is under the third stone';
    await b.store.addIncoming(
      ConversationId.contact(karin),
      IncomingMessage.parse(Uint8List.fromList(directFrame(seed: 1, text: message, time: 1700000200))),
      title: karin.name,
    );
    final self = b.app.session.selfInfo!;
    String hex(Iterable<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final secrets = [
      message,
      'third stone',
      karin.name,
      'Karin',
      self.name,
      hex(karin.publicKey),
      hex(karin.publicKey).substring(0, 12),
      hex(self.publicKey),
      hex(self.publicKey).substring(0, 12),
      ConversationId.contact(karin).value,
      '57782614',
      '57.78',
      '14161900',
      '14.16',
    ];
    // An error whose own sentence holds every one of them, and a stack with them on a line of its own.
    final error = StateError(secrets.join(' | '));
    final stack = stackWith(secrets.join(' | '));
    final device = b.app.session.deviceInfo!;
    final text = reportText(
      ReportFacts(
        appVersion: '0.1.0 (1)',
        android: '14 (API 34)',
        phoneModel: 'Acme Phone 7',
        radioModel: device.model,
        radioFirmware: '${device.version} (${device.buildDate})',
      ),
      at: at,
      error: error,
      stack: stack,
      where: 'widgets library',
    );
    for (final secret in secrets) {
      expect(text.contains(secret), isFalse, reason: '"$secret" is in the report:\n$text');
    }
    expect(text, contains('Error: StateError'));
    expect(text, contains('Radio: Heltec V3'));
    expect(text, contains('#1      main (package:stafett/main.dart:40:3)'));
    await b.app.dispose();
  });
}
