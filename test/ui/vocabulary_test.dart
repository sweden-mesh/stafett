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
