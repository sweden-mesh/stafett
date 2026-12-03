/// The one spacing scale, in logical pixels. A gap that is not on it is a mistake.
abstract final class Space {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 16;
  static const double l = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

/// Sizes and shapes that are decisions, not leftovers of the toolkit.
abstract final class Shape {
  /// The corner of a button, a field, the unread count and your own message block.
  static const double corner = 4;

  /// The corner of one bar of the delivery mark.
  static const double markCorner = 1.5;

  /// The smallest thing a thumb is asked to hit, for a hand that also holds a radio or wears a glove.
  static const double touch = 56;

  /// The height of a row in the conversations list: a name line and a preview line.
  static const double row = 72;

  /// The outline of a control, and the ink edge of a yellow fill on white paper.
  static const double line = 1.5;

  /// The hairline between list rows.
  static const double hairline = 1;
}
