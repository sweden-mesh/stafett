import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'src/app/app_state.dart';
import 'src/firstrun/country.dart';
import 'src/firstrun/handler_permissions.dart';
import 'src/firstrun/kept_radio.dart';
import 'src/firstrun/radios.dart';
import 'src/firstrun/setup_advert.dart';
import 'src/link/chosen_link.dart';
import 'src/store/sqflite_chat_store.dart';
import 'src/ui/screens/first_run_screen.dart';
import 'src/ui/stafett_shell.dart';

/// The setup advert is a transmission that every repeater in reach passes on. A release build sends
/// it; any other build does only when it is built with `--dart-define=STAFETT_SETUP_ADVERT=true`.
const bool setupAdvertOn = bool.fromEnvironment(
  'STAFETT_SETUP_ADVERT',
  defaultValue: bool.fromEnvironment('dart.vm.product'),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await SqfliteChatStore.open(databaseFactory, '${await getDatabasesPath()}/stafett.db');
  final radios = Radios.phone();
  final link = ChosenLink();
  final kept = await store.loadKeptRadio();
  if (kept != null) await link.choose(radios.linkFor(kept));
  final country = countryOf(PlatformDispatcher.instance.locale);
  final app = await AppState.open(link, store, countryCode: country);
  runApp(
    StafettShell(
      app: app,
      link: link,
      firstRun: FirstRun(
        radios: radios,
        permissions: HandlerPermissions(),
        countryCode: country,
        advert: const SetupAdvert(enabled: setupAdvertOn),
      ),
    ),
  );
}
