
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/device_info.dart';
import 'package:stafett/src/report/catch_errors.dart';
import 'package:stafett/src/report/reports.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../app/app_state_test.dart' show bench, second;
import 'support.dart';

final noon = DateTime.utc(2026, 12, 3, 12);

const heltec = DeviceInfo(
  firmwareVersionCode: 14,
  maxContacts: 350,
  maxChannels: 40,
  buildDate: '14 Aug 2026',
  model: 'Heltec V3',
  version: 'v1.17.1',
);

/// A store whose settings cannot be written.
class BrokenStore extends MemoryChatStore {
  bool broken = true;

  @override
  Future<void> putSetting(String key, String? value) {
    if (broken) throw StateError('the disk is full');
    return super.putSetting(key, value);
  }
}

void main() {
  late MemoryChatStore store;
  late FakeOutside outside;
  DeviceInfo? radio;

  setUp(() {
    store = MemoryChatStore(now: () => noon);
    outside = FakeOutside();
    radio = heltec;
  });

  Future<Reports> start({String email = ''}) => Reports.start(store, outside, radio: () => radio, email: email, now: () => noon);

  test('an error is kept as the text the person will read, with the phone and the radio in it', () async {
    final reports = await start();
    expect(reports.waiting, isNull);
    reports.keep(StateError('x'), StackTrace.fromString('#0      f (package:stafett/a.dart:1:1)'), where: 'widgets library');
    await reports.settled;
    expect((await store.setting(Reports.settingKey))!.split('\n'), [
      'Stafett problem report',
      'Time: 2026-12-03 12:00 UTC',
      'Stafett: 0.1.0 (1)',
      'Android: 14 (API 34)',
      'Phone: Acme Phone 7',
      'Radio: Heltec V3',
      'Radio firmware: v1.17.1 (14 Aug 2026)',
      '',
      'Error: StateError',
      'Caught by: widgets library',
      '#0      f (package:stafett/a.dart:1:1)',
    ]);
    expect(reports.waiting, isNull, reason: 'it is offered at the next start, not in the run it happened in');
    expect(outside.shared, isEmpty, reason: 'keeping sends nothing');
  });

  test('the last one is kept: a later error takes the place of an earlier one', () async {
    final reports = await start();
    reports.keep(StateError('x'), null);
    reports.keep(const FormatException('y'), null);
    reports.keep(ArgumentError('z'), null);
    await reports.settled;
    expect(await store.setting(Reports.settingKey), contains('Error: ArgumentError'));
    reports.keep(UnsupportedError('w'), null);
    await reports.settled;
    expect(await store.setting(Reports.settingKey), contains('Error: UnsupportedError'));
  });

  test('at the next start it waits, and clearing takes it away for good', () async {
    final first = await start();
    first.keep(StateError('x'), null);
    await first.settled;
    final second = await start();
    expect(second.waiting, contains('Error: StateError'));
    await second.clearWaiting();
    expect(second.waiting, isNull);
    expect(await store.setting(Reports.settingKey), isNull);
    expect((await start()).waiting, isNull);
  });

  test('clearing the one that waited leaves the one this run has kept', () async {
    final first = await start();
    first.keep(StateError('x'), null);
    await first.settled;
    final second = await start();
    second.keep(const FormatException('y'), null);
    await second.settled;
    await second.clearWaiting();
    expect(second.waiting, isNull);
    expect((await start()).waiting, contains('Error: FormatException'));
  });

  test('a radio that is away is the one it last was; one that was never there is not known', () async {
    radio = null;
    final reports = await start();
    expect(reports.written(), contains('Radio: not known\nRadio firmware: not known'));
    radio = heltec;
    expect(reports.written(), contains('Radio: Heltec V3\nRadio firmware: v1.17.1 (14 Aug 2026)'));
    radio = null;
    expect(reports.written(), contains('Radio: Heltec V3'));
  });

  test('the report by hand has the person\'s two lines, and sending hands it to the phone and nowhere else', () async {
    final reports = await start();
    final text = reports.written(did: 'Opened a chat', happened: 'It closed');
    expect(text, endsWith('\nWhat I was doing: Opened a chat\nWhat went wrong: It closed'));
    expect(text, isNot(contains('Error:')));
    expect(await reports.send(text), isTrue);
    expect(outside.shared, [(text: text, subject: 'Stafett problem report', email: '')]);
    outside.hasApp = false;
    expect(await reports.send(text), isFalse);
  });

  test('an address the build names goes with the text; there is none by default', () async {
    final reports = await start(email: 'help@example.org');
    await reports.send('text');
    expect(outside.shared.single.email, 'help@example.org');
    expect((await start()).email, '');
  });

  test('a report that cannot be written is dropped, and the next one is written', () async {
    final broken = BrokenStore();
    final reports = await Reports.start(broken, outside, radio: () => radio, now: () => noon);
    reports.keep(StateError('x'), null);
    await reports.settled;
    expect(await broken.setting(Reports.settingKey), isNull);
    await reports.clearWaiting();
    broken.broken = false;
    reports.keep(const FormatException('y'), null);
    await reports.settled;
    expect(await broken.setting(Reports.settingKey), contains('Error: FormatException'));
  });

  test('the owner\'s other radios are in it by model and firmware, without name or key', () async {
    final b = await bench();
    final (link, _) = await second(b, name: 'Reserv');
    final reports = await Reports.start(b.store, outside, radio: () => b.app.session.deviceInfo, others: () => b.app.otherDevices, now: () => noon);
    final lines = reports.written().split('\n');
    final key = b.app.radios.last.key!;
    expect(lines.singleWhere((line) => line.startsWith('Radio 2: ')), matches(RegExp(r'^Radio 2: Heltec V3, .+ \(.+\)$')));
    expect([for (final secret in ['Reserv', key, key.substring(0, 8)]) reports.written().contains(secret)], [false, false, false]);
    link.drop();
    await b.settle();
    expect(reports.written(), contains('\nRadio 2: not known\n'));
  });

  test('with the app\'s own state: its messages, names, keys and position are not in what is kept', () async {
    final b = await bench();
    final reports = await Reports.start(b.store, outside, radio: () => b.app.session.deviceInfo, now: () => noon);
    final self = b.app.session.selfInfo!;
    final key = self.publicKey.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    reports.keep(StateError('${self.name} $key ${b.app.status}'), StackTrace.current);
    await reports.settled;
    final kept = (await b.store.setting(Reports.settingKey))!;
    expect(kept, contains('Radio: Heltec V3'));
    expect(kept, contains('Error: StateError'));
    for (final secret in [self.name, key, key.substring(0, 8), '57782614', '14161900']) {
      expect(kept.contains(secret), isFalse, reason: secret);
    }
    await b.app.dispose();
  });

  test('each address the app asks by itself is named in the privacy policy and the store texts', () {
    // The page said "does not use the internet" for six days after beta.9 did (NEWCOMER-APP-85). A new address here
    // means: change the public page first (docs/store/privacy-policy.md), then this list.
    const named = {
      'api.github.com': 'GitHub',
      'meshcoresverige.se': 'meshcoresverige.se',
      'tile.openstreetmap.org': 'OpenStreetMap',
    };
    // Opened in the phone's browser by a tap, never asked by the app.
    const links = {'github.com', 'ko-fi.com', 'meshmapper.net'};
    final found = <String>{
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')))
        for (final match in RegExp(r'''Uri\.(?:parse|https?)\(\s*['"](?:https?://)?([^/'"$:]+)(?=[/'"])''').allMatches(file.readAsStringSync()))
          match.group(1)!,
    };
    expect(found, {...named.keys, ...links});
    for (final text in ['privacy-policy', 'data-safety', 'permissions']) {
      final words = File('docs/store/$text.md').readAsStringSync();
      for (final name in named.values) {
        expect(words, contains(name), reason: '$text.md does not name $name');
      }
      expect(words, isNot(contains('no internet permission')), reason: text);
    }
  });

  test('the app has one screen: a link or a notice comes to the one that is open, so no alarm is tried from two', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect('<activity'.allMatches(manifest), hasLength(1));
    expect(manifest, contains('android:launchMode="singleTask"'));
  });

  test('a tap or a link that Android hands over a second time opens nothing', () {
    final activity = File('android/app/src/main/kotlin/se/telamon/stafett/MainActivity.kt').readAsStringSync();
    final again = activity.indexOf('if (savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0)');
    expect(again, isPositive);
    expect(activity.indexOf('super.onCreate(savedInstanceState)'), greaterThan(again));
  });

  test('links are heard before the app waits for anything as it starts', () {
    final start = File('lib/main.dart').readAsStringSync().split('Future<void> _start() async {').last;
    expect(start.indexOf('addObserver(PhoneLinks(links))'), inInclusiveRange(1, start.indexOf('await ')));
  });

  test('reports cannot be sent by the app: only the update check and the map tiles use the network', () {
    // The sideload build asks for INTERNET for the anonymous update check (operator 2026-12-20:
    // "no personal data, anonymous update check is fine"). The Play build keeps it for the map
    // tiles (NEWCOMER-APP-35: "tiles downloaded are OK"), and removes only installing packages.
    final play = File('android/app/src/play/AndroidManifest.xml').readAsStringSync();
    expect(play, isNot(contains('android.permission.INTERNET')));
    expect(play, contains('<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" tools:node="remove"/>'));
    expect(File('android/app/src/main/AndroidManifest.xml').readAsStringSync(), isNot(contains('ACCESS_NETWORK_STATE')));
    final talkers = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))
        .where((f) => ['HttpClient', 'package:http/', 'Socket.connect', 'WebSocket'].any(f.readAsStringSync().contains))
        .map((f) => f.path).toList()..sort();
    // The GPS bridge is a test app of its own, and Stafett holds nothing of it: test/bridge/ordinary_build_test.dart.
    expect(talkers, ['lib/bridge/server.dart', 'lib/src/app/app_update.dart', 'lib/src/app/map_tiles.dart']);
    for (final file in Directory('android/app/src/main/kotlin/se').listSync(recursive: true).whereType<File>()) {
      final code = file.readAsStringSync();
      for (final way in ['java.net.', 'HttpURLConnection', 'okhttp', 'Socket(']) {
        expect(code.contains(way), isFalse, reason: '$way in ${file.path}');
      }
    }
    // The two ways out are the phone's own: a share sheet for a text, the browser for an https link.
    final activity = File('android/app/src/main/kotlin/se/telamon/stafett/MainActivity.kt').readAsStringSync();
    expect(activity, contains('Intent.ACTION_SEND)'));
    expect(activity, contains('.setType("text/plain")'));
    expect(activity, contains('link.scheme == "https" && started(Intent(Intent.ACTION_VIEW, link))'));
  });

  test('errors nobody caught are handed over from Flutter and from the phone, and then passed on', () {
    final flutterBefore = FlutterError.onError;
    final phoneBefore = PlatformDispatcher.instance.onError;
    final passedOn = <Object>[];
    FlutterError.onError = (details) => passedOn.add(details.exception);
    PlatformDispatcher.instance.onError = (error, stack) {
      passedOn.add(error);
      return true;
    };
    final kept = <(Object, StackTrace?, String)>[];
    try {
      catchErrors((error, stack, {where = ''}) => kept.add((error, stack, where)));
      final stack = StackTrace.current;
      final inBuild = StateError('in a build');
      FlutterError.onError!(FlutterErrorDetails(exception: inBuild, stack: stack, library: 'widgets library', context: ErrorDescription('while building Text("Karin")')));
      final alone = StateError('in work nobody waited for');
      expect(PlatformDispatcher.instance.onError!(alone, stack), isTrue, reason: 'the answer of whoever had it before');
      expect(kept, [(inBuild, stack, 'widgets library'), (alone, stack, '')]);
      expect(passedOn, [inBuild, alone]);
    } finally {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = phoneBefore;
    }
  });
}
