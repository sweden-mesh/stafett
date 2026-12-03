import 'package:flutter/widgets.dart';

/// The sizes and the weights. The typeface is the phone's own, as in the chat apps people know:
/// no family is named here, so every text takes the platform's (Roboto on Android). Nothing is
/// bundled.
abstract final class StafettType {
  static const FontWeight regular = FontWeight.w400;

  /// Between the two: the name on a row whose messages are read, so that it stands out from the
  /// line under it without being as heavy as an unread one.
  static const FontWeight medium = FontWeight.w500;
  static const FontWeight bold = FontWeight.w700;

  /// The platform's own face with every character as wide as the next. For the public address
  /// only, where a 0 must not be taken for an O.
  static const String mono = 'monospace';

  /// One headline per screen in the first run.
  static const TextStyle display = TextStyle(fontSize: 32, height: 38 / 32, fontWeight: bold);

  /// The title of a screen.
  static const TextStyle title = TextStyle(fontSize: 24, height: 30 / 24, fontWeight: bold);

  /// A message, a name in a list, a button, anything read at arm's length.
  static const TextStyle body = TextStyle(fontSize: 18, height: 26 / 18, fontWeight: regular);

  /// [body] for the thing a row is about: a name, a button's label.
  static const TextStyle bodyBold = TextStyle(fontSize: 18, height: 26 / 18, fontWeight: bold);

  /// A time, the status line, the words beside a delivery mark. Nothing is smaller than this.
  static const TextStyle meta = TextStyle(fontSize: 15, height: 20 / 15, fontWeight: regular);

  /// The time inside a message bubble, and the letters in a sender's picture. The one size under
  /// [meta]: it stands beside the message it belongs to and is always ink at 7:1 or better.
  static const TextStyle small = TextStyle(fontSize: 13, height: 16 / 13, fontWeight: regular);

  /// [meta] for a fault.
  static const TextStyle metaBold = TextStyle(fontSize: 15, height: 20 / 15, fontWeight: bold);
}
