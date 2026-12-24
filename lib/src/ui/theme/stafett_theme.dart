import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'stafett_colors.dart';
import 'stafett_space.dart';
import 'stafett_type.dart';

export 'stafett_colors.dart';
export 'stafett_space.dart';
export 'stafett_type.dart';

/// The app's two themes. `MaterialApp(theme: StafettTheme.light, darkTheme: StafettTheme.dark)`
/// follows the phone's setting. Neither names a typeface: the text is in the phone's own. The wallpaper's colours are not used: they cannot promise the
/// contrast, and yellow has to keep meaning "yours".
abstract final class StafettTheme {
  static final ThemeData light = _build(StafettColors.light, Brightness.light);
  static final ThemeData dark = _build(StafettColors.dark, Brightness.dark);

  static ThemeData _build(StafettColors c, Brightness brightness) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.onAccent,
      secondary: c.ink,
      onSecondary: c.paper,
      error: c.warning,
      onError: c.onWarning,
      surface: c.paper,
      onSurface: c.ink,
      onSurfaceVariant: c.inkMuted,
      surfaceContainerHighest: c.surface,
      outline: c.rule,
      outlineVariant: c.divider,
      surfaceTint: Colors.transparent,
      shadow: Colors.transparent,
    );
    final pressed = c.ink.withValues(alpha: 0.14);
    // What is pressed is round: a button with words is the round send button stretched to its words.
    // The ends are half the least height, so a button whose words take two or three lines keeps them inside.
    const corner = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(Shape.touch / 2)));
    OutlineInputBorder field(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(Shape.field),
      borderSide: BorderSide(color: color, width: width),
    );
    final ink = c.ink;
    // The platform's own typeface, by the name Material gives it (Roboto on Android). A text on a
    // screen takes it from the theme by itself. A style that a button, a top bar or a menu is given
    // whole does not, so it is named for those here: one face everywhere.
    final family = Typography.material2021(platform: defaultTargetPlatform).black.bodyMedium!.fontFamily;
    TextStyle face(TextStyle style) => style.copyWith(fontFamily: family);
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      extensions: [c],
      scaffoldBackgroundColor: c.paper,
      canvasColor: c.paper,
      textTheme: TextTheme(
        displayLarge: StafettType.display,
        displayMedium: StafettType.display,
        displaySmall: StafettType.display,
        headlineLarge: StafettType.display,
        headlineMedium: StafettType.title,
        headlineSmall: StafettType.title,
        titleLarge: StafettType.title,
        titleMedium: StafettType.bodyBold,
        titleSmall: StafettType.bodyBold,
        bodyLarge: StafettType.body,
        bodyMedium: StafettType.body,
        bodySmall: StafettType.meta,
        labelLarge: StafettType.bodyBold,
        labelMedium: StafettType.meta,
        labelSmall: StafettType.meta,
      ).apply(bodyColor: ink, displayColor: ink),
      // A press shows at once as a darker field. Nothing spreads or glows.
      splashFactory: NoSplash.splashFactory,
      highlightColor: pressed,
      hoverColor: Colors.transparent,
      focusColor: pressed,
      dividerTheme: DividerThemeData(color: c.divider, thickness: Shape.hairline, space: Shape.hairline),
      appBarTheme: AppBarTheme(
        backgroundColor: c.paper,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: face(StafettType.title).copyWith(color: ink),
      ),
      listTileTheme: ListTileThemeData(
        minTileHeight: Shape.row,
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.m),
        titleTextStyle: face(StafettType.bodyBold).copyWith(color: ink),
        subtitleTextStyle: face(StafettType.meta).copyWith(color: c.inkMuted),
        iconColor: ink,
      ),
      // The one main action of a screen: yellow, with an ink edge where the paper is white.
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled) ? c.surface : c.accent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled) ? c.inkMuted : c.onAccent,
          ),
          overlayColor: WidgetStatePropertyAll(c.onAccent.withValues(alpha: 0.18)),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              // Switched off, it has no outline: a field to type in has one, and the two must not
              // be taken for each other.
              color: states.contains(WidgetState.disabled) ? c.surface : c.accentEdge,
              width: Shape.line,
            ),
          ),
          minimumSize: const WidgetStatePropertyAll(Size(Shape.touch, Shape.touch)),
          // Above and below is for words that take two lines: at the usual text size one line leaves more by itself.
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s)),
          shape: const WidgetStatePropertyAll(corner),
          textStyle: WidgetStatePropertyAll(face(StafettType.bodyBold)),
          elevation: const WidgetStatePropertyAll(0),
        ),
      ),
      // Every other action: an outline in ink. Switched off, it is muted on the surface colour with
      // no outline, as the main button is.
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled) ? c.inkMuted : ink,
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled) ? c.surface : Colors.transparent,
          ),
          overlayColor: WidgetStatePropertyAll(pressed),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(color: states.contains(WidgetState.disabled) ? c.surface : ink, width: Shape.line),
          ),
          minimumSize: const WidgetStatePropertyAll(Size(Shape.touch, Shape.touch)),
          // Above and below is for words that take two lines: at the usual text size one line leaves more by itself.
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s)),
          shape: const WidgetStatePropertyAll(corner),
          textStyle: WidgetStatePropertyAll(face(StafettType.bodyBold)),
        ),
      ),
      // An action inside a sentence, such as "Try again": underlined ink.
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(ink),
          overlayColor: WidgetStatePropertyAll(pressed),
          minimumSize: const WidgetStatePropertyAll(Size(Shape.touch, Shape.touch)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.s)),
          shape: const WidgetStatePropertyAll(corner),
          textStyle: WidgetStatePropertyAll(
            face(StafettType.bodyBold).copyWith(decoration: TextDecoration.underline),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(ink),
          overlayColor: WidgetStatePropertyAll(pressed),
          minimumSize: const WidgetStatePropertyAll(Size(Shape.touch, Shape.touch)),
          shape: const WidgetStatePropertyAll(CircleBorder()),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.m),
        hintStyle: face(StafettType.body).copyWith(color: c.inkMuted),
        labelStyle: face(StafettType.body).copyWith(color: c.inkMuted),
        errorStyle: face(StafettType.metaBold).copyWith(color: c.warning),
        border: field(c.rule, Shape.line),
        enabledBorder: field(c.rule, Shape.line),
        focusedBorder: field(ink, 2),
        errorBorder: field(c.warning, Shape.line),
        focusedErrorBorder: field(c.warning, 2),
      ),
      // A question over the dimmed screen. By night the paper is as dark as what is behind it, so the box
      // takes the tone of a field, as a sheet does.
      dialogTheme: DialogThemeData(backgroundColor: brightness == Brightness.dark ? c.surface : c.paper),
      // The menu behind the three dots: flat paper with a control's outline and a bubble's corner.
      // No shadow.
      popupMenuTheme: PopupMenuThemeData(
        color: c.paper,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Shape.bubble),
          side: BorderSide(color: c.rule, width: Shape.line),
        ),
        textStyle: face(StafettType.body).copyWith(color: ink),
        labelTextStyle: WidgetStatePropertyAll(face(StafettType.body).copyWith(color: ink)),
      ),
      // The mark where the next letter goes is ink: yellow cannot be seen on a light field.
      textSelectionTheme: TextSelectionThemeData(cursorColor: ink, selectionHandleColor: ink),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: ink, linearTrackColor: c.divider),
    );
  }
}
