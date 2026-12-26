import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/alarm_sender.dart';
import 'package:stafett/src/firstrun/phone_country.dart';
import 'package:stafett/src/firstrun/phone_place.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stafett/phone');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  final answers = <String, Object?>{};

  setUp(() {
    calls.clear();
    answers.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      final arguments = call.arguments as Map<Object?, Object?>?;
      calls.add(arguments == null ? call.method : '${call.method} ${arguments.values.join(' ')}');
      final answer = answers[call.method];
      if (answer is PlatformException) throw answer;
      return answer;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('the exact place', () {
    const place = PhonePlaceNow();

    test('is Android\'s two numbers and their age, asked for with the limit in milliseconds', () async {
      answers['placeNow'] = [57.5, 14, 2500];
      expect(await place.find(const Duration(seconds: 61)), ((57.5, 14.0), const Duration(milliseconds: 2500)));
      expect(calls, ['placeNow 61000']);
    });

    test('is none for no answer, half an answer, and a fault', () async {
      for (final answer in [null, <double>[], [57.5], [57.5, 14.0], PlatformException(code: 'gone')]) {
        answers['placeNow'] = answer;
        expect(await place.find(Duration.zero), isNull, reason: '$answer');
      }
    });

    test('is allowed only when Android says so, for the exact place', () async {
      expect(await place.allowed(), isFalse);
      expect(await place.ask(), isFalse);
      answers['placeAllowed'] = true;
      answers['askPlace'] = true;
      expect(await place.allowed(), isTrue);
      expect(await place.ask(), isTrue);
      expect(calls.toSet(), {'placeAllowed true', 'askPlace true'});
    });

    test('on a phone without the code is a no, never a crash', () async {
      messenger.setMockMethodCallHandler(channel, null);
      expect(await place.allowed(), isFalse);
      expect(await place.find(Duration.zero), isNull);
      await place.stop();
    });
  });

  group('the country', () {
    const swede = Locale('sv', 'DE');

    test('from the mobile network needs no place', () async {
      answers['phoneCountry'] = {'network': 'se'};
      expect(await PhoneCountry(MemoryChatStore()).find(swede), 'SE');
      expect(calls, ['phoneCountry']);
    });

    test('asks once ever, and only for the rough place', () async {
      final store = MemoryChatStore();
      answers['askPlace'] = false;
      await PhoneCountry(store).find(swede);
      await PhoneCountry(store).find(swede);
      expect(calls, ['phoneCountry', 'placeAllowed false', 'askPlace false', 'phoneCountry', 'placeAllowed false']);
    });

    test('is looked up from the last position when that is allowed', () async {
      answers['askPlace'] = true;
      answers['lastPosition'] = [57.78, 14.16];
      expect(await PhoneCountry(MemoryChatStore()).find(swede), 'SE');
    });

    test('is not looked up from a position that was allowed for the alarm only', () async {
      final store = MemoryChatStore();
      await store.putSetting(Alarm.onlyAlarmKey, '1');
      answers['placeAllowed'] = true;
      answers['lastPosition'] = [57.78, 14.16];
      expect(await PhoneCountry(store).lastPosition(), isNull);
      expect(await PhoneCountry(store).find(swede), 'DE', reason: 'the language is what is left');
      expect(calls, isNot(contains('lastPosition')));
    });
  });
}
