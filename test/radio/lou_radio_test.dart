import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/lou_radio.dart';
import 'package:stafett/src/radio/radio_exception.dart';

import 'support.dart';

void main() {
  group('the line a lou radio says of itself', () {
    const line = 'lou=1 chip=esp32 has=power,lowbatt,region,usb,wifi power=recommended pm=1 held=wifi+usb region=learning lowbatt=3300';

    test('gives what the image has, its chip, its profile and what holds the saving back', () {
      final status = LouStatus.tryParse(line)!;
      expect(status.has, {'power', 'lowbatt', 'region', 'usb', 'wifi'});
      expect(status.chip, 'esp32');
      expect(status.power, 'recommended');
      expect(status.held, {'wifi', 'usb'});
      expect(status.words['lowbatt'], '3300');
    });

    test('with nothing held back has an empty set, not a dash', () {
      expect(LouStatus.tryParse('lou=1 has=power held=-')!.held, isEmpty);
    });

    test('keeps keys and words a later firmware adds', () {
      final status = LouStatus.tryParse('lou=1 has=power,teleport new=thing')!;
      expect(status.has, contains('teleport'));
      expect(status.words['new'], 'thing');
    });

    test('with keys left out falls back to the least: no features, profile off, chip other', () {
      final status = LouStatus.tryParse('lou=1')!;
      expect(status.has, isEmpty);
      expect(status.power, 'off');
      expect(status.chip, 'other');
      expect(status.held, isEmpty);
    });

    test('is not read from a stock console\'s answer, an empty line, or another format number', () {
      expect(LouStatus.tryParse('Unknown command'), isNull);
      expect(LouStatus.tryParse(''), isNull);
      expect(LouStatus.tryParse('lou=2 has=power'), isNull);
      expect(LouStatus.tryParse('has=power'), isNull);
    });

    test('says what it is', () {
      expect(LouStatus.tryParse('lou=1 has=sos').toString(), 'LouStatus(lou=1 has=sos)');
    });
  });

  test('only a version with the lou name in it is a lou version', () {
    expect(isLouVersion('v1.19.0-lou-22'), isTrue);
    expect(isLouVersion('v1.19.0'), isFalse);
    expect(isLouVersion('v1.17.1'), isFalse);
    expect(isLouVersion(''), isFalse);
  });

  test('a lou version from every lineage is a lou version', () {
    expect(isLouVersion('v1.19.0-lou-24rc5-0123456'), isTrue, reason: 'a lou-core companion');
    expect(isLouVersion('v1.19.0-lou-24rc5-asarrc-0123456'), isTrue, reason: 'core');
    expect(isLouVersion('v1.19.0-lou-24-ar-observer-24b0b17'), isTrue, reason: 'Observer');
    expect(isLouVersion('v1.19.0-lou-24rc5-asarrc-observer-a1b2c3d'), isTrue, reason: 'gdpr today');
    expect(isLouVersion('v1.19.0-lou-25-arrc-gdpr-a1b2c3d'), isTrue, reason: 'gdpr later');
    expect(isLouVersion('v1.19.0-observer-24b0b17'), isFalse, reason: 'a stock Observer');
  });

  group('a console line', () {
    test('goes out as frame 66 with the text, and the answer is the text after code 29', () async {
      final (link, session) = await started({
        66: [
          [29, ...utf8.encode('> 2 \n')],
        ],
      });
      expect(await runConsole(session, 'set resend 2'), '> 2');
      expect(link.sent.last, [66, ...utf8.encode('set resend 2')]);
    });

    test('that the radio refuses fails as any request does', () async {
      final (_, session) = await started({
        66: [
          [1, 1],
        ],
      });
      expect(runConsole(session, 'lou'), throwsA(isA<RadioRefused>()));
    });
  });

  test('the value of an answer is what follows the console\'s mark, and an error has none', () {
    expect(consoleValue('> 2'), '2');
    expect(consoleValue('>  off '), 'off');
    expect(consoleValue('Error, use 0 to 5'), isNull);
    expect(consoleValue('2'), isNull);
    expect(consoleValue(''), isNull);
  });
}
