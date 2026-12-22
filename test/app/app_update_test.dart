import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_update.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

/// GitHub as a map of answers, with no network. A missing answer is what an offline phone gets.
class FakeWeb implements UpdateWeb {
  final Map<Uri, List<int>> answers = {};
  final List<Uri> asked = [];

  @override
  Future<List<int>?> read(Uri uri) async {
    asked.add(uri);
    return answers[uri];
  }

  /// The ETag a body is given: a change of the body is a new one.
  String etagOf(List<int> body) => '"${sha256.convert(body)}"';

  /// While set, the status every [ask] gets, as GitHub's 403 or 429 when it refuses.
  int? refuse;

  /// The ETag each [ask] sent, null for none.
  final List<String?> etags = [];

  @override
  Future<WebAnswer> ask(Uri uri, {String? etag}) async {
    asked.add(uri);
    etags.add(etag);
    final body = answers[uri];
    if (refuse != null) return WebAnswer(refuse!);
    if (body == null) return const WebAnswer.none();
    final tag = etagOf(body);
    if (etag == tag) return const WebAnswer(304);
    return WebAnswer(200, body: body, etag: tag);
  }

  /// While set, a download stops half-way, after telling half of its bytes, until it completes.
  Completer<void>? hold;

  /// False: the server says no size, as a download without a Content-Length.
  bool tellsSize = true;

  @override
  Future<bool> save(Uri uri, String path, {UpdateProgress? progress}) async {
    asked.add(uri);
    final body = answers[uri];
    if (body == null) return false;
    final total = tellsSize ? body.length : -1;
    // In four pieces, as a file comes over the network.
    final piece = (body.length / 4).ceil();
    for (var at = piece; at < body.length + piece; at += piece) {
      progress?.call(at.clamp(0, body.length), total);
      if (at >= body.length ~/ 2 && hold != null) {
        final wait = hold!;
        hold = null;
        await wait.future;
      }
    }
    File(path).writeAsBytesSync(body);
    return true;
  }
}

class FakeInstaller implements Installer {
  FakeInstaller(this.dir);

  final String? dir;
  final List<String> installed = [];
  InstallStart answer = InstallStart.started;

  /// False: the Play build.
  bool allowed = true;

  @override
  Future<bool> canInstall() async => allowed;

  @override
  Future<String?> folder() async => dir;

  @override
  Future<InstallStart> install(String path) async {
    installed.add(path);
    return answer;
  }
}

final apkBytes = utf8.encode('an APK, as far as this test knows');

Uri apkOf(String version) => Uri.parse('https://github.com/sweden-mesh/stafett/releases/download/v$version/stafett-$version.apk');

Uri sumOf(String version) => Uri.parse('${apkOf(version)}.sha256');

/// A release as GitHub's API lists it.
Map<String, Object?> release(String version, {bool draft = false, bool prerelease = true, bool withSum = true}) => {
  'tag_name': 'v$version',
  'name': 'Stafett $version',
  'draft': draft,
  'prerelease': prerelease,
  'assets': [
    {'name': 'stafett-$version.apk', 'browser_download_url': '${apkOf(version)}'},
    if (withSum) {'name': 'stafett-$version.apk.sha256', 'browser_download_url': '${sumOf(version)}'},
  ],
};

/// [web] answering the release list with [releases], and each release's files.
void answer(FakeWeb web, List<Map<String, Object?>> releases, {List<int>? apk, String? sum}) {
  web.answers[AppUpdate.releasesUri] = utf8.encode(jsonEncode(releases));
  for (final r in releases) {
    final version = (r['tag_name']! as String).substring(1);
    final bytes = apk ?? apkBytes;
    web.answers[apkOf(version)] = bytes;
    web.answers[sumOf(version)] = utf8.encode('${sum ?? sha256.convert(bytes)}  stafett-$version.apk\n');
  }
}

void main() {
  group('versions', () {
    test('compared as semantic versions: numbers as numbers, a pre-release before its release, the build left out', () {
      expect(compareVersions('0.1.0-beta.9', '0.1.0-beta.8'), greaterThan(0));
      expect(compareVersions('0.1.0-beta.10', '0.1.0-beta.9'), greaterThan(0), reason: 'not compared as text');
      expect(compareVersions('0.1.0-beta.8', '0.1.0-beta.8'), 0);
      expect(compareVersions('0.1.0-beta.8+12', '0.1.0-beta.8+11'), 0);
      expect(compareVersions('0.1.0', '0.1.0-beta.8'), greaterThan(0));
      expect(compareVersions('0.1.0-beta.8', '0.1.0'), lessThan(0));
      expect(compareVersions('0.2.0-beta.1', '0.1.9'), greaterThan(0));
      expect(compareVersions('0.1.0-beta.7', '0.1.0-beta.8'), lessThan(0));
      expect(compareVersions('1.0.0-beta', '1.0.0-beta.1'), lessThan(0));
      expect(compareVersions('soon', '0.1.0'), isNull);
    });
  });

  group('the check', () {
    late FakeWeb web;
    late MemoryChatStore store;
    late DateTime now;
    AppUpdate update() => AppUpdate(web, store, now: () => now, current: '0.1.0-beta.8');

    setUp(() {
      web = FakeWeb();
      store = MemoryChatStore();
      now = DateTime(2026, 12, 20, 9);
    });

    test('a newer pre-release is offered, the highest one when there are several', () async {
      answer(web, [release('0.1.0-beta.9'), release('0.1.0-beta.10'), release('0.1.0-beta.8')]);
      expect(await update().check(), UpdateOffer(version: '0.1.0-beta.10', apk: apkOf('0.1.0-beta.10'), sha256: sumOf('0.1.0-beta.10')));
    });

    test('the same version or an older one is not offered', () async {
      answer(web, [release('0.1.0-beta.8'), release('0.1.0-beta.7')]);
      expect(await update().check(), isNull);
    });

    test('unreachable, refused, or an answer that is not a list of releases: nothing', () async {
      expect(await update().check(always: true), isNull, reason: 'offline');
      web.answers[AppUpdate.releasesUri] = utf8.encode('{"message": "API rate limit exceeded"}');
      expect(await update().check(always: true), isNull);
      web.answers[AppUpdate.releasesUri] = utf8.encode('not json');
      expect(await update().check(always: true), isNull);
    });

    test('a draft, and a release without its SHA-256, are not offered', () async {
      answer(web, [release('0.1.0-beta.11', draft: true), release('0.1.0-beta.10', withSum: false), release('0.1.0-beta.9')]);
      expect((await update().check())?.version, '0.1.0-beta.9');
    });

    test('at most once every 15 minutes; from Settings every time; between checks the offer found last (NEWCOMER-APP-50)', () async {
      answer(web, [release('0.1.0-beta.9')]);
      expect(await update().check(), isNotNull);
      now = now.add(const Duration(minutes: 14, seconds: 59));
      expect((await update().check())?.version, '0.1.0-beta.9', reason: 'the offer kept, GitHub not asked');
      expect(web.asked, hasLength(1));
      expect(await update().check(always: true), isNotNull);
      expect(web.asked, hasLength(2));
      now = now.add(AppUpdate.checkEvery);
      expect(await update().check(), isNotNull);
      expect(web.asked, hasLength(3));
    });

    test('the feed\'s ETag goes with the next ask: a 304 keeps the offer, across a restart, and a changed feed is read', () async {
      answer(web, [release('0.1.0-beta.9')]);
      await update().check();
      expect(web.etags, [null], reason: 'nothing to send the first time');
      now = now.add(AppUpdate.checkEvery);
      // A new AppUpdate over the same store: the app started again.
      expect((await update().check())?.version, '0.1.0-beta.9', reason: '304: the kept offer');
      expect(web.etags.last, web.etagOf(web.answers[AppUpdate.releasesUri]!));
      answer(web, [release('0.1.0-beta.10'), release('0.1.0-beta.9')]);
      now = now.add(AppUpdate.checkEvery);
      expect((await update().check())?.version, '0.1.0-beta.10', reason: 'a new feed, a new ETag');
      now = now.add(AppUpdate.checkEvery);
      expect((await update().check())?.version, '0.1.0-beta.10');
      expect(web.etags.last, web.etagOf(web.answers[AppUpdate.releasesUri]!));
      // The kept offer is no offer once the app is that version.
      now = now.add(AppUpdate.checkEvery);
      expect(await AppUpdate(web, store, now: () => now, current: '0.1.0-beta.10').check(), isNull);
    });

    test('refused (403 or 429): the wait doubles up to 6 hours, Settings waits too, and an answer ends it', () async {
      answer(web, [release('0.1.0-beta.9')]);
      await update().check();
      web.refuse = 403;
      final waits = <Duration>[];
      var wait = AppUpdate.checkEvery;
      for (var i = 0; i < 6; i++) {
        now = now.add(wait);
        final before = web.asked.length;
        expect((await update().check())?.version, '0.1.0-beta.9', reason: 'the offer kept while refused');
        expect(web.asked, hasLength(before + 1));
        wait = Duration(milliseconds: int.parse((await store.setting(AppUpdate.waitKey))!));
        waits.add(wait);
        // Just before the wait is over, neither the start nor Settings asks.
        now = now.add(wait - const Duration(seconds: 1));
        await update().check();
        await update().check(always: true);
        expect(web.asked, hasLength(before + 1), reason: 'waited out: $wait');
        now = now.subtract(wait - const Duration(seconds: 1));
        if (i == 2) web.refuse = 429;
      }
      expect(waits, [
        const Duration(minutes: 30),
        const Duration(hours: 1),
        const Duration(hours: 2),
        const Duration(hours: 4),
        const Duration(hours: 6),
        const Duration(hours: 6),
      ]);
      web.refuse = null;
      now = now.add(wait);
      await update().check();
      expect(await store.setting(AppUpdate.waitKey), '${AppUpdate.checkEvery.inMilliseconds}');
    });

    test('offline: the wait stays as it was', () async {
      await update().check();
      expect(await store.setting(AppUpdate.waitKey), isNull);
    });
  });

  group('the looks while the app is on the screen (NEWCOMER-APP-50)', () {
    testWidgets('one at the start, then one every 15 minutes, none after stop', (tester) async {
      final web = FakeWeb();
      answer(web, [release('0.1.0-beta.9')]);
      final updates = Updates(AppUpdate(web, MemoryChatStore(), now: tester.binding.clock.now, current: '0.1.0-beta.8'), FakeInstaller(null));
      await updates.start();
      expect(web.asked, hasLength(1));
      expect(updates.offer?.version, '0.1.0-beta.9');
      await updates.start();
      expect(web.asked, hasLength(1), reason: 'started once');
      await tester.pump(const Duration(minutes: 14));
      expect(web.asked, hasLength(1));
      await tester.pump(const Duration(minutes: 1));
      expect(web.asked, hasLength(2));
      await tester.pump(AppUpdate.checkEvery);
      expect(web.asked, hasLength(3));
      updates.stop();
      await tester.pump(const Duration(hours: 1));
      expect(web.asked, hasLength(3));
    });

    testWidgets('the Play build asks nothing: no look, no timer', (tester) async {
      final web = FakeWeb();
      answer(web, [release('0.1.0-beta.9')]);
      final installer = FakeInstaller(null)..allowed = false;
      final updates = Updates(AppUpdate(web, MemoryChatStore(), now: tester.binding.clock.now, current: '0.1.0-beta.8'), installer);
      await updates.start();
      await updates.look(always: true);
      await tester.pump(const Duration(hours: 1));
      expect(web.asked, isEmpty);
      expect(updates.offer, isNull);
    });

    test('the toast: put away for its version and for older ones, back for a newer one, across a restart', () async {
      final web = FakeWeb();
      final store = MemoryChatStore();
      answer(web, [release('0.1.0-beta.9')]);
      var updates = Updates(AppUpdate(web, store, current: '0.1.0-beta.8'), FakeInstaller(null));
      await updates.look();
      expect(updates.toast?.version, '0.1.0-beta.9');
      await updates.putToastAway();
      expect(updates.toast, isNull);
      expect(updates.offer?.version, '0.1.0-beta.9', reason: 'the band and Settings still offer it');
      updates = Updates(AppUpdate(web, store, current: '0.1.0-beta.8'), FakeInstaller(null));
      await updates.look(always: true);
      expect(updates.toast, isNull);
      answer(web, [release('0.1.0-beta.10')]);
      await updates.look(always: true);
      expect(updates.toast?.version, '0.1.0-beta.10');
    });
  });

  group('the update', () {
    late Directory dir;
    late FakeWeb web;
    late FakeInstaller installer;
    late Updates updates;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('stafett-update-test');
      web = FakeWeb();
      installer = FakeInstaller(dir.path);
      updates = Updates(AppUpdate(web, MemoryChatStore(), current: '0.1.0-beta.8'), installer);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('an APK that matches its SHA-256 is handed to the installer', () async {
      answer(web, [release('0.1.0-beta.9')]);
      await updates.look();
      expect(updates.offer?.version, '0.1.0-beta.9');
      await updates.update();
      expect(installer.installed, ['${dir.path}/stafett-0.1.0-beta.9.apk']);
      expect(File(installer.installed.single).readAsBytesSync(), apkBytes);
      expect(updates.state, UpdateState.idle);
    });

    test('an APK that does not match is refused: deleted, never installed, and said so', () async {
      answer(web, [release('0.1.0-beta.9')], sum: sha256.convert(utf8.encode('another file')).toString());
      await updates.look();
      await updates.update();
      expect(installer.installed, isEmpty);
      expect(dir.listSync(), isEmpty);
      expect(updates.state, UpdateState.damaged);
    });

    test('no SHA-256, no APK, or no folder: nothing installed, and said so', () async {
      answer(web, [release('0.1.0-beta.9')]);
      await updates.look();
      web.answers.remove(sumOf('0.1.0-beta.9'));
      await updates.update();
      expect(updates.state, UpdateState.failed);
      answer(web, [release('0.1.0-beta.9')]);
      web.answers.remove(apkOf('0.1.0-beta.9'));
      await updates.update();
      expect(updates.state, UpdateState.failed);
      final nowhere = Updates(updates.check, FakeInstaller(null));
      answer(web, [release('0.1.0-beta.9')]);
      await nowhere.look(always: true);
      await nowhere.update();
      expect(nowhere.state, UpdateState.failed);
      expect(installer.installed, isEmpty);
    });

    test('the download tells how far it has come, once per whole percent, then waits without a size (NEWCOMER-APP-37)', () async {
      answer(web, [release('0.1.0-beta.9')]);
      await updates.look();
      var events = 0;
      final heard = updates.changes.listen((_) => events++);
      final hold = web.hold = Completer<void>();
      final running = updates.update();
      await pumpEventQueue();
      expect(updates.state, UpdateState.downloading);
      expect(updates.progress, closeTo(0.5, 0.1), reason: 'half of it has come');
      hold.complete();
      await running;
      await pumpEventQueue();
      await heard.cancel();
      // The start, four pieces of the file at four new percents, and the end: a piece that adds no
      // whole percent would add an event.
      expect(events, 6);
      expect(updates.progress, isNull, reason: 'the check and the hand-off have no size');
      expect(updates.state, UpdateState.idle);
    });

    test('a download without a size gives no fill, only the waiting bar', () async {
      answer(web, [release('0.1.0-beta.9')]);
      web.tellsSize = false;
      await updates.look();
      var events = 0;
      final heard = updates.changes.listen((_) => events++);
      final hold = web.hold = Completer<void>();
      final running = updates.update();
      await pumpEventQueue();
      expect(updates.state, UpdateState.downloading);
      expect(updates.progress, isNull);
      hold.complete();
      await running;
      await pumpEventQueue();
      await heard.cancel();
      expect(events, 2, reason: 'the start and the end only');
    });

    test('the first time, Android asks to allow installs from Stafett: that is said', () async {
      answer(web, [release('0.1.0-beta.9')]);
      installer.answer = InstallStart.allow;
      await updates.look();
      await updates.update();
      expect(updates.state, UpdateState.allow);
    });

    test('an offer found once stays when a later look cannot reach GitHub', () async {
      answer(web, [release('0.1.0-beta.9')]);
      await updates.look();
      web.answers.clear();
      await updates.look(always: true);
      expect(updates.offer?.version, '0.1.0-beta.9');
    });
  });
}
