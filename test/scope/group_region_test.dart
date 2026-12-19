import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/scope/group_region.dart';

void main() {
  group('the region in a group\'s name', () {
    test('a known region at the end, after a hyphen', () {
      expect(regionFromGroupName('#test-se-jkp'), 'se-jkp');
      expect(regionFromGroupName('#chat-se05'), 'se05');
    });

    test('a known region at the start, before a hyphen', () {
      expect(regionFromGroupName('#se-jkp-chat'), 'se-jkp');
    });

    test('the whole name', () {
      expect(regionFromGroupName('#se-jkp'), 'se-jkp');
      expect(regionFromGroupName('se-jkp'), 'se-jkp', reason: 'with no # too');
    });

    test('the longest known name wins: se-jkp, not se', () {
      expect(regionFromGroupName('#test-se-jkp'), 'se-jkp');
      expect(regionFromGroupName('#se-jkp-chat'), 'se-jkp');
      expect(regionFromGroupName('#test-se'), 'se');
    });

    test('nothing for names with no known region: #test, #bot, #public, and hyphenated words', () {
      for (final name in ['#test', '#bot', '#public', 'Public', '#jkp-test', '#test-jkp', '#vandring', '#base-test', '#test-sejkp']) {
        expect(regionFromGroupName(name), isNull, reason: name);
      }
    });

    test('only whole parts between hyphens count: a region inside a word is none', () {
      expect(regionFromGroupName('#house'), isNull, reason: '"se" at the end of a word');
      expect(regionFromGroupName('#sea-chat'), isNull);
      expect(regionFromGroupName('#test-xse-jkp'), isNull, reason: 'xse is not se');
      expect(regionFromGroupName('#testse-jkp'), isNull);
    });

    test('capital letters and spaces around count as the small letters', () {
      expect(regionFromGroupName(' #Test-SE-JKP '), 'se-jkp');
    });

    test('a list given in the place of the known one', () {
      expect(regionFromGroupName('#test-ab', known: {'ab'}), 'ab');
      expect(regionFromGroupName('#test-se-jkp', known: {'ab'}), isNull);
    });
  });

  group('what was chosen for a group, and the region in use', () {
    test('automatic: from the name when it gives one, else the app\'s', () {
      expect(const GroupRegion.automatic().inUse('#test-se-jkp'), const GroupRegionInUse('se-jkp', GroupRegionWhy.name));
      expect(const GroupRegion.automatic().inUse('#test'), const GroupRegionInUse.app());
    });

    test('the same as the app holds over the name', () {
      expect(const GroupRegion.app().inUse('#test-se-jkp'), const GroupRegionInUse.app());
      expect(const GroupRegionInUse.app().followsApp, isTrue);
    });

    test('no region, and a named one, hold over the name, chosen', () {
      expect(const GroupRegion.none().inUse('#test-se-jkp'), const GroupRegionInUse(null, GroupRegionWhy.chosen));
      expect(GroupRegion.named('ost').inUse('#test-se-jkp'), const GroupRegionInUse('ost', GroupRegionWhy.chosen));
      expect(const GroupRegionInUse(null, GroupRegionWhy.chosen).followsApp, isFalse);
    });

    test('written and read back, each kind; anything else reads as automatic', () {
      for (final r in [const GroupRegion.automatic(), const GroupRegion.app(), const GroupRegion.none(), GroupRegion.named('none')]) {
        expect(GroupRegion.read(r.written), r);
      }
      for (final w in [null, '', 'scope:', 'scope:Bad Name', 'x', 3]) {
        expect(GroupRegion.read(w), const GroupRegion.automatic(), reason: '$w');
      }
    });

    test('a name that is not a region\'s is refused', () {
      expect(() => GroupRegion.named('#se'), throwsArgumentError);
      expect(() => GroupRegion.named(''), throwsArgumentError);
    });
  });
}
