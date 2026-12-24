import 'package:flutter/painting.dart' show EdgeInsets;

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
  /// The small corner: the one small corner of a bubble.
  /// A button has none of its own: it is round at both ends, like the send button stretched.
  static const double corner = 4;

  /// The corner of every field to type in: a name, a search, a message.
  static const double field = 24;

  /// The corner of a message bubble, of the menu behind the three dots, and of the top of the sheet
  /// that offers "Message" and the name.
  static const double bubble = 16;

  /// The one corner of a bubble that says whose it is: the lower one on the writer's side, on the
  /// last bubble of a run.
  static const double bubbleTail = corner;

  /// The round picture beside a sender's messages in a channel, and the one in a chat's top bar.
  static const double picture = 32;
  static const double pictureLarge = 40;

  /// The round picture at the top of "Settings", as a chat app's profile has one.
  static const double pictureProfile = 72;

  /// The switch as this app draws one: a track round at both ends, and a round knob in it.
  static const double switchWidth = 52;
  static const double switchHeight = 32;

  /// The corner of one bar of the delivery mark.
  static const double markCorner = 1.5;

  /// The smallest thing a thumb is asked to hit, for a hand that also holds a radio or wears a glove.
  static const double touch = 56;

  /// The height of a thing to do inside an information band: a pill lower than a screen's main
  /// button. The space around it makes up the touch target.
  static const double pill = 40;

  /// The height of a plain list row: a name line and a second line.
  static const double row = 72;

  /// The height of a row in the conversations list: a round picture, a name line and a preview line.
  static const double chatRow = 76;

  /// The round picture at the left of a row in the conversations list.
  static const double pictureList = 48;

  /// The height of a row to pick in "New chat": a round picture and a name.
  static const double pickRow = 64;

  /// The round "New chat" button that floats over the conversations list.
  static const double floating = 64;

  /// The unread count: a disc this high, wider for two digits.
  static const double badge = 24;

  /// The outline of a control, and the ink edge of a yellow fill on white paper.
  static const double line = 1.5;

  /// Around the words of an entry in the menu behind the three dots. Above and below it keeps two entries
  /// apart when their words take two lines; at the usual text size one line is lower than [touch] either way.
  static const EdgeInsets menuEntry = EdgeInsets.symmetric(horizontal: 12, vertical: Space.s);

  /// The hairline between list rows.
  static const double hairline = 1;
}
