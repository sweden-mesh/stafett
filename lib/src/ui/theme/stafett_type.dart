import 'package:flutter/widgets.dart';

/// The typeface and the four sizes. Atkinson Hyperlegible Next (SIL Open Font License 1.1, bundled
/// under assets/fonts) is drawn so that 0 and O, and 1, l and I, cannot be taken for each other,
/// which is what call signs and node names are made of.
abstract final class StafettType {
  static const String family = 'Atkinson Hyperlegible Next';

  static const FontWeight regular = FontWeight.w400;
  static const FontWeight bold = FontWeight.w700;

  /// One headline per screen in the first run.
  static const TextStyle display = TextStyle(fontFamily: family, fontSize: 32, height: 38 / 32, fontWeight: bold);

  /// The title of a screen.
  static const TextStyle title = TextStyle(fontFamily: family, fontSize: 24, height: 30 / 24, fontWeight: bold);

  /// A message, a name in a list, a button, anything read at arm's length.
  static const TextStyle body = TextStyle(fontFamily: family, fontSize: 18, height: 26 / 18, fontWeight: regular);

  /// [body] for the thing a row is about: a name, a button's label.
  static const TextStyle bodyBold = TextStyle(fontFamily: family, fontSize: 18, height: 26 / 18, fontWeight: bold);

  /// A time, the status line, the words beside a delivery mark. Nothing is smaller than this.
  static const TextStyle meta = TextStyle(fontFamily: family, fontSize: 15, height: 20 / 15, fontWeight: regular);

  /// The time inside a message bubble, and the letters in a sender's picture. The one size under
  /// [meta]: it stands beside the message it belongs to and is always ink at 7:1 or better.
  static const TextStyle small = TextStyle(fontFamily: family, fontSize: 13, height: 16 / 13, fontWeight: regular);

  /// [meta] for a fault.
  static const TextStyle metaBold = TextStyle(fontFamily: family, fontSize: 15, height: 20 / 15, fontWeight: bold);
}
