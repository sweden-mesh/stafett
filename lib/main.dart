import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'src/app/app_state.dart';
import 'src/background/background.dart';
import 'src/background/phone/phone_notifier.dart';
import 'src/background/phone/widgets_lifecycle.dart';
import 'src/firstrun/country.dart';
import 'src/firstrun/handler_permissions.dart';
import 'src/firstrun/kept_radio.dart';
import 'src/firstrun/radios.dart';
import 'src/firstrun/setup_advert.dart';
import 'src/link/chosen_link.dart';
import 'src/store/sqflite_chat_store.dart';
import 'src/ui/screens/first_run_screen.dart';
import 'src/ui/stafett_shell.dart';
import 'src/ui/strings.dart';

/// The setup advert is a transmission that every repeater in reach passes on. A release build sends
/// it; any other build does only when it is built with `--dart-define=STAFETT_SETUP_ADVERT=true`.
const bool setupAdvertOn = bool.fromEnvironment(
  'STAFETT_SETUP_ADVERT',
  defaultValue: bool.fromEnvironment('dart.vm.product'),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The notifications are written before any screen is: their words need the language now.
  useStrings(stringsFor(PlatformDispatcher.instance.locales));
  final store = await SqfliteChatStore.open(databaseFactory, '${await getDatabasesPath()}/stafett.db');
  final radios = Radios.phone();
  final link = ChosenLink();
  final kept = await store.loadKeptRadio();
  if (kept != null) await link.choose(radios.linkFor(kept));
  final country = countryOf(PlatformDispatcher.instance.locale);
  final app = await AppState.open(link, store, countryCode: country, lifecycle: WidgetsLifecycle());
  final background = await Background.start(app, link, PhoneNotifier());
  runApp(
    StafettShell(
      app: app,
      link: link,
      background: background,
      firstRun: FirstRun(
        radios: radios,
        permissions: HandlerPermissions(),
        countryCode: country,
        advert: const SetupAdvert(enabled: setupAdvertOn),
      ),
    ),
  );
}
