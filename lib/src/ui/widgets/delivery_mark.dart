import 'package:flutter/material.dart';

import '../../radio/outbox.dart';
import '../theme/stafett_theme.dart';

/// What the mark of [state] says, in words. The same words are shown beside the mark and read by a
/// screen reader. [repeats] is the number of repeaters heard passing a channel message on; 0 when
/// it is not counted.
String deliveryWords(DeliveryState state, {int repeats = 0}) => switch (state) {
  DeliveryState.sending => 'Sending',
  DeliveryState.sent => 'Sent',
  DeliveryState.repeated => switch (repeats) {
    0 => 'Passed on by a repeater',
    1 => 'Passed on by 1 repeater',
    _ => 'Passed on by $repeats repeaters',
  },
  DeliveryState.delivered => 'Delivered',
  DeliveryState.notConfirmed => 'Not confirmed',
  DeliveryState.failed => 'Not sent',
};

/// How far one of your messages got, drawn as a relay baton and said in words.
///
/// The drawing, by state:
/// - sending: one hollow bar. The baton is still in your hand;
/// - sent: one filled bar. Your radio sent it;
/// - repeated: two filled bars. A repeater took it over;
/// - delivered: one long bar that ends at a post. It is at the other end;
/// - not confirmed: one filled bar and two dots. It went out, and nothing was heard after it;
/// - not sent: one hollow bar struck through.
///
/// No two states share a shape, so the mark reads without colour. With [showWords] the words stand
/// beside it; without, they are still the screen reader's label.
class DeliveryMark extends StatelessWidget {
  const DeliveryMark({super.key, required this.state, this.repeats = 0, this.showWords = true});

  final DeliveryState state;
  final int repeats;
  final bool showWords;

  /// The height of the drawing at the normal text size. It grows with the phone's text size.
  static const double height = 16;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final words = deliveryWords(state, repeats: repeats);
    final (color, style) = switch (state) {
      DeliveryState.sending || DeliveryState.sent => (colors.markWaiting, StafettType.meta),
      DeliveryState.repeated || DeliveryState.delivered => (colors.markDone, StafettType.meta),
      DeliveryState.notConfirmed || DeliveryState.failed => (colors.markProblem, StafettType.metaBold),
    };
    final unit = MediaQuery.textScalerOf(context).scale(height) / height;
    return Semantics(
      label: words,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(
              size: Size(_widthOf(state) * unit, height * unit),
              painter: _BatonPainter(state, color),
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

// The drawing is laid out on a 16-high grid. A bar is 14 wide and 7 high, long enough to read as a
// baton and not as a bullet; bars are 3 apart. The long bar of "delivered" spans two bars and their
// gap: the same stretch as "repeated", with the gap closed.
const double _bar = 14;
const double _gap = 3;
const double _barHeight = 7;
const double _barTop = (DeliveryMark.height - _barHeight) / 2;
const double _stroke = 2;
const double _dot = 4;
const double _long = _bar + _gap + _bar;
const double _post = 3;

double _widthOf(DeliveryState state) => switch (state) {
  DeliveryState.sending || DeliveryState.sent || DeliveryState.failed => _bar,
  DeliveryState.repeated => _bar + _gap + _bar,
  DeliveryState.notConfirmed => _bar + _gap + _dot + _gap + _dot,
  DeliveryState.delivered => _long + _gap + _post,
};

class _BatonPainter extends CustomPainter {
  const _BatonPainter(this.state, this.color);

  final DeliveryState state;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.height / DeliveryMark.height);
    final fill = Paint()..color = color;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke;
    const corner = Radius.circular(Shape.markCorner);

    void filledBar(double left, [double width = _bar]) =>
        canvas.drawRRect(RRect.fromLTRBR(left, _barTop, left + width, _barTop + _barHeight, corner), fill);
    void hollowBar(double left) => canvas.drawRRect(
      RRect.fromLTRBR(
        left + _stroke / 2,
        _barTop + _stroke / 2,
        left + _bar - _stroke / 2,
        _barTop + _barHeight - _stroke / 2,
        corner,
      ),
      line,
    );
    void dot(double left) {
      final top = _barTop + (_barHeight - _dot) / 2;
      canvas.drawRect(Rect.fromLTWH(left, top, _dot, _dot), fill);
    }

    switch (state) {
      case DeliveryState.sending:
        hollowBar(0);
      case DeliveryState.sent:
        filledBar(0);
      case DeliveryState.repeated:
        filledBar(0);
        filledBar(_bar + _gap);
      case DeliveryState.delivered:
        filledBar(0, _long);
        canvas.drawRect(const Rect.fromLTWH(_long + _gap, 0, _post, DeliveryMark.height), fill);
      case DeliveryState.notConfirmed:
        filledBar(0);
        dot(_bar + _gap);
        dot(_bar + _gap + _dot + _gap);
      case DeliveryState.failed:
        hollowBar(0);
        canvas.drawLine(const Offset(3, DeliveryMark.height - 1), const Offset(_bar - 3, 1), line);
    }
  }

  @override
  bool shouldRepaint(_BatonPainter old) => old.state != state || old.color != color;
}
