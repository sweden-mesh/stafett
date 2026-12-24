/// How a name in a group message is matched with the people the radio knows. A group message carries
/// only its sender's name, as the sender's radio had it when it was sent. No Flutter in it.
///
/// The rules:
/// - [sameName] is the form two names are compared in, on both sides: the letters written as one
///   character where a letter and its mark can be one ("a" + ring is "å"), the invisible format
///   characters left out (U+200B to U+200D, U+2060, U+FE0E, U+FE0F, U+FEFF), and the spaces at the
///   ends trimmed, with what is left of a cut last emoji ([wholeName]). Case counts: "ada" is not
///   "Ada". Only the Latin letters with the usual marks are joined, not all of Unicode's composition;
/// - [closeOneOf] is for when no name is the same: the one person whose name is the same after a
///   leading region part of the form `XX-YYY-` (two letters, a dash, two to four letters or digits,
///   a dash) is left out of both, or, for names of six letters or more, differs by one or two letters
///   ([editDistance]). Several such people, or none: null. It only suggests; nothing picks for the
///   person.
library;

import '../radio/device_info.dart';

/// The invisible characters left out of a name: zero width space, non-joiner and joiner, word
/// joiner, the two variation selectors, and the byte order mark.
const Set<int> invisible = {0x200B, 0x200C, 0x200D, 0x2060, 0xFE0E, 0xFE0F, 0xFEFF};

/// For each combining mark, the letters it joins with, followed by what they become.
const Map<int, (String, String)> _marks = {
  0x0300: ('AEIOUaeiou', 'ÀÈÌÒÙàèìòù'),
  0x0301: ('AEIOUYaeiouyCcNnSsZz', 'ÁÉÍÓÚÝáéíóúýĆćŃńŚśŹź'),
  0x0302: ('AEIOUaeiou', 'ÂÊÎÔÛâêîôû'),
  0x0303: ('ANOano', 'ÃÑÕãñõ'),
  0x0308: ('AEIOUaeiouy', 'ÄËÏÖÜäëïöüÿ'),
  0x030A: ('AaUu', 'ÅåŮů'),
  0x0327: ('Cc', 'Çç'),
  0x030C: ('CcSsZzRrEeNn', 'ČčŠšŽžŘřĚěŇň'),
};

/// [name] in the form names are compared in.
String sameName(String name) {
  final out = <int>[];
  for (final rune in wholeName(name).runes) {
    if (invisible.contains(rune)) continue;
    final mark = _marks[rune];
    if (mark != null && out.isNotEmpty) {
      final at = mark.$1.indexOf(String.fromCharCode(out.last));
      if (at >= 0) {
        out[out.length - 1] = mark.$2.codeUnitAt(at);
        continue;
      }
    }
    out.add(rune);
  }
  return String.fromCharCodes(out).trim();
}

/// A leading region part: "SE-JKP-", "SE-0680-".
final RegExp regionPart = RegExp(r'^[A-Za-z]{2}-[A-Za-z0-9]{2,4}-');

/// The shortest name, in letters, that may differ by a letter or two and still be suggested.
const int closeFrom = 6;

/// The most letters two close names may differ by.
const int mostApart = 2;

/// How many letters must be added, taken out or changed to make [a] into [b]. Letters are code
/// points, so a picture of two UTF-16 units is one.
int editDistance(String a, String b) {
  final x = a.runes.toList(), y = b.runes.toList();
  var before = List<int>.generate(y.length + 1, (j) => j);
  for (var i = 1; i <= x.length; i++) {
    final row = List<int>.filled(y.length + 1, i);
    for (var j = 1; j <= y.length; j++) {
      final change = before[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1);
      final add = row[j - 1] + 1, drop = before[j] + 1;
      row[j] = change < add ? (change < drop ? change : drop) : (add < drop ? add : drop);
    }
    before = row;
  }
  return before[y.length];
}

/// Whether [a] and [b], both in the form of [sameName] and not the same, are close.
bool isClose(String a, String b) {
  final shortA = a.replaceFirst(regionPart, ''), shortB = b.replaceFirst(regionPart, '');
  if (shortA.isNotEmpty && shortA == shortB) return true;
  if (a.runes.length < closeFrom || b.runes.length < closeFrom) return false;
  final apart = editDistance(a, b);
  return apart >= 1 && apart <= mostApart;
}

/// The one of [names] that is close to [name], as its place in [names]; null when none is or when
/// several are.
int? closeOneOf(String name, List<String> names) {
  final wanted = sameName(name);
  int? found;
  for (final (i, other) in names.indexed) {
    final theirs = sameName(other);
    if (theirs == wanted || !isClose(wanted, theirs)) continue;
    if (found != null) return null;
    found = i;
  }
  return found;
}
