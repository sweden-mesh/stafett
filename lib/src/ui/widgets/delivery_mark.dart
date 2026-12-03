import 'package:flutter/material.dart';

import '../../radio/outbox.dart';
import '../theme/stafett_theme.dart';

/// What the mark of [state] says, in words. The same words are shown beside the mark and read by a
/// screen reader. [repeats] is the number of other radios heard passing a channel message on; 0
/// when it is not counted.
String deliveryWords(DeliveryState state, {int repeats = 0}) => switch (state) {
  DeliveryState.sending => 'Sending',
  DeliveryState.sent => 'Sent',
  DeliveryState.repeated => switch (repeats) {
    0 => 'Passed on',
    1 => 'Passed on by 1 radio',
    _ => 'Passed on by $repeats radios',
  },
  DeliveryState.delivered => 'Delivered',
  DeliveryState.notConfirmed => 'May not have arrived',
  DeliveryState.failed => 'Not sent',
};

/// How far one of your messages got, drawn as the ticks every chat app has taught, and said in words.
///
/// The drawing, by state:
/// - sending: a clock. It has not left yet;
/// - sent: one tick. Your radio sent it;
/// - passed on (a channel message) and delivered (a direct one): two ticks. A conversation has only
///   one of the two, so they share the drawing and differ in the words;
/// - may not have arrived: one tick and a question mark. It went out, and nothing was heard after it;
/// - not sent: a filled disc with an exclamation mark cut out of it.
///
/// The drawings differ in shape, so the mark reads without colour. With [showWords] the words stand
/// beside it; without, they are still the screen reader's label.
class DeliveryMark extends StatelessWidget {
  const DeliveryMark({super.key, required this.state, this.repeats = 0, this.showWords = true, this.color});

  final DeliveryState state;
  final int repeats;
  final bool showWords;

  /// The colour of the drawing and the words where the mark does not stand on the paper, such as in
  /// a message bubble. Null gives the state's own: muted while waiting and for "may not have
  /// arrived", ink when it got somewhere, the warning for "not sent" only.
  final Color? color;

  /// The height of the drawing at the normal text size. It grows with the phone's text size.
  static const double height = 16;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final words = deliveryWords(state, repeats: repeats);
    final (own, style) = switch (state) {
      DeliveryState.sending || DeliveryState.sent => (colors.markWaiting, StafettType.meta),
      DeliveryState.repeated || DeliveryState.delivered => (colors.markDone, StafettType.meta),
      // Not a fault: the message went out, and may have arrived. Quiet, and told by its drawing.
      DeliveryState.notConfirmed => (colors.markUnsure, StafettType.meta),
      DeliveryState.failed => (colors.markProblem, StafettType.metaBold),
    };
    final color = this.color ?? own;
    final unit = MediaQuery.textScalerOf(context).scale(height) / height;
    return Semantics(
      label: words,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(
              size: Size(_widthOf(state) * unit, height * unit),
              painter: _TickPainter(state, color),
            ),
            if (showWords) ...[
              const SizedBox(width: Space.s),
              Text(words, style: style.copyWith(color: color)),
            ],
          ],
        ),
      ),
    );
  }
}

// The drawing is laid out on a 16-high grid, in lines 2 wide with round ends. A tick is 14 wide:
// a short arm down to the right, then an arm three times as long up, so that two of them do not
// read as a zigzag. The second tick stands 10 to the right of the first, clear of it, so that two
// are counted at a glance. The ring of the clock and the disc of
// "not sent" are 16 across.
const double _stroke = 2;
const double _tick = 14;
const double _second = 10;
const double _ring = 16;
const double _gap = 2;
const double _question = 7;

double _widthOf(DeliveryState state) => switch (state) {
  DeliveryState.sending || DeliveryState.failed => _ring,
  DeliveryState.sent => _tick,
  DeliveryState.repeated || DeliveryState.delivered => _second + _tick,
  DeliveryState.notConfirmed => _tick + _gap + _question,
};

class _TickPainter extends CustomPainter {
  const _TickPainter(this.state, this.color);

  final DeliveryState state;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.height / DeliveryMark.height);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;

    void tick(double left) => canvas.drawPath(
      Path()
        ..moveTo(left + 1.5, 9)
        ..lineTo(left + 4.5, 12)
        ..lineTo(left + 12.5, 2.5),
      line,
    );
    void ring() => canvas.drawCircle(const Offset(_ring / 2, 8), 7, line);
    // A question mark with its hook's middle at [x]: a hook, and a dot under it.
    void question(double x) {
      canvas.drawPath(
        Path()
          ..moveTo(x - 2.5, 5.5)
          ..arcToPoint(Offset(x + 2.5, 5.5), radius: const Radius.circular(2.5))
          ..quadraticBezierTo(x + 2.5, 7.8, x, 9.5),
        line,
      );
      canvas.drawCircle(Offset(x, 12.75), _stroke / 2 + 0.25, fill);
    }

    switch (state) {
      case DeliveryState.sending:
        ring();
        canvas.drawPath(
          Path()
            ..moveTo(8, 4.5)
            ..lineTo(8, 8.5)
            ..lineTo(10.5, 10),
          line,
        );
      case DeliveryState.sent:
        tick(0);
      case DeliveryState.repeated || DeliveryState.delivered:
        tick(0);
        tick(_second);
      case DeliveryState.notConfirmed:
        tick(0);
        question(_tick + _gap + _question / 2);
      case DeliveryState.failed:
        // Filled, so that it is not taken for the clock at a glance: the mark is cut out of the disc.
        canvas.drawPath(
          Path.combine(
            PathOperation.difference,
            Path()..addOval(const Rect.fromLTWH(0, 0, _ring, _ring)),
            Path()
              ..addRRect(RRect.fromLTRBR(7, 3.5, 9, 9.5, const Radius.circular(1)))
              ..addOval(Rect.fromCircle(center: const Offset(8, 12), radius: 1.25)),
          ),
          fill,
        );
    }
  }

  @override
  bool shouldRepaint(_TickPainter old) => old.state != state || old.color != color;
}
