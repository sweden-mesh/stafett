import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/app_update.dart';
import '../firstrun/nearby_hello.dart';
import '../report/outside.dart';
import '../report/reports.dart';
import 'screens/conversations_screen.dart';
import 'strings.dart';
import 'widgets/update_offer.dart';
import 'theme/stafett_theme.dart';

/// The app around one [AppState]: the two themes, and the conversations list as its first screen.
///
/// [hasRadio], [onPairRadio] and [onOpenRadio] are where the first run and "Settings" plug in: see
/// [ConversationsScreen].
class StafettApp extends StatelessWidget {
  const StafettApp({
    super.key,
    required this.app,
    required this.hasRadio,
    this.onPairRadio,
    this.onOpenRadio,
    this.hello,
    this.reports,
    this.outside,
    this.mapLink,
    this.updates,
    this.onOpenUpdate,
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

  /// The kept report, "Report a problem", and "See where relays are": see [ConversationsScreen].
  final Reports? reports;
  final Outside? outside;
  final Uri? mapLink;

  /// A newer beta: see [ConversationsScreen].
  final Updates? updates;

  /// The toast of a newer beta was tapped: Settings, at the update. Without it there is no toast.
  final VoidCallback? onOpenUpdate;
  final DateTime Function() now;

  /// For whoever opens a screen from outside the app's own screens.
  final GlobalKey<NavigatorState>? navigatorKey;

  /// For tests: take the screen's size and settings from the widget above, not from the device.
  final bool useInheritedMediaQuery;

  /// The words follow the language the app is shown in. A screen reads them from [strings] and does
  /// not know when the phone's language changes, so every screen that is open is then built again.
  static Widget _inTheLanguage(BuildContext context, Widget? child) {
    final words = AppLocalizations.of(context);
    if (words.localeName != strings.localeName) {
      void again(Element element) {
        element.markNeedsBuild();
        element.visitChildren(again);
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) again(context as Element);
      });
    }
    useStrings(words);
    return child!;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appName,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) {
        final inLanguage = _inTheLanguage(context, child);
        final updates = this.updates, open = onOpenUpdate;
        if (updates == null || open == null) return inLanguage;
        // Above every screen, at the bottom, until it is swiped away or tapped (NEWCOMER-APP-50).
        return Stack(
          children: [
            inLanguage,
            Positioned(left: 0, right: 0, bottom: 0, child: UpdateToast(key: ObjectKey(updates), updates: updates, onOpen: open)),
          ],
        );
      },
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      // The list is always the first page: a link the app is started with is an offer to join a
      // group (GroupLinks), never a page.
      initialRoute: Navigator.defaultRouteName,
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
        reports: reports,
        outside: outside,
        mapLink: mapLink,
        updates: updates,
        now: now,
      ),
    );
  }
}
