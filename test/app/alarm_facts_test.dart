import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/alarm.dart';

void main() {
  void says(String text, (double, double)? place, int? battery, {required bool whole}) =>
      expect(alarmFacts(text), (place: place, battery: battery, whole: whole), reason: text);

  test('an alarm says a place and a battery, or that it has none', () {
    says('!SOS 48.7758,9.1829 bat78%', (48.7758, 9.1829), 78, whole: true);
    says('!SOS -33.5,-70 bat100%', (-33.5, -70), 100, whole: true);
    says('!SOS no GPS bat0%', null, 0, whole: true);
    says('!SOS no GPS', null, null, whole: true);
    says(' !SOS ', null, null, whole: true);
    says('!ALLCLEAR bat5%', null, 5, whole: true);
    says('!ALLCLEAR', null, null, whole: true);
  });

  test('a text with more in it keeps its place, and is not whole', () {
    says('help !SOS 57.5,14.25 bat5%', (57.5, 14.25), 5, whole: false);
    says('!SOS 57.5,14.25 bat5% broken leg', (57.5, 14.25), 5, whole: false);
    says('!SOS 57.5,14.25, broken leg', (57.5, 14.25), null, whole: false);
    says('!SOS at the mill', null, null, whole: false);
  });

  test('a place that cannot be is none, and the text is then shown as it is', () {
    for (final text in ['!SOS 0,0', '!SOS 0.0000,0.0000 bat5%', '!SOS 91,14', '!SOS 57,181', '!SOS 157.5,14.25']) {
      expect(alarmFacts(text).place, isNull, reason: text);
      expect(alarmFacts(text).whole, isFalse, reason: text);
    }
    expect(alarmFacts('!SOS 90,180').place, (90, 180));
    expect(alarmFacts('!SOS 0,14').place, (0, 14), reason: 'the equator is a place');
  });

  test('a battery over a hundred is none', () => expect(alarmFacts('!SOS no GPS bat101%').battery, isNull));

  test('a text that is no alarm says nothing', () {
    for (final text in ['', 'hello', 'SOS 57,14', '!SOSSE', '!ALLCLEARED']) {
      says(text, null, null, whole: false);
    }
  });

  test('the all-clear counts in #sos only', () {
    expect(isAllClear(group: '#sos', text: '!ALLCLEAR bat5%'), isTrue);
    expect(isAllClear(group: '#prat', text: '!ALLCLEAR bat5%'), isFalse);
    expect(isAllClear(group: '#sos', text: 'all clear'), isFalse);
  });
}
