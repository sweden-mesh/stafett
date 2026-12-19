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

  /// Baton yellow by day: your own messages, the one main button on a screen, the unread count.
  /// By night every yellow is a dark bronze of the same hue, so that a screen read in the dark
  /// does not take the eyes' night vision. Always a fill behind [onAccent], never the colour of text.
  final Color accent;

  /// Text and marks on [accent].
  final Color onAccent;

  /// The line drawn around an [accent] fill. Yellow on white paper has no edge of its own, so the
  /// light set draws one in ink. The night's bronze is close to the dark paper, so the dark set
  /// draws one in a lighter bronze.
  final Color accentEdge;

  /// Something went wrong: a message that was not sent, a radio that is away. Always together with
  /// a shape or a word.
  final Color warning;

  /// Text on a [warning] fill.
  final Color onWarning;

  /// The bubble of one of your own messages: the accent itself, by day and by night.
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

  bool get _isLight => paper.computeLuminance() > 0.5;

  /// The header's background while the phone and the radio are not connected: a light tint of the
  /// warning's red. The words on it say why; the colour only repeats it.
  Color get headerOff => Color.alphaBlend(warning.withValues(alpha: 0.12), paper);

  /// The header's background while the phone connects to the radio: a light tint of the yellow.
  Color get headerConnecting =>
      _isLight ? Color.alphaBlend(accent.withValues(alpha: 0.22), paper) : Color.alphaBlend(accent.withValues(alpha: 0.6), paper);

  /// The header's background while the radio is connected: a light green tint, the one place the
  /// app uses green (operator 2026-12-19).
  Color get headerConnected => _isLight
      ? Color.alphaBlend(const Color(0xFF2E8B57).withValues(alpha: 0.14), paper)
      : Color.alphaBlend(const Color(0xFF84D3A0).withValues(alpha: 0.22), paper);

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
    accent: Color(0xFF4D3F00),
    onAccent: Color(0xFFE6EEF3),
    accentEdge: Color(0xFF8F7620),
    warning: Color(0xFFFF9C8F),
    onWarning: Color(0xFF0B141B),
    bubbleOwn: Color(0xFF4D3F00),
    onBubbleOwn: Color(0xFFE6EEF3),
    problemOnBubbleOwn: Color(0xFFFF9C8F),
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
