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

/// A round picture for a person or a group, since nobody on the radio has a photo: the person's
/// initials on the colour their name gets, or two people drawn on the quiet tone for a group (what
/// the radio calls a channel). A screen reader passes it by; the name stands beside it.
///
/// A group's picture has no "#": a hashtag group has one in its name already, and a group with a
/// key of its own has none at all. The drawing says "several people" for both.
class SenderPicture extends StatelessWidget {
  const SenderPicture({super.key, required this.name, this.size = Shape.picture, this.channel = false});

  final String name;
  final double size;

  /// A group's picture: two people on the quiet tone, whatever the name.
  final bool channel;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final letters = channel ? '' : initialsOf(name);
    final on = channel ? colors.ink : colors.paper;
    final tone = channel ? colors.bubbleTheirs : senderColor(context, name);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
        child: channel
            ? CustomPaint(
                key: const Key('group-mark'),
                size: Size.square(size * 0.6),
                painter: GroupMarkPainter(color: on, behind: tone),
              )
            : letters.isEmpty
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

/// Two people, one a little behind the other: a head and shoulders each, filled, on a grid of 24.
/// The one in front has a rim in the colour behind it, so the two stay apart at any size.
class GroupMarkPainter extends CustomPainter {
  const GroupMarkPainter({required this.color, required this.behind});

  final Color color;
  final Color behind;

  static Path _person(Offset head, double headRadius, Rect shoulders) => Path()
    ..addOval(Rect.fromCircle(center: head, radius: headRadius))
    ..addRRect(
      RRect.fromRectAndCorners(
        shoulders,
        topLeft: Radius.circular(shoulders.width / 2),
        topRight: Radius.circular(shoulders.width / 2),
        bottomLeft: const Radius.circular(1),
        bottomRight: const Radius.circular(1),
      ),
    );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final fill = Paint()..color = color;
    final back = _person(const Offset(16.5, 8), 3, const Rect.fromLTRB(11.5, 12.5, 21.5, 18));
    final front = _person(const Offset(9, 8.5), 3.75, const Rect.fromLTRB(2.5, 13.5, 15.5, 20));
    canvas.drawPath(back, fill);
    canvas.drawPath(
      front,
      Paint()
        ..color = behind
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawPath(front, fill);
  }

  @override
  bool shouldRepaint(GroupMarkPainter old) => old.color != color || old.behind != behind;
}
