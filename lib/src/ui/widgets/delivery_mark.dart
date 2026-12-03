import 'package:flutter/material.dart';

import '../../radio/outbox.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';

/// What is drawn for one of your messages.
enum Tick {
  /// A clock: nothing says yet that the message got anywhere.
  clock,

  /// One tick: it got out.
  one,

  /// Two ticks: the other person's radio has it. Nothing else is ever drawn so.
  two,

  /// One tick and a question mark: it went out, and nothing was heard after it.
  unsure,

  /// A filled disc with an exclamation mark cut out of it: it was not sent.
  failed,
}

/// The one place that says what a message's state is drawn as. [group]: the message is in a group
/// (what the radio calls a channel), not in a chat with one person.
///
/// Two ticks always mean "the other person has it", as in every chat app, so a group never shows
/// them: nobody in a group answers a message. There the clock stays from the moment of sending
/// until another radio is heard passing the message on, and then one tick says that it got out.
/// With one person, one tick says that your radio sent it and two that their radio has it.
Tick tickFor(DeliveryState state, {required bool group}) => switch (state) {
  DeliveryState.sending => Tick.clock,
  DeliveryState.sent => group ? Tick.clock : Tick.one,
  DeliveryState.repeated => Tick.one,
  DeliveryState.delivered => group ? Tick.one : Tick.two,
  DeliveryState.notConfirmed => Tick.unsure,
  DeliveryState.failed => Tick.failed,
};

/// What the mark of [state] says, in words. The same words are shown beside the mark and read by a
/// screen reader, and they follow the drawing: one tick is "Passed on" in a [group] and "Sent" in a
/// chat with one person.
String deliveryWords(DeliveryState state, {required bool group}) => switch (tickFor(state, group: group)) {
  Tick.clock => strings.tickWordSending,
  Tick.one => group ? strings.tickWordPassedOn : strings.tickWordSent,
  Tick.two => strings.tickWordDelivered,
  Tick.unsure => strings.tickWordMaybe,
  Tick.failed => strings.tickWordNotSent,
};

/// How far one of your messages got, drawn as the ticks every chat app has taught, and said in
/// words. What is drawn for a state is [tickFor]'s to say.
///
/// The drawings differ in shape, so the mark reads without colour. With [showWords] the words stand
/// beside it; without, they are still the screen reader's label.
class DeliveryMark extends StatelessWidget {
  const DeliveryMark({super.key, required this.state, required this.group, this.showWords = true, this.color});

  /// The filled disc of "Not sent", where it stands for a fault that is not a message's: beside
  /// the header's line, and before the reason a message was refused.
  const DeliveryMark.fault({super.key, this.color}) : state = DeliveryState.failed, group = false, showWords = false;

  final DeliveryState state;

  /// Whether the message is in a group: see [tickFor].
  final bool group;
  final bool showWords;

  /// The colour of the drawing and the words where the mark does not stand on the paper, such as in
  /// a message bubble. Null gives the mark's own: muted while waiting and for "may not have
  /// arrived", ink when it got somewhere, the warning for "not sent" only.
  final Color? color;

  /// The height of the drawing at the normal text size. It grows with the phone's text size.
  static const double height = 16;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final words = deliveryWords(state, group: group);
    final tick = tickFor(state, group: group);
    final (own, style) = switch (tick) {
      Tick.clock => (colors.markWaiting, StafettType.meta),
      // With one person one tick still waits for the second; in a group it is the last word.
      Tick.one => (group ? colors.markDone : colors.markWaiting, StafettType.meta),
      Tick.two => (colors.markDone, StafettType.meta),
      // Not a fault: the message went out, and may have arrived. Quiet, and told by its drawing.
      Tick.unsure => (colors.markUnsure, StafettType.meta),
      Tick.failed => (colors.markProblem, StafettType.metaBold),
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
              size: Size(_widthOf(tick) * unit, height * unit),
              painter: _TickPainter(tick, color),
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

double _widthOf(Tick tick) => switch (tick) {
  Tick.clock || Tick.failed => _ring,
  Tick.one => _tick,
  Tick.two => _second + _tick,
  Tick.unsure => _tick + _gap + _question,
};

class _TickPainter extends CustomPainter {
  const _TickPainter(this.mark, this.color);

  final Tick mark;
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

    switch (mark) {
      case Tick.clock:
        ring();
        canvas.drawPath(
          Path()
            ..moveTo(8, 4.5)
            ..lineTo(8, 8.5)
            ..lineTo(10.5, 10),
          line,
        );
      case Tick.one:
        tick(0);
      case Tick.two:
        tick(0);
        tick(_second);
      case Tick.unsure:
        tick(0);
        question(_tick + _gap + _question / 2);
      case Tick.failed:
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
  bool shouldRepaint(_TickPainter old) => old.mark != mark || old.color != color;
}
