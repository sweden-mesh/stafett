import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/repeater_commands.dart';
import 'package:stafett/src/radio/preset.dart';
import 'package:stafett/src/ui/screens/repeater_advanced.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import 'my_radio_service_test.dart' show changed, text;
import 'repeater_card_test.dart';
import 'repeater_controls_test.dart' show openControls, tapVisible;
import 'support.dart';

Future<CardRig> openAdvanced(WidgetTester tester, {double textScale = 1}) async {
  final card = await openControls(tester, textScale: textScale);
  await tapVisible(tester, find.byKey(const Key('adv-fold')));
  for (var round = 0; round < 30 && !card.far.lines.contains('get advert.interval'); round++) {
    await changed(tester);
  }
  await changed(tester);
  return card;
}

/// Advanced on the owner's card, and the command line (NEWCOMER-APP-27, answer 3; mockups 13-14).
void main() {
  setUpAll(loadFonts);

  group('the words', () {
    test('get radio', () {
      expect(radioIn('> 869.618,62.500,8,8'), europeNarrow);
      expect(radioIn('Unknown command'), isNull);
      expect(radioIn('> 869.618,62.500,8'), isNull);
    });

    test('refused: the private key, erase, firmware updates, a route mark size other than 1 or 2', () {
      expect(refusal('get prv.key'), RepeaterRefusal.privateKey);
      expect(refusal('set prv.key 00'), RepeaterRefusal.privateKey);
      expect(refusal('erase'), RepeaterRefusal.erase);
      expect(refusal('start ota'), RepeaterRefusal.firmware);
      expect(refusal('set path.hash.mode 0'), RepeaterRefusal.pathHash);
      expect(refusal('set path.hash.mode 3'), RepeaterRefusal.pathHash);
      expect(refusal('set path.hash.mode'), RepeaterRefusal.pathHash);
      expect(refusal('set path.hash.mode 1'), isNull);
      expect(refusal('set path.hash.mode 2'), isNull);
      expect(refusal('get path.hash.mode'), isNull);
      expect(refusal('get af'), isNull);
    });

    test('the search finds by command and by what it does, and offers nothing refused', () {
      expect(commandsMatching('delay').map((c) => c.line), containsAll(['get txdelay', 'set txdelay <factor>', 'get rxdelay', 'set direct.txdelay <factor>']));
      expect(commandsMatching('collisions').map((c) => c.line), ['set txdelay <factor>']);
      for (final command in repeaterCommands) {
        final example = command.line.replaceAll(RegExp(r'<[^>]*>'), '2').split('|').first;
        expect(refusal(example), isNull, reason: command.line);
      }
      expect(repeaterCommands.where((c) => c.line.contains('prv.key') || c.line.contains('erase') || c.line.contains('ota')), isEmpty);
    });
  });

  testWidgets('opened: the settings read with get, the preset by name, and the route mark size', (tester) async {
    final card = await openAdvanced(tester);
    expect(card.far.lines, containsAll(['get radio', 'get tx', 'get flood.max', 'get flood.max.advert', 'get flood.max.unscoped', 'get path.hash.mode', 'get repeat', 'get advert.interval']));
    expect(text(tester, 'adv-preset'), 'EU/UK (Narrow)');
    expect(find.text('3 bytes · default'), findsOneWidget);
    expect(find.text('Every 4 h'), findsOneWidget);
  });

  testWidgets('at twice the text size there is room for the transmit power beside its unit', (tester) async {
    await openAdvanced(tester, textScale: 2);
    final number = find.descendant(of: find.byKey(const Key('adv-tx')), matching: find.byType(EditableText));
    await tester.ensureVisible(number);
    expect(tester.getSize(number).width, greaterThan(40), reason: 'two digits');
    expect(tester.getRect(find.text('Transmit power')).bottom, lessThan(tester.getRect(number).top), reason: 'the words have the width');
  });

  testWidgets('a hop limit is sent with set when submitted', (tester) async {
    final card = await openAdvanced(tester);
    await tester.ensureVisible(find.byKey(const Key('adv-flood.max.unscoped')));
    await tester.enterText(find.byKey(const Key('adv-flood.max.unscoped')), '12');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await changed(tester);
    expect(card.far.lines.last, 'set flood.max.unscoped 12');
    expect(find.byKey(const Key('adv-flood.max.unscoped-note')), findsOneWidget);
  });

  testWidgets('route mark size offers only 2 and 3 bytes', (tester) async {
    final card = await openAdvanced(tester);
    await tapVisible(tester, find.byKey(const Key('adv-path.hash.mode')));
    expect(find.text('2 bytes'), findsWidgets);
    expect(find.text('1 byte'), findsNothing);
    await tester.tap(find.text('2 bytes').last);
    await changed(tester);
    expect(card.far.lines.last, 'set path.hash.mode 1');
  });

  testWidgets('passing messages on asks before it goes off; Keep it on sends nothing', (tester) async {
    final card = await openAdvanced(tester);
    final before = card.far.lines.length;
    await tapVisible(tester, find.byKey(const Key('adv-repeat')));
    expect(find.text('Stop passing messages on?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('repeat-keep')));
    await changed(tester);
    expect(card.far.lines.length, before);
    await tapVisible(tester, find.byKey(const Key('adv-repeat')));
    await tester.tap(find.byKey(const Key('repeat-off')));
    await changed(tester);
    expect(card.far.lines.last, 'set repeat off');
    expect(tester.widget<Switch>(find.byKey(const Key('adv-repeat'))).value, isFalse);
  });

  testWidgets('the command line: search, pick, send; a refused line is not sent', (tester) async {
    final card = await openAdvanced(tester);
    card.far.console['get rxdelay'] = '> 0';
    await tapVisible(tester, find.byKey(const Key('adv-command-line')));
    await tester.enterText(find.byKey(const Key('cli-line')), 'delay');
    await tester.pump();
    expect(find.text('Commands with “delay”'), findsOneWidget);
    expect(find.byKey(const Key('cli-found-get txdelay')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('cli-line')), 'rxdelay');
    await tester.pump();
    await tester.tap(find.byKey(const Key('cli-found-get rxdelay')));
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const Key('cli-line'))).controller!.text, 'get rxdelay');
    await tester.tap(find.byKey(const Key('cli-send')));
    await changed(tester);
    expect(card.far.lines.last, 'get rxdelay');
    expect(find.text('> 0'), findsOneWidget);
    final sent = card.far.lines.length;
    await tester.enterText(find.byKey(const Key('cli-line')), 'set path.hash.mode 0');
    await tester.pump();
    await tester.tap(find.byKey(const Key('cli-send')));
    await changed(tester);
    expect(card.far.lines.length, sent);
    expect(find.textContaining('Not sent. Route marks are 2 or 3 bytes'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('cli-line')), 'get prv.key');
    await tester.pump();
    await tester.tap(find.byKey(const Key('cli-send')));
    await changed(tester);
    expect(card.far.lines.length, sent);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_command_line_light.png'));
  });

  testWidgets('how Advanced looks', (tester) async {
    await openAdvanced(tester);
    await Scrollable.ensureVisible(tester.element(find.byKey(const Key('adv-fold'))), alignment: 0.05);
    await changed(tester);
    await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_advanced_light.png'));
  });
}
