import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'src/app/app_state.dart';
import 'src/link/link.dart';
import 'src/link/no_link.dart';
import 'src/store/sqflite_chat_store.dart';
import 'src/ui/stafett_app.dart';

/// The radio's link. Until the first run can pair one there is none: the app opens on what the
/// store holds and says that it has no radio. The first run replaces this.
Link chooseLink() => NoLink();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await SqfliteChatStore.open(databaseFactory, '${await getDatabasesPath()}/stafett.db');
  final link = chooseLink();
  final app = await AppState.open(link, store, countryCode: PlatformDispatcher.instance.locale.countryCode);
  runApp(StafettApp(app: app, hasRadio: link is! NoLink));
}
