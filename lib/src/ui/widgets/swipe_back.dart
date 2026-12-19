import 'package:flutter/widgets.dart';

/// Goes back to the list when the person swipes right anywhere on the screen, as TikTok and the
/// iPhone's chat apps do (operator 2026-12-19): not only from the edge, where Android's own back
/// gesture sits.
///
/// The rules:
/// - the page follows the finger to the right while it is dragged (never to the left);
/// - letting go past [distance] of the screen's width, or with a rightward speed of at least
///   [speed], goes back (`Navigator.maybePop`, so a page that refuses to be left stays);
/// - anything less puts the page back where it was;
/// - a drag that is mostly up or down is the list's scroll, not a swipe: the gesture only starts
///   when the finger moves sideways first.
class SwipeBack extends StatefulWidget {
  const SwipeBack({super.key, required this.child});

  /// The share of the screen's width a drag must pass to go back.
  static const double distance = 0.3;

  /// Logical pixels a second: a flick to the right goes back even when it is short.
  static const double speed = 700;

  final Widget child;

  @override
  State<SwipeBack> createState() => _SwipeBackState();
}

class _SwipeBackState extends State<SwipeBack> {
  double _dx = 0;

  void _update(DragUpdateDetails d) {
    final dx = (_dx + d.delta.dx).clamp(0.0, double.infinity);
    if (dx != _dx) setState(() => _dx = dx);
  }

  void _end(DragEndDetails d) {
    final width = MediaQuery.sizeOf(context).width;
    final back = _dx > width * SwipeBack.distance || (d.primaryVelocity ?? 0) >= SwipeBack.speed;
    setState(() => _dx = 0);
    if (back) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: () => setState(() => _dx = 0),
      child: Transform.translate(offset: Offset(_dx, 0), child: widget.child),
    );
  }
}
