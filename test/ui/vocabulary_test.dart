import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/ui/widgets/delivery_mark.dart';

/// One part of the English file: the line that starts it, and the sentences in it.
class Part {
  Part(this.head);

  final String head;
  final List<String> sentences = [];
}

/// The forms of one message of the file, with the names the code puts in (`{name}`) taken out. A
/// message that counts (`{n, plural, one{...} other{...}}`) or chooses (`select`) has one form for
/// each of its choices.
List<String> formsOf(String message) {
  var at = 0;
  List<String> read() {
    var forms = [''];
    while (at < message.length && message[at] != '}') {
      if (message[at] != '{') {
        forms = [for (final form in forms) form + message[at]];
        at++;
        continue;
      }
      final end = message.indexOf(RegExp('[,}]'), at);
      if (message[end] == '}') {
        // A name alone: left out.
        at = end + 1;
        continue;
      }
      // "{name, plural, " and then the choices, each "word{message}".
      at = message.indexOf(',', end + 1) + 1;
      final choices = <String>[];
      while (message[at] != '}') {
        if (message[at] == '{') {
          at++;
          choices.addAll(read());
          at++;
        } else {
          at++;
        }
      }
      at++;
      forms = [for (final form in forms) for (final choice in choices) form + choice];
    }
    return forms;
  }

  return read();
}

/// The sentences of the English file, by part. A part starts at a line named `@@x-part-...`, whose
/// words say what the part is; the messages after it are its sentences. The notes on a message
/// (`@name`) are no sentences.
List<Part> partsOf(String arb) {
  final parts = [Part('the start')];
  for (final MapEntry(:key, :value) in (jsonDecode(arb) as Map<String, dynamic>).entries) {
    if (key.startsWith('@@x-part-')) {
      parts.add(Part(value as String));
    } else if (!key.startsWith('@')) {
      parts.last.sentences.addAll(formsOf(value as String));
    }
  }
  return parts;
}

/// What the phone itself calls things, and the product's own name: not this app's words to change.
/// One sentence gives MeshCore's word for what the button does, for a person who looks for it under
/// that name (a beta tester found it once and never again, NEWCOMER-APP-73).
String withoutThePhonesWords(String sentence) => sentence
    .replaceAll('MeshCore calls this an advert.', '')
    .replaceAll('MeshCore', '')
    .replaceAll('nearby devices', '')
    .replaceAll('Nearby devices', '')
    .replaceAll('Forget or Unpair', '');

/// The Repeaters tab and remote control (NEWCOMER-APP-27): read by a repeater's owner, who knows the
/// radio words, so the words kept from everyone else are let in there, and there only.
bool forOwners(Part part) => part.head.contains('Repeaters tab and remote control');

void main() {
  final parts = partsOf(File('lib/l10n/app_en.arb').readAsStringSync());

  test('the English file is read: it has its parts and some hundred sentences', () {
    expect(parts.length, greaterThan(20));
    expect(parts.expand((part) => part.sentences).length, greaterThan(150));
    expect(parts.where((part) => part.head.contains('Advanced')), hasLength(1));
    expect(parts.where((part) => part.head.contains('About this radio')), hasLength(1));
    final all = parts.expand((part) => part.sentences).toList();
    expect(all, contains('Connect your radio'));
    expect(all, contains('Region'));
  });

  test('the part for repeater owners is there, and is the one part the radio words are let into', () {
    expect(parts.where(forOwners), hasLength(1));
    expect(parts.where(forOwners).single.sentences, contains('Repeaters'));
  });

  test('no sentence anywhere has a radio person\'s word, or a second word for the same thing', () {
    // The radio is "radio", a channel is a "group", a repeater is a "relay", a contact is a
    // "person", and what the person does to a radio is "connect".
    const never = [
      'repeater', 'preset', 'flood', 'advert', 'scope', 'mesh', 'node', 'companion', 'contact', 'channel',
      'pair', 'device', 'android', 'bond', 'gatt', 'lora', 'packet', 'peer',
    ];
    for (final part in parts) {
      if (forOwners(part)) continue;
      for (final sentence in part.sentences) {
        final said = withoutThePhonesWords(sentence).toLowerCase();
        for (final word in never) {
          expect(said.contains(word), isFalse, reason: '"$word" in "$sentence" (${part.head})');
        }
      }
    }
  });

  // A beta tester: "det kanske inte är så bra att blanda begreppen när du även kallar repeaters för
  // 'nearby radios'" (NEWCOMER-APP-45). A radio is a person's own; what passes messages on is a relay.
  test('what passes messages on is a relay, never a radio', () {
    final passing = RegExp(r'(radios|other radio|another radio|no radio|radio nearby)\b[^.]*\bpass');
    var relays = 0;
    for (final part in parts) {
      if (forOwners(part)) continue;
      for (final sentence in part.sentences) {
        final said = sentence.toLowerCase();
        expect(passing.hasMatch(said), isFalse, reason: '"$sentence" (${part.head})');
        if (said.contains('relay')) relays++;
      }
    }
    expect(relays, greaterThan(20), reason: 'the header, the status, Settings, the ticks and the way of a message say it');
  });

  // A group's own region is chosen in its menu (operator 2026-12-19, NEWCOMER-APP-15): that part says
  // "region" too.
  test('"region" is said in the Advanced part and a group\'s region only, and "firmware" in About this radio only', () {
    expect(parts.where((part) => part.head.contains('Region for this group')), hasLength(1));
    for (final part in parts) {
      if (forOwners(part)) continue;
      for (final sentence in part.sentences) {
        final said = sentence.toLowerCase();
        if (!part.head.contains('Advanced') && !part.head.contains('Region for this group')) {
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
      if (part.head.contains('About this radio') || part.head.contains('Advanced') || forOwners(part)) continue;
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

  test('"Licences" is in the list\'s menu, with "More", and not in a part of "Settings"', () {
    final withIt = parts.where((part) => part.sentences.contains('Licences')).toList();
    expect(withIt, hasLength(1));
    expect(withIt.single.sentences, contains('More'));
    expect(withIt.single.head.contains('Settings'), isFalse);
  });

  test('the check itself sees a word when one is there', () {
    final seen = partsOf(
      '{"@@locale": "en", "a": "before", "@@x-part-one": "A part.", "b": "The repeater\'s region", '
      '"@b": {"description": "not this"}, "c": "To {node} and {node}s", '
      '"d": "{n, plural, =0{No node} one{{n} node of {all}} other{{n} nodes}} heard"}',
    );
    expect(seen.first.sentences, ['before']);
    expect(seen.last.head, 'A part.');
    expect(seen.last.sentences, ['The repeater\'s region', 'To  and s', 'No node heard', ' node of  heard', ' nodes heard']);
    expect(formsOf('{code, select, SE{Sweden} other{{code}}}'), ['Sweden', '']);
    expect(withoutThePhonesWords('a MeshCore radio, Nearby devices, Forget or Unpair'), 'a  radio, , ');
  });

  test('the words of the ticks have none of them either', () {
    for (final state in DeliveryState.values) {
      for (final group in [false, true]) {
        final said = deliveryWords(state, group: group).toLowerCase();
        for (final word in ['repeater', 'node', 'mesh', 'flood', 'confirm']) {
          expect(said.contains(word), isFalse, reason: '$word in $said');
        }
      }
    }
  });
}
