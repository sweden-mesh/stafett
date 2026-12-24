import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/ui/screens/repeater_lou.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import 'my_radio_service_test.dart' show changed, text;
import 'repeater_card_test.dart';
import 'repeater_controls_test.dart' show keepSettings, tapVisible;
import 'repeater_status_test.dart' show openOwner;
import 'support.dart';

const ownerKey = 'a1c3e5900000000000000000000000000000000000000000000000004b7d21f0';

/// A lou repeater of [version], answering the lou commands; [rc] false answers none of remote control's.
Future<CardRig> openLou(WidgetTester tester, {double textScale = 1, String version = 'v1.19.0-lou-23rc2', bool rc = true, ThemeMode mode = ThemeMode.light}) async {
  final card = await openOwner(tester, textScale: textScale, mode: mode, before: (c) {
    keepSettings(c);
    final plain = c.far.answerLine!;
    c.far.console['ver'] = '$version (Build: 18 Dec 2026)';
    var autoReply = 'on';
    var cmd = 'on';
    var relay = 'own';
    var beacon = 360;
    c.far.answerLine = (line) {
      switch (line) {
        case 'get autoreply':
          return '> $autoReply, mode flood, private off, direct 0-hop, 3 hops, scope se-jkp, legacy on: #test-se-jkp (home) + legacy #test-jkg';
        case 'get mqtt.iata':
          return '> JKG';
        case 'get cmd':
          return rc ? '> $cmd, counter 12, mesh only' : 'Unknown command';
        case 'get cmd.pubkey':
          return '> $ownerKey, set via serial';
        case 'get relay':
          return '> $relay, forwarded 0, answered 0, refused 0, burst, 45.0 s airtime left, 0 floods today';
        case 'region client-default':
          return ' client-default is se-jkp';
        case 'region beacon':
          return ' beacon every $beacon min (0: off)';
      }
      if (line.startsWith('set autoreply ')) return 'OK - ${autoReply = line.substring(14)}';
      if (line.startsWith('set cmd ')) return 'OK';
      if (line.startsWith('set relay ')) {
        relay = line.substring(10);
        return 'OK';
      }
      if (line.startsWith('region beacon ')) {
        beacon = int.parse(line.substring(14));
        return ' beacon every $beacon min (0: off)';
      }
      return plain(line);
    };
  });
  for (var round = 0; round < 30 && !card.far.lines.contains('region beacon'); round++) {
    await changed(tester);
  }
  await changed(tester);
  return card;
}

void main() {
  setUpAll(loadFonts);

  group('the words', () {
    test('the release, candidate and flavours from ver', () {
      expect(LouFirmware.parse('v1.19.0-lou-23rc2')!.words, 'lou-23 · rc2');
      expect(LouFirmware.parse('v1.19.0-lou-22')!.words, 'lou-22');
      expect(LouFirmware.parse('v1.19.0-lou-22-2859468a')!.words, 'lou-22', reason: 'a commit is no flavour');
      expect(LouFirmware.parse('v1.18.0-lou-16-arrc-observer-7f153bc')!.words, 'lou-16 · ar rc');
      expect(LouFirmware.parse('v1.19.0'), isNull);
      expect(LouFirmware.parse('lou-23-rc'), isNull, reason: 'no -lou-');
    });

    // Each lineage builds its own repository (MeshCore-lou-core, -observer, -gdpr) with the same lou-NN.
    test('the release and flavours from every lineage', () {
      expect(LouFirmware.parse('v1.19.0-lou-24rc5-asarrc-0123456')!.words, 'lou-24 · rc5 · as ar rc', reason: 'core');
      expect(LouFirmware.parse('v1.19.0-lou-24-ar-observer-24b0b17')!.words, 'lou-24 · ar', reason: 'Observer');
      expect(LouFirmware.parse('v1.19.0-lou-24rc5-asarrc-observer-beta-24b0b17')!.words, 'lou-24 · rc5 · as ar rc',
          reason: 'Observer with a channel tag');
      expect(LouFirmware.parse('v1.19.0-lou-24rc5-asarrc-observer-a1b2c3d')!.words, 'lou-24 · rc5 · as ar rc',
          reason: 'gdpr today says -observer');
      expect(LouFirmware.parse('v1.19.0-lou-25-arrc-gdpr-a1b2c3d')!.words, 'lou-25 · ar rc', reason: 'gdpr later says -gdpr');
      expect(LouFirmware.parse('v1.19.0-lou-25-gdpr-a1b2c3d')!.words, 'lou-25', reason: 'gdpr without flavours');
    });

    test('the owner key and the channels', () {
      expect(ownerKeyIn('> $ownerKey, set via serial'), ownerKey);
      expect(ownerKeyWords(ownerKey), '<a1c3e590…4b7d21f0>');
      expect(ownerKeyWords('a1c3e590'), '<a1c3e590…>');
      expect(ownerKeyIn('> (not set)'), isNull);
      expect(autoReplyChannels('> on, scope se-jkp, legacy on: #test-se-jkp (home) + legacy #test-jkg'), '#test-se-jkp and #test-jkg');
      expect(autoReplyChannels('> off, legacy off: no channel - set region home'), isNull);
    });
  });

  testWidgets('a lou repeater: its release, auto-reply, remote control, the owner key, relay, auto-scope', (tester) async {
    await openLou(tester);
    expect(text(tester, 'lou-what'), 'lou-23 · rc2. Settings that only lou firmware has.');
    expect(text(tester, 'lou-iata'), 'JKG');
    expect(text(tester, 'lou-channels'), 'Answers on #test-se-jkp and #test-jkg.');
    expect(find.text('<a1c3e590…4b7d21f0>'), findsOneWidget);
    expect(find.text('Own'), findsOneWidget);
    expect(text(tester, 'lou-scope'), 'se-jkp');
    expect(find.text('Every 6 h'), findsOneWidget);
  });

  testWidgets('with the phone\'s text set large, the owner key goes under its label', (tester) async {
    await openLou(tester, textScale: 1.5);
    tester.view.physicalSize = const Size(360, 844);
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('lou-owner-key')));
    expect(tester.takeException(), isNull);
    final label = tester.getRect(find.text('Owner key'));
    expect(label.height, lessThan(60), reason: 'on one line, not a letter to each');
    expect(tester.getRect(find.text('<a1c3e590…4b7d21f0>')).top, greaterThanOrEqualTo(label.bottom));
  });

  testWidgets('a stock repeater shows no lou part and is asked none of its commands', (tester) async {
    final card = await openLou(tester, version: 'v1.19.0');
    expect(find.byKey(const Key('lou-what')), findsNothing);
    expect(card.far.lines, isNot(contains('get autoreply')));
    expect(card.far.lines, isNot(contains('get cmd')));
  });

  testWidgets('a flavour without remote control shows no part of it', (tester) async {
    final card = await openLou(tester, rc: false);
    expect(find.byKey(const Key('lou-cmd')), findsNothing);
    expect(find.byKey(const Key('lou-owner-key')), findsNothing);
    expect(card.far.lines, isNot(contains('get cmd.pubkey')));
    expect(find.byKey(const Key('lou-autoreply')), findsOneWidget);
  });

  testWidgets('the owner key is read only: a tap says why, and nothing is sent', (tester) async {
    final card = await openLou(tester);
    final sent = card.far.lines.length;
    await tapVisible(tester, find.byKey(const Key('lou-owner-key')));
    expect(find.text('Owner key: read only'), findsOneWidget);
    expect(find.textContaining('Change it over USB.'), findsOneWidget);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_lou_key_light.png'));
    await tester.tap(find.text('OK'));
    await changed(tester);
    expect(card.far.lines.length, sent);
  });

  testWidgets('the switches and menus send the lou commands', (tester) async {
    final card = await openLou(tester);
    await tapVisible(tester, find.byKey(const Key('lou-autoreply')));
    expect(card.far.lines.last, 'set autoreply off');
    await tapVisible(tester, find.byKey(const Key('lou-cmd')));
    expect(card.far.lines.last, 'set cmd off');
    await tapVisible(tester, find.byKey(const Key('lou-relay')));
    await tester.tap(find.text('Off').last);
    await changed(tester);
    expect(card.far.lines.last, 'set relay off');
    await tapVisible(tester, find.byKey(const Key('lou-beacon')));
    await tester.tap(find.text('Every 12 h').last);
    await changed(tester);
    expect(card.far.lines.last, 'region beacon 720');
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how the lou part looks, ${mode.name}', (tester) async {
      await openLou(tester, mode: mode);
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('lou-what'))), alignment: 0.05);
      await changed(tester);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_lou_${mode.name}.png'));
    });
  }
}
