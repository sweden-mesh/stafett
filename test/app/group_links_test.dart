import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/group_links.dart';
import 'package:stafett/src/radio/group_link.dart';

// An invented key: no real group's.
const link = 'meshcore://channel/add?name=Family&secret=000102030405060708090a0b0c0d0e0f';

void main() {
  group('the links the phone opens the app with', () {
    test('a group\'s link is offered to whoever listens, and waits for whoever comes later', () async {
      final links = GroupLinks();
      final heard = <GroupLink>[];
      links.offers.listen(heard.add);
      expect(links.offer(link), isTrue);
      await pumpEventQueue();
      expect(heard.single.name, 'Family');
      expect(links.takeWaiting()!.name, 'Family');
      expect(links.takeWaiting(), isNull, reason: 'it is taken once');
    });

    test('the app\'s own first page, and anything that is no group link, is no offer', () async {
      final links = GroupLinks();
      final heard = <GroupLink>[];
      links.offers.listen(heard.add);
      for (final text in ['/', '', 'meshcore://contact/add?name=A&public_key=00', 'https://example.org/']) {
        expect(links.offer(text), isFalse, reason: text);
      }
      await pumpEventQueue();
      expect(heard, isEmpty);
      expect(links.takeWaiting(), isNull);
    });

    test('a later link takes the place of one nobody took', () {
      final links = GroupLinks()
        ..offer(link)
        ..offer(link.replaceFirst('Family', 'Cabin'));
      expect(links.takeWaiting()!.name, 'Cabin');
    });

    test('the phone\'s link while the app runs: every meshcore link is taken here, a group\'s is offered', () async {
      final links = GroupLinks();
      final phone = PhoneLinks(links);
      expect(await phone.didPushRouteInformation(RouteInformation(uri: Uri.parse(link))), isTrue);
      expect(links.takeWaiting()!.name, 'Family');
      expect(await phone.didPushRouteInformation(RouteInformation(uri: Uri.parse('meshcore://contact/add?name=A'))), isTrue, reason: 'not a page for the navigator');
      expect(links.takeWaiting(), isNull);
      expect(await phone.didPushRouteInformation(RouteInformation(uri: Uri.parse('/settings'))), isFalse, reason: 'not ours');
    });

    test('the address of a tapped notification is no page for the navigator either, and no group', () async {
      final links = GroupLinks();
      final phone = PhoneLinks(links);
      for (final tap in ['stafett-open:alarm-given-up', 'stafett-open:message?chat=1']) {
        expect(await phone.didPushRouteInformation(RouteInformation(uri: Uri.parse(tap))), isTrue, reason: tap);
      }
      expect(links.takeWaiting(), isNull);
      expect(await phone.didPushRouteInformation(RouteInformation(uri: Uri.parse('stafett-other:x'))), isFalse);
    });
  });
}
