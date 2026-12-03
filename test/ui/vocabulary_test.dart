import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/ui/widgets/delivery_mark.dart';

/// One part of the strings class: the comment that starts it, and the sentences in it.
class Part {
  Part(this.head);

  final String head;
  final List<String> sentences = [];
}

/// The sentences of the strings class, by part. A part starts at a line comment at the class's own
/// indent; what stands in quotes on the code lines after it are its sentences, with the names the
/// code puts in (`$name`, `${...}`) taken out.
List<Part> partsOf(String source) {
  final parts = [Part('the start')];
  for (final line in source.split('\n')) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('///')) continue;
    if (line.startsWith('  // ')) {
      parts.add(Part(trimmed));
      continue;
    }
    if (trimmed.startsWith('//') || trimmed.startsWith('import ')) continue;
    final code = line.replaceAll(r"\'", '’').replaceAll(RegExp(r'\$\{[^}]*\}'), '').replaceAll(RegExp(r'\$\w+'), '');
    final pieces = code.split("'");
    for (var i = 1; i < pieces.length; i += 2) {
      parts.last.sentences.add(pieces[i]);
    }
  }
  return parts;
}

/// What the phone itself calls things, and the product's own name: not this app's words to change.
String withoutThePhonesWords(String sentence) => sentence
    .replaceAll('MeshCore', '')
    .replaceAll('nearby devices', '')
    .replaceAll('Nearby devices', '')
    .replaceAll('Forget or Unpair', '');

void main() {
  final parts = partsOf(File('lib/src/ui/strings.dart').readAsStringSync());

  test('the strings class is read: it has its parts and some hundred sentences', () {
    expect(parts.length, greaterThan(20));
    expect(parts.expand((part) => part.sentences).length, greaterThan(150));
    expect(parts.where((part) => part.head.contains('Advanced')), hasLength(1));
    expect(parts.where((part) => part.head.contains('About this radio')), hasLength(1));
    final all = parts.expand((part) => part.sentences).toList();
    expect(all, contains('Connect your radio'));
    expect(all, contains('Region'));
  });

  test('no sentence anywhere has a radio person\'s word, or a second word for the same thing', () {
    // The radio is "radio", a channel is a "group", a repeater is a "radio nearby that passes
    // messages on", a contact is a "person", and what the person does to a radio is "connect".
    const never = [
      'repeater', 'preset', 'flood', 'advert', 'scope', 'mesh', 'node', 'companion', 'contact', 'channel',
      'pair', 'device', 'android', 'bond', 'gatt', 'lora', 'packet', 'peer',
    ];
    for (final part in parts) {
      for (final sentence in part.sentences) {
        final said = withoutThePhonesWords(sentence).toLowerCase();
        for (final word in never) {
          expect(said.contains(word), isFalse, reason: '"$word" in "$sentence" (${part.head})');
        }
      }
    }
  });

  test('"region" is said in the Advanced part only, and "firmware" in About this radio only', () {
    for (final part in parts) {
      for (final sentence in part.sentences) {
        final said = sentence.toLowerCase();
        if (!part.head.contains('Advanced')) {
          expect(said.contains('region'), isFalse, reason: '"region" in "$sentence" (${part.head})');
        }
        if (!part.head.contains('About this radio')) {
          expect(said.contains('firmware'), isFalse, reason: '"firmware" in "$sentence" (${part.head})');
        }
      }
    }
  });

  // Round 5: what a first-time reader met on a normal screen and did not know. "About this radio" is
  // inside "Advanced" now (a widget test holds it there), so its words are off the normal screens.
  test('"model", "radio settings" and the public key are said in About this radio and Advanced only', () {
    for (final part in parts) {
      if (part.head.contains('About this radio') || part.head.contains('Advanced')) continue;
      for (final sentence in part.sentences) {
        final said = sentence.toLowerCase();
        for (final word in ['model', 'radio settings', 'public key', 'public address']) {
          expect(said.contains(word), isFalse, reason: '"$word" in "$sentence" (${part.head})');
        }
      }
    }
  });

  test('the units of the radio settings are written in one place, behind "Details" and in About this radio', () {
    final withUnits = [
      for (final part in parts)
        for (final sentence in part.sentences)
          if (sentence.contains('MHz') || sentence.contains('kHz') || RegExp(r'\bSF|\bCR').hasMatch(sentence)) sentence,
    ];
    expect(withUnits, hasLength(1), reason: 'the one function that writes the four numbers');
  });

  test('no sentence uses the words the first-time reader stumbled on', () {
    // "did not take" (take what?), "heard yet" (read as a failure), "more." with nothing counted
    // ("Room for 17 more." of what?), "PIN" outside the first run.
    for (final part in parts) {
      for (final sentence in part.sentences) {
        final said = sentence.toLowerCase();
        for (final words in ['did not take', 'heard yet', ' more.']) {
          if (words == ' more.' && said == 'no room for more.') continue;
          expect(said.contains(words), isFalse, reason: '"$words" in "$sentence" (${part.head})');
        }
        if (!part.head.contains('first run')) {
          expect(sentence.contains('PIN'), isFalse, reason: '"PIN" in "$sentence" (${part.head})');
        }
      }
    }
  });

  test('"Licences" is in the list\'s menu, with "More", and not in a part of "My radio"', () {
    final withIt = parts.where((part) => part.sentences.contains('Licences')).toList();
    expect(withIt, hasLength(1));
    expect(withIt.single.sentences, contains('More'));
    expect(withIt.single.head.contains('My radio'), isFalse);
  });

  test('the check itself sees a word when one is there', () {
    final seen = partsOf("  // A part.\n  static const a = 'The repeater\\'s region';\n  /// 'not this'\n  static String b(String node) => 'To \$node and \${node}s';");
    expect(seen.last.head, '// A part.');
    expect(seen.last.sentences, ['The repeater’s region', 'To  and s']);
    expect(withoutThePhonesWords('a MeshCore radio, Nearby devices, Forget or Unpair'), 'a  radio, , ');
  });

  test('the words of the ticks have none of them either', () {
    for (final state in DeliveryState.values) {
      for (final repeats in [0, 1, 3]) {
        final said = deliveryWords(state, repeats: repeats).toLowerCase();
        for (final word in ['repeater', 'node', 'mesh', 'flood', 'confirm']) {
          expect(said.contains(word), isFalse, reason: '$word in $said');
        }
      }
    }
  });
}
