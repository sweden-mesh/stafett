import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'src/app/group_links.dart';
import 'src/app/app_state.dart';
import 'src/app/app_update.dart';
import 'src/app/map_tiles.dart';
import 'src/app/national_guidelines.dart';
import 'src/app/phone/phone_installer.dart';
import 'src/app/phone/phone_play.dart';
import 'src/app/phone/phone_secrets.dart';
import 'src/app/play_update.dart';
import 'src/background/background.dart';
import 'src/background/phone/phone_notifier.dart';
import 'src/background/phone/widgets_lifecycle.dart';
import 'src/firstrun/handler_permissions.dart';
import 'src/firstrun/kept_radio.dart';
import 'src/firstrun/own_radios.dart';
import 'src/firstrun/phone_country.dart';
import 'src/firstrun/phone_place.dart';
import 'src/firstrun/radios.dart';
import 'src/firstrun/setup_advert.dart';
import 'src/link/chosen_link.dart';
import 'src/radio/preset_table.dart';
import 'src/report/catch_errors.dart';
import 'src/report/phone/phone_outside.dart';
import 'src/report/reports.dart';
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

/// Where a problem report goes: the address the person's mail app opens with. A build can name
/// another with `--dart-define=STAFETT_REPORT_EMAIL=...`; an empty one leaves the choice to the
/// person, in the phone's share sheet.
const String reportEmail = String.fromEnvironment('STAFETT_REPORT_EMAIL', defaultValue: 'stafett-app@telamon.it');

/// Set once the store is open. An error before that is shown in the log and not kept.
Reports? _reports;

void _keep(Object error, StackTrace? stack, {String where = ''}) => _reports?.keep(error, stack, where: where);

/// Everything runs in one zone, so that an error nobody caught is kept as a report for the next
/// start. Nothing is sent: the network is used for the sideloaded build's look for a newer beta
/// (AppUpdate), the national guidelines, and the map tiles that a repeater owner's map, the map of
/// where a person is and the map of the way a message travelled show (MapTiles).
void main() {
  runZonedGuarded(_start, (error, stack) {
    _keep(error, stack);
    FlutterError.presentError(FlutterErrorDetails(exception: error, stack: stack));
  });
}

Future<void> _start() async {
  WidgetsFlutterBinding.ensureInitialized();
  catchErrors(_keep);
  // A private group's link, from a QR code read by the phone's camera or tapped in another app:
  // heard before the app's own widgets, and from the first moment, since Android can hand one over
  // while the app still starts. The one the app was started with is taken here.
  final links = GroupLinks();
  WidgetsBinding.instance.addObserver(PhoneLinks(links));
  links.offer(PlatformDispatcher.instance.defaultRouteName);
  // The notifications are written before any screen is: their words need the language now.
  useStrings(stringsFor(PlatformDispatcher.instance.locales));
  final store = await SqfliteChatStore.open(databaseFactory, '${await getDatabasesPath()}/stafett.db');
  AppState? app;
  final outside = PhoneOutside();
  final reports = _reports = await Reports.start(
    store,
    outside,
    radio: () => app?.session.deviceInfo,
    others: () => app?.otherDevices ?? const [],
    email: reportEmail,
  );
  final radios = Radios.phone();
  final link = ChosenLink();
  final kept = await store.loadKeptRadio();
  if (kept != null) await link.choose(radios.linkFor(kept));
  final country = await PhoneCountry(store).find(PlatformDispatcher.instance.locale);
  // The radio settings usual in each country: a reviewed file in the APK, updated with each release.
  presetTable = PresetTable.parse(await rootBundle.loadString('assets/presets.json'));
  final opened = app = await AppState.open(
    link,
    store,
    countryCode: country,
    lifecycle: WidgetsLifecycle(),
    secrets: PhoneSecrets(),
  );
  opened.guidelines = NationalGuidelines(HttpUpdateWeb(), store: store);
  opened.phonePosition = PhoneCountry(store).lastPosition;
  opened.alarm.place = const PhonePlaceNow();
  await opened.alarm.read();
  opened.mapTiles = MapTiles(HttpTileWeb(), store, '${(await getApplicationSupportDirectory()).path}/map-tiles');
  final own = await OwnRadios.open(opened, link, linkFor: radios.linkFor);
  final background = await Background.start(opened, own, PhoneNotifier());
  // The Play build may not install packages: Google Play updates it, and GitHub is never asked.
  final installer = PhoneInstaller();
  final play = PlayUpdate(PhonePlay(), store);
  final updates = await installer.canInstall() ? Updates(AppUpdate(HttpUpdateWeb(), store), installer) : Updates(play, play);
  runApp(
    StafettShell(
      app: opened,
      own: own,
      background: background,
      reports: reports,
      outside: outside,
      links: links,
      updates: updates,
      firstRun: FirstRun(
        radios: radios,
        permissions: HandlerPermissions(),
        countryCode: country,
        advert: const SetupAdvert(enabled: setupAdvertOn),
      ),
    ),
  );
}
