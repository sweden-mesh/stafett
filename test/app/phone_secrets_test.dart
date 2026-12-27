import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/phone/phone_secrets.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stafett/secrets');
  void answers(Future<Object?>? Function(MethodCall call)? answer) =>
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, answer);

  tearDown(() => answers(null));

  test('a value is asked for by its name, and given as the phone has it', () async {
    final asked = <String>[];
    answers((call) async {
      asked.add('${call.method} ${call.arguments}');
      return switch (call.method) {
        'read' => 'word',
        'delete' => true,
        _ => null,
      };
    });
    final secrets = PhoneSecrets();
    await secrets.write('a', 'word');
    expect(await secrets.read('a'), 'word');
    expect(await secrets.delete('a'), isTrue);
    expect(asked, ['write {name: a, value: word}', 'read {name: a}', 'delete {name: a}']);
  });

  test('a phone that never answers is given up: nothing is read, and nothing is said to be gone', () async {
    answers((call) => Completer<Object?>().future);
    final secrets = PhoneSecrets(patience: const Duration(milliseconds: 5));
    expect(await secrets.read('a'), isNull);
    await secrets.write('a', 'word');
    expect(await secrets.delete('a'), isFalse);
  });

  test('a file that is still there, a keystore that fails, or none at all: not gone, and nothing is thrown', () async {
    answers((call) async => false);
    expect(await PhoneSecrets().delete('a'), isFalse);
    answers((call) async => throw PlatformException(code: 'secrets', message: 'KeyStoreException'));
    expect((await PhoneSecrets().read('a'), await PhoneSecrets().delete('a')), (null, false));
    await PhoneSecrets().write('a', 'word');
    answers(null);
    expect((await PhoneSecrets().read('a'), await PhoneSecrets().delete('a')), (null, false));
  });
}
