import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/ui/screens/repeater_controls.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import '../radio/support.dart' show u32;
import 'my_radio_service_test.dart' show changed;
import 'repeater_card_test.dart';
import 'repeater_status_test.dart' show openOwner;
import 'support.dart';

/// A command line that keeps the settings it is told.
void keepSettings(CardRig card, {String name = 'SE-JKG-Hästskon', String home = 'se-jkp'}) {
  final kept = <String, String>{
    'name': name,
    'lat': '57.7631',
    'lon': '14.1902',
    'flood.advert.interval': '47',
    'radio': '869.618,62.500,8,8',
    'tx': '22',
    'flood.max': '64',
    'flood.max.advert': '64',
    'flood.max.unscoped': '16',
    'path.hash.mode': '2',
    'repeat': 'on',
    'advert.interval': '240',
  };
  var homeRegion = home;
  var password = 'hemligt';
  // The region tree as lou-23rc2 keeps it: a region, its depth, and whether it lets floods through.
  final regions = <String, (int, bool)>{'*': (0, true), 'se': (1, true), 'se06': (2, false), 'se-jkp': (2, true), 'se-jkp-jkp': (3, true)};
  card.far.answerLine = (line) {
    if (line.startsWith('get ')) return '> ${kept[line.substring(4)] ?? ''}';
    if (line.startsWith('set ')) {
      final parts = line.substring(4).split(' ');
      kept[parts.first] = parts.skip(1).join(' ');
      return 'OK';
    }
    if (line == 'region home') return ' home is $homeRegion';
    if (line.startsWith('region home ')) return ' home is now ${homeRegion = line.substring(12)}';
    if (line == 'region default') return ' default scope is se';
    if (line.startsWith('region default ')) return ' default scope is now ${line.substring(15)}';
    if (line == 'region save') return 'OK';
    if (line == 'region') {
      return [
        for (final MapEntry(key: name, value: (depth, flood)) in regions.entries)
          '${' ' * depth}$name${name == homeRegion ? '^' : ''}${flood ? ' F' : ''}',
      ].join('\n');
    }
    if (line.startsWith('region put ')) {
      // `region put <name> [<parent>]`: the parent is not kept.
      regions[line.substring(11).split(' ').first] = (1, true);
      return 'OK - (flood allowed)';
    }
    for (final (verb, flood) in [('allowf', true), ('denyf', false)]) {
      if (line.startsWith('region $verb ')) {
        final name = line.substring(8 + verb.length);
        final now = regions[name];
        if (now == null) return 'Err - unknown region';
        regions[name] = (now.$1, flood);
        return 'OK';
      }
    }
    if (line == 'clock') return '12:00 - 3/12/2026 UTC';
    if (line.startsWith('password ')) {
      final wanted = line.substring(9);
      if (wanted == 'gäst') return 'Error, must differ from guest and ro passwords';
      password = wanted;
      return 'password now: $password';
    }
    if (line == 'reboot' || line == 'advert.zerohop') return 'OK';
    if (line.startsWith('time ')) return 'OK - clock set: 12:00 - 3/12/2026 UTC';
    return 'Unknown command';
  };
}

Future<CardRig> openControls(WidgetTester tester, {String name = 'SE-JKG-Hästskon', double textScale = 1}) async {
  return openOwner(tester, textScale: textScale, before: (c) => keepSettings(c, name: name));
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await changed(tester);
}

void main() {
  setUpAll(loadFonts);

  group('the words', () {
    test('the name pattern, and a suggestion from the home region and the first word', () {
      expect(followsNamePattern('SE-JKG-Hästskon'), isTrue);
      expect(followsNamePattern('Hästskon rep 2'), isFalse);
      expect(followsNamePattern('se-jkg-hästskon'), isFalse);
      expect(suggestedName('Hästskon rep 2', 'se-jkp'), 'SE-JKP-Hästskon');
      expect(suggestedName('Hästskon rep 2', null), isNull);
      expect(suggestedName('Hästskon', 'se'), isNull, reason: 'no county in the home region');
    });

    test('what get and region answers name', () {
      expect(getValue('> SE-JKG-Hästskon'), 'SE-JKG-Hästskon');
      expect(regionIn(' home is se-jkp'), 'se-jkp');
      expect(regionIn(' home is *'), isNull);
      expect(regionIn(' default scope is <null>'), isNull);
    });
  });

  testWidgets('the controls read their values, and a name on the pattern gets no suggestion', (tester) async {
    final card = await openControls(tester);
    expect(tester.widget<TextField>(find.byKey(const Key('ctl-name'))).controller!.text, 'SE-JKG-Hästskon');
    expect(tester.widget<TextField>(find.byKey(const Key('ctl-home'))).controller!.text, 'se-jkp');
    expect(find.byKey(const Key('ctl-name-pattern')), findsNothing);
    expect(card.far.lines, containsAll(['get name', 'get lat', 'get lon', 'region home', 'region default', 'get flood.advert.interval']));
  });

  testWidgets('each field says Reading… until its answer or its wait ends (NEWCOMER-APP-34)', (tester) async {
    final card = await openCard(tester, remembered: 'hemligt');
    keepSettings(card);
    final answer = card.far.answer;
    var quiet = true;
    // The radio sends each command line, and at first no answer comes back from the repeater.
    card.rig.radio.rest.before = (f) => quiet && f.isNotEmpty && f[0] == 2 ? [[6, 0, 1, 2, 3, 4, ...u32(3000)]] : answer(f);
    await tapLogIn(tester);
    await changed(tester);
    String? hint(String part) => tester.widget<TextField>(find.byKey(Key('ctl-$part'))).decoration!.hintText;
    expect([hint('name'), hint('lat'), hint('home'), hint('default')], everyElement('Reading…'));
    expect(find.byKey(const Key('ctl-advert-reading')), findsOneWidget);
    for (var round = 0; round < 6 && hint('name') == 'Reading…'; round++) {
      card.rig.timers.elapse(const Duration(seconds: 14));
      await changed(tester);
    }
    expect(hint('name'), isNull, reason: 'its wait ended: no longer reading, and no value');
    expect(tester.widget<TextField>(find.byKey(const Key('ctl-name'))).controller!.text, isEmpty);
    expect(hint('home'), 'Reading…');
    expect(find.byKey(const Key('ctl-advert-reading')), findsOneWidget);
    // The repeater answers from now on; the line already out still waits its time.
    quiet = false;
    card.rig.timers.elapse(const Duration(seconds: 14));
    for (var round = 0; round < 40 && !card.far.lines.contains('clock'); round++) {
      await changed(tester);
    }
    await changed(tester);
    expect(find.text('Reading…'), findsNothing);
    expect(find.byKey(const Key('ctl-advert-reading')), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const Key('ctl-home'))).controller!.text, 'se-jkp');
    expect(find.text('Every 47 h'), findsOneWidget);
  });

  group('allowed regions (mockup 10)', () {
    test('the region tree as lou-23rc2 answers it: name, home mark, flood; other lines left out', () {
      expect(regionLines('* F\n se F\n  se06\n  se-jkp^ F\n   se-jkp-jkp F\n'), const [
        RegionLine('*', flood: true),
        RegionLine('se', flood: true),
        RegionLine('se06', flood: false),
        RegionLine('se-jkp', flood: true, home: true),
        RegionLine('se-jkp-jkp', flood: true),
      ]);
      expect(regionLines('se-jkp^'), const [RegionLine('se-jkp', flood: false, home: true)]);
      expect(regionLines('Unknown command'), isEmpty);
      expect(regionLines('Err - ??'), isEmpty);
    });

    test('add: allowf for a region the repeater has, put first only for a new one; remove: denyf; both saved', () {
      expect(allowRegionLines('se06', {'*', 'se', 'se06'}), ['region allowf se06', 'region save']);
      expect(allowRegionLines('se-og', {'*', 'se'}), ['region put se-og', 'region allowf se-og', 'region save']);
      expect(denyRegionLines('*'), ['region denyf *', 'region save']);
    });

    test('a region name: letters, digits, dashes, at most 30', () {
      expect(isRegionName('se-jkp'), isTrue);
      expect(isRegionName('*'), isTrue);
      expect(isRegionName('se jkp'), isFalse);
      expect(isRegionName('-se'), isFalse);
      expect(isRegionName('se.jkp'), isFalse);
      expect(isRegionName('a' * 31), isFalse);
    });
  });

  testWidgets('the allowed regions as chips: only those with floods, * as messages with no region; remove and add', (tester) async {
    final card = await openControls(tester);
    expect(card.far.lines, contains('region'));
    for (final name in ['se', 'se-jkp', 'se-jkp-jkp', '*']) {
      expect(find.byKey(Key('ctl-allowed-$name')), findsOneWidget, reason: name);
    }
    expect(find.byKey(const Key('ctl-allowed-se06')), findsNothing, reason: 'its floods are stopped');
    expect(find.text('Messages with no region'), findsOneWidget);

    final remove = find.byTooltip('Stop passing on se-jkp-jkp');
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    for (var round = 0; round < 10 && !card.far.lines.contains('region save'); round++) {
      await changed(tester);
    }
    await changed(tester);
    expect(card.far.lines.reversed.take(2).toList().reversed, ['region denyf se-jkp-jkp', 'region save']);
    expect(find.byKey(const Key('ctl-allowed-se-jkp-jkp')), findsNothing);

    Future<void> add(String typed) async {
      final before = card.far.lines.length;
      await tapVisible(tester, find.byKey(const Key('ctl-allowed-add')));
      await tester.enterText(find.byKey(const Key('ctl-allowed-name')), typed);
      await tester.pump();
      await tester.tap(find.byKey(const Key('ctl-allowed-add-confirm')));
      for (var round = 0; round < 10 && card.far.lines.skip(before).lastOrNull != 'region save'; round++) {
        await changed(tester);
      }
      await changed(tester);
    }

    await add('SE06');
    expect(card.far.lines.reversed.take(2).toList().reversed, ['region allowf se06', 'region save'], reason: 'it has it: no put');
    expect(find.byKey(const Key('ctl-allowed-se06')), findsOneWidget);
    await add('se-og');
    expect(card.far.lines.reversed.take(3).toList().reversed, ['region put se-og', 'region allowf se-og', 'region save']);
    expect(find.byKey(const Key('ctl-allowed-se-og')), findsOneWidget);
  });

  testWidgets('a region name the repeater would refuse is not sent', (tester) async {
    final card = await openControls(tester);
    final before = card.far.lines.length;
    await tapVisible(tester, find.byKey(const Key('ctl-allowed-add')));
    await tester.enterText(find.byKey(const Key('ctl-allowed-name')), 'se jkp');
    await tester.pump();
    expect(find.text('Letters, digits and dashes only, at most 30.'), findsOneWidget);
    expect(tester.widget<TextButton>(find.byKey(const Key('ctl-allowed-add-confirm'))).onPressed, isNull);
    expect(card.far.lines.length, before);
  });

  testWidgets('a name off the pattern: the pattern, the suggestion, and Use sends set name', (tester) async {
    final card = await openControls(tester, name: 'Hästskon rep 2');
    expect(find.byKey(const Key('ctl-name-pattern')), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('ctl-name-use')));
    expect(card.far.lines.last, 'set name SE-JKP-Hästskon');
    expect(find.byKey(const Key('ctl-name-pattern')), findsNothing);
  });

  testWidgets('the advert dropdown sends flood.advert.interval in hours, 0 for off', (tester) async {
    final card = await openControls(tester);
    await tapVisible(tester, find.byKey(const Key('ctl-advert')));
    await tester.tap(find.text('Every 23 h').last);
    await changed(tester);
    expect(card.far.lines.last, 'set flood.advert.interval 23');
    await tapVisible(tester, find.byKey(const Key('ctl-advert')));
    await tester.tap(find.text('Off').last);
    await changed(tester);
    expect(card.far.lines.last, 'set flood.advert.interval 0');
  });

  testWidgets('regions: home, default and save, in that order', (tester) async {
    final card = await openControls(tester);
    await tester.enterText(find.byKey(const Key('ctl-default')), 'SE');
    await tester.pump();
    await tapVisible(tester, find.byKey(const Key('ctl-regions-save')));
    for (var round = 0; round < 20 && !card.far.lines.contains('region save'); round++) {
      await changed(tester);
    }
    await changed(tester);
    expect(card.far.lines.reversed.take(3).toList().reversed, ['region home se-jkp', 'region default se', 'region save']);
    expect(find.byKey(const Key('ctl-regions-note')), findsOneWidget);
  });

  testWidgets('a new password: the remembered copy changes only after the repeater took it', (tester) async {
    final card = await openControls(tester);
    Future<void> change(String to) async {
      await tapVisible(tester, find.byKey(const Key('ctl-password')));
      await tester.enterText(find.byKey(const Key('password-new')), to);
      await tester.enterText(find.byKey(const Key('password-again')), to);
      await tester.pump();
      await tester.tap(find.byKey(const Key('password-change')));
      await changed(tester);
    }

    await change('gäst');
    expect(find.byKey(const Key('password-problem')), findsOneWidget);
    expect(card.secrets.kept[card.name], 'hemligt');
    await tester.tap(find.text('Cancel').last);
    await changed(tester);
    await change('nytt');
    expect(card.far.lines.last, 'password nytt');
    expect(card.secrets.kept[card.name], 'nytt');
  });

  testWidgets('a password the phone did not remember stays not remembered after a change', (tester) async {
    final card = await openCard(tester);
    keepSettings(card);
    await tapLogIn(tester);
    await tester.tap(find.byKey(const Key('login-remember')));
    await tester.enterText(find.byKey(const Key('login-password')), 'hemligt');
    await tester.pump();
    await tester.tap(find.byKey(const Key('login-button')));
    for (var round = 0; round < 30 && !card.far.lines.contains('clock'); round++) {
      await changed(tester);
    }
    expect(find.text('Not remembered on this phone.'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('ctl-password')));
    await tester.enterText(find.byKey(const Key('password-new')), 'nytt');
    await tester.enterText(find.byKey(const Key('password-again')), 'nytt');
    await tester.pump();
    await tester.tap(find.byKey(const Key('password-change')));
    await changed(tester);
    expect(card.far.lines.last, 'password nytt');
    expect(card.secrets.kept, isEmpty);
    expect(find.byKey(const Key('ctl-password-note')), findsOneWidget);
  });

  testWidgets('the actions send reboot, advert.zerohop and the phone\'s time', (tester) async {
    final card = await openControls(tester);
    await tapVisible(tester, find.byKey(const Key('ctl-restart')));
    expect(card.far.lines.last, 'reboot');
    await tapVisible(tester, find.byKey(const Key('ctl-advert-now')));
    expect(card.far.lines.last, 'advert.zerohop');
    await tapVisible(tester, find.byKey(const Key('ctl-clock')));
    expect(card.far.lines.last, 'time ${noon.millisecondsSinceEpoch ~/ 1000}');
  });

  testWidgets('at twice the text size the position has a line for each number, and the longest region is not cut', (tester) async {
    await openControls(tester, textScale: 2);
    final lat = find.byKey(const Key('ctl-lat'));
    await tester.ensureVisible(lat);
    expect(tester.getRect(find.byKey(const Key('ctl-lon'))).top, greaterThanOrEqualTo(tester.getRect(lat).bottom));
    final chip = find.byKey(const Key('ctl-allowed-*'));
    await tester.ensureVisible(chip);
    final words = find.descendant(of: chip, matching: find.byType(RichText)).first;
    expect(tester.renderObject<RenderParagraph>(words).didExceedMaxLines, isFalse);
    expect(tester.getRect(chip).contains(tester.getRect(words).centerRight), isTrue);
  });

  testWidgets('how the plain controls look', (tester) async {
    await openControls(tester, name: 'Hästskon rep 2');
    await Scrollable.ensureVisible(tester.element(find.byKey(const Key('ctl-name'))), alignment: 0.1);
    await changed(tester);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_controls_light.png'));
  });

  testWidgets('how the regions and the allowed-region chips look (mockup 10)', (tester) async {
    await openControls(tester);
    await Scrollable.ensureVisible(tester.element(find.byKey(const Key('ctl-home'))), alignment: 0.1);
    await changed(tester);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_regions_light.png'));
  });
}
