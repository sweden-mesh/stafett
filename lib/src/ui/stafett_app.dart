import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../firstrun/nearby_hello.dart';
import 'screens/conversations_screen.dart';
import 'strings.dart';
import 'theme/stafett_theme.dart';

/// The app around one [AppState]: the two themes, and the conversations list as its first screen.
///
/// [hasRadio], [onPairRadio] and [onOpenRadio] are where the first run and "My radio" plug in: see
/// [ConversationsScreen].
class StafettApp extends StatelessWidget {
  const StafettApp({
    super.key,
    required this.app,
    required this.hasRadio,
    this.onPairRadio,
    this.onOpenRadio,
    this.hello,
    this.navigatorKey,
    this.now = DateTime.now,
    this.useInheritedMediaQuery = false,
  });

  final AppState app;
  final bool hasRadio;
  final VoidCallback? onPairRadio;
  final VoidCallback? onOpenRadio;

  /// "Tell people nearby I am here", for "New chat". Null where there is none.
  final NearbyHello? hello;
  final DateTime Function() now;

  /// For whoever opens a screen from outside the app's own screens.
  final GlobalKey<NavigatorState>? navigatorKey;

  /// For tests: take the screen's size and settings from the widget above, not from the device.
  final bool useInheritedMediaQuery;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: Strings.appName,
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      // ignore: deprecated_member_use
      useInheritedMediaQuery: useInheritedMediaQuery,
      theme: StafettTheme.light,
      darkTheme: StafettTheme.dark,
      home: ConversationsScreen(
        app: app,
        hasRadio: hasRadio,
        onPairRadio: onPairRadio,
        onOpenRadio: onOpenRadio,
        hello: hello,
        now: now,
      ),
    );
  }
}
