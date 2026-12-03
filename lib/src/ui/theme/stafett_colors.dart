import 'package:flutter/material.dart';

/// Every colour the app uses, each with one job. There is a light set and a dark set; the phone's
/// setting picks. The values and the reasons are in the design note (planning, design-20261203).
///
/// The contrast between the pairs that are used together is pinned by a test, so a changed value
/// that makes text hard to read in daylight fails there.
@immutable
class StafettColors extends ThemeExtension<StafettColors> {
  const StafettColors({
    required this.paper,
    required this.surface,
    required this.ink,
    required this.inkMuted,
    required this.rule,
    required this.divider,
    required this.accent,
    required this.onAccent,
    required this.accentEdge,
    required this.warning,
    required this.onWarning,
    required this.bubbleOwn,
    required this.onBubbleOwn,
    required this.problemOnBubbleOwn,
    required this.bubbleTheirs,
    required this.senders,
  });

  /// The background of every screen.
  final Color paper;

  /// A field to type in, and a row while it is pressed.
  final Color surface;

  /// Text, icons, and the delivery mark of a message that got somewhere.
  final Color ink;

  /// Text that comes second: a time, a preview, the mark of a message still on its way.
  final Color inkMuted;

  /// The outline of a control. Has to be seen: at least 3:1 on [paper].
  final Color rule;

  /// The hairline between list rows. Only a separator; nothing depends on seeing it.
  final Color divider;

  /// Baton yellow: your own messages, the one main button on a screen, the unread count.
  /// Always a fill behind [onAccent], never the colour of text on [paper] in the light set.
  final Color accent;

  /// Text and marks on [accent].
  final Color onAccent;

  /// The line drawn around an [accent] fill. Yellow on white paper has no edge of its own, so the
  /// light set draws one in ink. The dark set needs none and gives the accent itself.
  final Color accentEdge;

  /// Something went wrong: a message that was not sent, a radio that is away. Always together with
  /// a shape or a word.
  final Color warning;

  /// Text on a [warning] fill.
  final Color onWarning;

  /// The bubble of one of your own messages. The accent itself by day. By night a deeper gold of
  /// the same hue, about three fifths as bright: a screen of full yellow blocks is too bright in
  /// the dark, and a dark tone of yellow is olive brown, which reads as switched off.
  final Color bubbleOwn;

  /// Text, the time and the ticks in [bubbleOwn].
  final Color onBubbleOwn;

  /// The disc of "Not sent" where it stands in [bubbleOwn], beside the time. A drawing, not text: at
  /// least 3:1 on the bubble.
  final Color problemOnBubbleOwn;

  /// The bubble of somebody else's message, and the chip of a day label. [ink] and [inkMuted] stand on it.
  final Color bubbleTheirs;

  /// The colours a sender's name and picture are given in a channel, picked by the name. Each is at
  /// least 4.5:1 on [bubbleTheirs] and on [paper]. A colour never carries meaning: the name is there.
  /// None is near the [warning]'s red or the [accent]'s yellow, which do mean something.
  final List<Color> senders;

  /// What dims the chat behind the one sheet the app has. The only colour that is seen through,
  /// and nothing is ever read on it.
  Color get scrim => const Color(0x660F1D26);

  /// The mark of a message that is sending or sent, with nothing heard back yet.
  Color get markWaiting => inkMuted;

  /// The mark of a message a repeater passed on, or the receiver confirmed.
  Color get markDone => ink;

  /// The mark of a message that went out and got no answer: it may have arrived. Not a fault, so
  /// not the warning's red.
  Color get markUnsure => inkMuted;

  /// The mark of a message that was not sent.
  Color get markProblem => warning;

  static const light = StafettColors(
    paper: Color(0xFFFFFFFF),
    surface: Color(0xFFF1F4F6),
    ink: Color(0xFF0F1D26),
    inkMuted: Color(0xFF42535E),
    rule: Color(0xFF6B7B86),
    divider: Color(0xFFD5DCE1),
    accent: Color(0xFFFFCD00),
    onAccent: Color(0xFF0F1D26),
    accentEdge: Color(0xFF0F1D26),
    warning: Color(0xFFA61B14),
    onWarning: Color(0xFFFFFFFF),
    bubbleOwn: Color(0xFFFFCD00),
    onBubbleOwn: Color(0xFF0F1D26),
    problemOnBubbleOwn: Color(0xFFA61B14),
    bubbleTheirs: Color(0xFFF1F4F6),
    senders: [
      Color(0xFF1A5A9E),
      Color(0xFF1C6B3C),
      Color(0xFF6B3FA0),
      Color(0xFF0A6870),
      Color(0xFF8A4A00),
      Color(0xFF8E2F8E),
    ],
  );

  static const dark = StafettColors(
    paper: Color(0xFF0B141B),
    surface: Color(0xFF15232D),
    ink: Color(0xFFE6EEF3),
    inkMuted: Color(0xFFA9BBC7),
    rule: Color(0xFF647F8E),
    divider: Color(0xFF22343F),
    accent: Color(0xFFFFCD00),
    onAccent: Color(0xFF0F1D26),
    accentEdge: Color(0xFFFFCD00),
    warning: Color(0xFFFF9C8F),
    onWarning: Color(0xFF0B141B),
    bubbleOwn: Color(0xFFCCA400),
    onBubbleOwn: Color(0xFF0F1D26),
    problemOnBubbleOwn: Color(0xFFA61B14),
    bubbleTheirs: Color(0xFF1A2A35),
    senders: [
      Color(0xFF8FBDF2),
      Color(0xFF84D3A0),
      Color(0xFFC7ABF2),
      Color(0xFF72D0D6),
      Color(0xFFD6C4A8),
      Color(0xFFE9A3E6),
    ],
  );

  /// The set of the theme in use.
  static StafettColors of(BuildContext context) => Theme.of(context).extension<StafettColors>()!;

  @override
  StafettColors copyWith() => this;

  /// The two sets are not blended: a change of the phone's setting switches at once.
  @override
  StafettColors lerp(StafettColors? other, double t) => t < 0.5 || other == null ? this : other;
}
