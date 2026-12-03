import 'package:flutter/material.dart';

import '../theme/stafett_theme.dart';

final RegExp _between = RegExp(r'[\s\-_./]+');
final RegExp _digit = RegExp(r'\d');

bool _isLetter(String character) => character.toLowerCase() != character.toUpperCase();

/// The letters that stand for [name] in a round picture: the first letters of its first two words,
/// in capitals.
///
/// A word is a part between spaces, hyphens, underscores, dots and slashes that starts with a
/// letter, has a small letter in it and no digit. So "Tall-7 Mobile" gives "TM", and
/// "SE-XXX-Hill-1A2B" gives "H": the parts in capitals and digits are the same for everybody nearby,
/// or say nothing, and tell nobody apart. A name with no such word gives the first character of its
/// first part, which may be a digit or an emoji. An empty name gives nothing.
String initialsOf(String name) {
  final parts = [
    for (final part in name.split(_between))
      if (part.isNotEmpty) part,
  ];
  if (parts.isEmpty) return '';
  final words = [
    for (final part in parts)
      if (_isLetter(part.characters.first) && part != part.toUpperCase() && !_digit.hasMatch(part)) part,
  ];
  if (words.isEmpty) return parts.first.characters.first.toUpperCase();
  return words.take(2).map((word) => word.characters.first.toUpperCase()).join();
}

/// Which of [tones] colours [name] gets: the same one every time, on every phone. The name is taken
/// as it is written, so "Hill" and "hill" may differ.
int senderTone(String name, int tones) {
  var hash = 0;
  for (final unit in name.codeUnits) {
    hash = (hash * 131 + unit) & 0x3FFFFFFF;
  }
  return hash % tones;
}

/// The colour of [name] in the set of the theme in use.
Color senderColor(BuildContext context, String name) {
  final senders = StafettColors.of(context).senders;
  return senders[senderTone(name, senders.length)];
}

/// A round picture for a person or a channel, since nobody on the radio has a photo: the person's
/// initials on the colour their name gets, or "#" for a channel. A screen reader passes it by; the
/// name stands beside it.
class SenderPicture extends StatelessWidget {
  const SenderPicture({super.key, required this.name, this.size = Shape.picture, this.channel = false});

  final String name;
  final double size;

  /// A channel's picture: "#" on the quiet tone, whatever the name.
  final bool channel;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final letters = channel ? '#' : initialsOf(name);
    final on = channel ? colors.ink : colors.paper;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: channel ? colors.bubbleTheirs : senderColor(context, name),
          shape: BoxShape.circle,
        ),
        child: letters.isEmpty
            ? Icon(Icons.person, size: size * 0.6, color: on)
            : Text(
                letters,
                maxLines: 1,
                overflow: TextOverflow.clip,
                softWrap: false,
                // The circle does not grow with the phone's text size, so the letters do not either.
                textScaler: TextScaler.noScaling,
                style: StafettType.small.copyWith(
                  fontSize: size * 0.4,
                  height: 1,
                  fontWeight: StafettType.bold,
                  color: on,
                ),
              ),
      ),
    );
  }
}
