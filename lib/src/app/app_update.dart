import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../store/chat_store.dart';
import 'version.dart';

/// A newer beta, offered in the app and installed with one tap (backlog NEWCOMER-APP-22). No Flutter
/// in it.
///
/// The rules:
/// - a beta is a GitHub pre-release of sweden-mesh/stafett, tagged `v` and its version, with the APK
///   and the APK's SHA-256 (`<name>.apk.sha256`, the hex digits first) among its files;
/// - [AppUpdate.check] reads the newest releases from GitHub's API and offers the highest version
///   that is higher than the app's own ([compareVersions]) and has both files. It asks at most once
///   every [AppUpdate.checkEvery] (backlog NEWCOMER-APP-50: [Updates.start] looks at the start and
///   then every 15 minutes while the app is on the screen, never from the background service); from
///   Settings it asks every time. The time, the feed's ETag and the offer found are kept among the
///   store's settings, so an unchanged feed is a 304, which GitHub does not count against the 60
///   unsigned reads an hour it allows, and the offer outlives a restart. Refused (403 or 429): the
///   wait doubles, up to [AppUpdate.longestWait], and Settings waits too; any answer brings it back
///   to [AppUpdate.checkEvery]. Offline, an answer it cannot read, or nothing newer: no new offer,
///   and nothing is said;
/// - the Play build never asks GitHub: it asks Google Play on the phone instead (play_update.dart). It
///   is told apart by its manifest, which leaves out REQUEST_INSTALL_PACKAGES ([Installer.canInstall]);
/// - [AppUpdate.fetch] saves the APK and keeps it only when its SHA-256 is the one the release
///   gives. A file that does not match is deleted and never handed to the installer;
/// - nothing is installed without the person: the tap on "Update", then Android's own question.
class AppUpdate implements UpdateSource {
  AppUpdate(this.web, this.store, {DateTime Function() now = DateTime.now, this.current = stafettVersion, Uri? releases})
    : _now = now,
      releases = releases ?? releasesUri;

  /// The newest releases first, pre-releases among them.
  static final Uri releasesUri = Uri.parse('https://api.github.com/repos/sweden-mesh/stafett/releases?per_page=10');

  /// GitHub is asked no more often than this, while it answers.
  static const Duration checkEvery = Duration(minutes: 15);

  /// The longest wait after GitHub refused.
  static const Duration longestWait = Duration(hours: 6);

  /// The setting that holds when the last check was made, in milliseconds since the epoch.
  static const String checkedKey = 'update.checked';

  /// The settings that hold the wait before the next check (milliseconds), the release feed's ETag,
  /// and the offer that feed gave (`version apk sha256`, empty for none).
  static const String waitKey = 'update.wait';
  static const String etagKey = 'update.etag';
  static const String offerKey = 'update.offer';

  final UpdateWeb web;
  @override
  final ChatStore store;
  final String current;
  final Uri releases;
  final DateTime Function() _now;

  /// The release to offer, or null. [always] asks even when the last check is less than
  /// [checkEvery] ago, but not while GitHub's refusal is waited out. Between checks, and when the
  /// feed has not changed, it is the offer the feed gave last.
  @override
  Future<UpdateOffer?> check({bool always = false}) async {
    try {
      final now = _now();
      final last = int.tryParse(await store.setting(checkedKey) ?? '');
      final wait = Duration(milliseconds: int.tryParse(await store.setting(waitKey) ?? '') ?? checkEvery.inMilliseconds);
      if (last != null && (!always || wait > checkEvery)) {
        final since = now.difference(DateTime.fromMillisecondsSinceEpoch(last));
        if (!since.isNegative && since < wait) return await _kept();
      }
      await store.putSetting(checkedKey, '${now.millisecondsSinceEpoch}');
      final answer = await web.ask(releases, etag: await store.setting(etagKey));
      if (answer.status == HttpStatus.forbidden || answer.status == HttpStatus.tooManyRequests) {
        final longer = wait * 2 < longestWait ? wait * 2 : longestWait;
        await store.putSetting(waitKey, '${longer.inMilliseconds}');
        return await _kept();
      }
      if (answer.status != 0) await store.putSetting(waitKey, '${checkEvery.inMilliseconds}');
      final body = answer.body;
      if (answer.status != HttpStatus.ok || body == null) return await _kept();
      final offer = newestOffer(jsonDecode(utf8.decode(body)), current);
      await store.putSetting(offerKey, offer == null ? '' : '${offer.version} ${offer.apk} ${offer.sha256}');
      await store.putSetting(etagKey, answer.etag ?? '');
      return offer;
    } on Object {
      return null;
    }
  }

  /// The offer the feed gave last, while it is newer than the app.
  Future<UpdateOffer?> _kept() async {
    final parts = (await store.setting(offerKey) ?? '').split(' ');
    if (parts.length != 3 || (compareVersions(parts[0], current) ?? 0) <= 0) return null;
    return UpdateOffer(version: parts[0], apk: Uri.parse(parts[1]), sha256: Uri.parse(parts[2]));
  }

  /// Saves the APK of [offer] in [folder] and checks it against the release's SHA-256. [progress]
  /// hears the bytes received so far and the total, -1 while the total is unknown.
  @override
  Future<UpdateFetch> fetch(UpdateOffer offer, String folder, {UpdateProgress? progress}) async {
    final path = '$folder/stafett-${offer.version}.apk';
    final file = File(path);
    try {
      final said = await web.read(offer.sha256!);
      final wanted = said == null ? null : RegExp('^[0-9a-fA-F]{64}').stringMatch(utf8.decode(said, allowMalformed: true).trim());
      if (wanted == null) return const UpdateFetch.failed();
      if (!await web.save(offer.apk!, path, progress: progress)) {
        if (file.existsSync()) file.deleteSync();
        return const UpdateFetch.failed();
      }
      final got = (await sha256.bind(file.openRead()).first).toString();
      if (got != wanted.toLowerCase()) {
        file.deleteSync();
        return const UpdateFetch.damaged();
      }
      return UpdateFetch.ready(path);
    } on Object {
      if (file.existsSync()) file.deleteSync();
      return const UpdateFetch.failed();
    }
  }
}

/// Where [Updates] looks for a newer Stafett and gets it from: GitHub ([AppUpdate]) or Google Play.
abstract interface class UpdateSource {
  ChatStore get store;

  /// What there is to offer, or null. [always]: the person opened Settings.
  Future<UpdateOffer?> check({bool always = false});

  /// Gets [offer]. [folder] is the installer's.
  Future<UpdateFetch> fetch(UpdateOffer offer, String folder, {UpdateProgress? progress});
}

/// A release newer than the app, with the two files to fetch.
class UpdateOffer {
  const UpdateOffer({required this.version, required Uri this.apk, required Uri this.sha256}) : ready = false;

  /// From Google Play, which gives the build number [code] and no name. It is kept as a version so
  /// that offers are compared as GitHub's are, and never shown ([name]). [ready]: Play has fetched it.
  const UpdateOffer.play(int code, {this.ready = false}) : version = '$code.0.0', apk = null, sha256 = null;

  /// As the app writes its own: `0.1.0-beta.9`, without the tag's `v`.
  final String version;
  final Uri? apk;
  final Uri? sha256;

  /// Fetched already: only the restart is left.
  final bool ready;

  /// The version to show, or null when the store did not say it.
  String? get name => apk == null ? null : version;

  @override
  bool operator ==(Object other) => other is UpdateOffer && other.version == version && other.apk == apk && other.sha256 == sha256 && other.ready == ready;

  @override
  int get hashCode => Object.hash(version, apk, sha256, ready);

  @override
  String toString() => 'UpdateOffer($version)';
}

/// What became of a fetch.
///
/// [restart] and [declined] come from Google Play: it has fetched the update and waits for the
/// restart, or the person said no to its question.
enum UpdateFetchOutcome { ready, damaged, failed, restart, declined }

class UpdateFetch {
  const UpdateFetch.ready(String this.path) : outcome = UpdateFetchOutcome.ready;
  const UpdateFetch.damaged() : outcome = UpdateFetchOutcome.damaged, path = null;
  const UpdateFetch.failed() : outcome = UpdateFetchOutcome.failed, path = null;
  const UpdateFetch.restart() : outcome = UpdateFetchOutcome.restart, path = null;
  const UpdateFetch.declined() : outcome = UpdateFetchOutcome.declined, path = null;

  final UpdateFetchOutcome outcome;

  /// The checked APK, when [outcome] is ready.
  final String? path;
}

/// What a GET with an ETag came back with.
class WebAnswer {
  const WebAnswer(this.status, {this.body, this.etag});

  /// No answer: offline, or the server out of reach.
  const WebAnswer.none() : status = 0, body = null, etag = null;

  /// The HTTP status, 0 for no answer.
  final int status;

  /// The body of a 200.
  final List<int>? body;

  /// The ETag of a 200, for the next ask.
  final String? etag;
}

/// What [AppUpdate] needs of the network: three kinds of GET, so that a test needs none.
abstract interface class UpdateWeb {
  /// The body of a GET, or null when there is none: offline, refused, or anything but 200.
  Future<List<int>?> read(Uri uri);

  /// A GET that sends [etag] as If-None-Match: a 304 when the body has not changed since.
  Future<WebAnswer> ask(Uri uri, {String? etag});

  /// Writes the body of a GET to [path]. False when it did not get all of it. [progress] hears the
  /// bytes written so far and the total, -1 while the total is unknown.
  Future<bool> save(Uri uri, String path, {UpdateProgress? progress});
}

/// Bytes received so far, and the total or -1 when the server did not say it.
typedef UpdateProgress = void Function(int received, int total);

/// [UpdateWeb] on `dart:io`'s client. Only https; GitHub's redirect to its file store is followed.
class HttpUpdateWeb implements UpdateWeb {
  HttpUpdateWeb({this.timeout = const Duration(seconds: 20)});

  final Duration timeout;

  Future<HttpClientResponse?> _get(HttpClient client, Uri uri) async {
    final response = await _send(client, uri);
    if (response == null) return null;
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      return null;
    }
    return response;
  }

  Future<HttpClientResponse?> _send(HttpClient client, Uri uri, {String? etag}) async {
    if (uri.scheme != 'https') return null;
    final request = await client.getUrl(uri).timeout(timeout);
    // GitHub's API answers nothing without a name, and asks for this kind of answer.
    request.headers.set(HttpHeaders.userAgentHeader, 'Stafett');
    request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json, application/octet-stream');
    if (etag != null && etag.isNotEmpty) request.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    return request.close().timeout(timeout);
  }

  @override
  Future<WebAnswer> ask(Uri uri, {String? etag}) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final response = await _send(client, uri, etag: etag);
      if (response == null) return const WebAnswer.none();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return WebAnswer(response.statusCode);
      }
      final bytes = <int>[];
      await response.timeout(timeout).forEach(bytes.addAll);
      return WebAnswer(HttpStatus.ok, body: bytes, etag: response.headers.value(HttpHeaders.etagHeader));
    } on Object {
      return const WebAnswer.none();
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<List<int>?> read(Uri uri) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final response = await _get(client, uri);
      if (response == null) return null;
      final bytes = <int>[];
      await response.timeout(timeout).forEach(bytes.addAll);
      return bytes;
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<bool> save(Uri uri, String path, {UpdateProgress? progress}) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final response = await _get(client, uri);
      if (response == null) return false;
      final sink = File(path).openWrite();
      final total = response.contentLength;
      var received = 0;
      try {
        // A pause this long in the middle of the file is a lost connection.
        await sink.addStream(
          response.timeout(timeout).map((chunk) {
            received += chunk.length;
            progress?.call(received, total);
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      final length = response.contentLength;
      return length < 0 || File(path).lengthSync() == length;
    } on Object {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}

/// The highest release in GitHub's answer [releases] that is newer than [current] and has an APK
/// and its SHA-256. Drafts are left out. Null when there is none, or the answer is not a list.
UpdateOffer? newestOffer(Object? releases, String current) {
  if (releases is! List) return null;
  UpdateOffer? best;
  for (final release in releases) {
    if (release is! Map || release['draft'] == true) continue;
    final tag = release['tag_name'];
    if (tag is! String) continue;
    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    final newer = compareVersions(version, current);
    if (newer == null || newer <= 0) continue;
    if (best != null && compareVersions(version, best.version)! <= 0) continue;
    Uri? apk, sum;
    final assets = release['assets'];
    if (assets is! List) continue;
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'], url = asset['browser_download_url'];
      if (name is! String || url is! String) continue;
      final at = Uri.tryParse(url);
      if (at == null || at.scheme != 'https') continue;
      if (name.endsWith('.apk')) apk ??= at;
      if (name.endsWith('.apk.sha256')) sum ??= at;
    }
    if (apk == null || sum == null) continue;
    best = UpdateOffer(version: version, apk: apk, sha256: sum);
  }
  return best;
}

final RegExp _versionForm = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$');

/// Below 0 when [a] is the older version, 0 when they are the same, above 0 when [a] is the newer,
/// by the rules of semantic versioning: the numbers first, then a pre-release (`-beta.8`) is older
/// than its release and its parts are compared one by one, numbers as numbers. The build number
/// after `+` does not count. Null when either is not a version.
int? compareVersions(String a, String b) {
  final x = _versionForm.firstMatch(a), y = _versionForm.firstMatch(b);
  if (x == null || y == null) return null;
  for (var i = 1; i <= 3; i++) {
    final by = int.parse(x[i]!).compareTo(int.parse(y[i]!));
    if (by != 0) return by;
  }
  final p = x[4], q = y[4];
  if (p == null || q == null) return p == q ? 0 : (p == null ? 1 : -1);
  final ps = p.split('.'), qs = q.split('.');
  for (var i = 0; i < ps.length && i < qs.length; i++) {
    final m = int.tryParse(ps[i]), n = int.tryParse(qs[i]);
    final by = m != null && n != null
        ? m.compareTo(n)
        : m != null
        ? -1
        : n != null
        ? 1
        : ps[i].compareTo(qs[i]);
    if (by != 0) return by;
  }
  return ps.length.compareTo(qs.length);
}

/// How far the update the person asked for has come.
enum UpdateState {
  /// Nothing asked yet, or Android's installer has the APK.
  idle,

  /// The APK is being fetched and checked.
  downloading,

  /// The APK did not match its SHA-256: it was deleted, and nothing was installed.
  damaged,

  /// It could not be fetched, or the installer could not be opened.
  failed,

  /// Android first asks to allow installs from Stafett: its screen was opened.
  allow,

  /// Google Play has fetched it: the app restarts when the person says so.
  restart,
}

/// What Android's installer said when it was handed the APK.
enum InstallStart { started, allow, failed }

/// Android's package installer, behind the app's few lines of Android code.
abstract interface class Installer {
  /// A folder the APK can be saved in. Null where there is none.
  Future<String?> folder();

  /// Hands the checked APK at [path] to Android, which asks the person before it installs.
  Future<InstallStart> install(String path);

  /// Whether this build may install its own update: false in the Play build, whose manifest leaves
  /// out REQUEST_INSTALL_PACKAGES, and where nothing answers.
  Future<bool> canInstall();
}

/// The offer and the update as the screens show them: a band on the list, a line in Settings, and
/// a toast at the bottom until it is swiped away (backlog NEWCOMER-APP-50).
class Updates {
  Updates(this.check, this.installer);

  /// The setting that holds the version whose toast was swiped away.
  static const String toastGoneKey = 'update.toast.gone';

  final UpdateSource check;
  final Installer installer;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  Future<bool>? _allowed;
  Timer? _timer;
  String? _toastGone;
  UpdateOffer? _offer;
  UpdateState _state = UpdateState.idle;
  double? _progress;

  /// The release to offer. Once found it stays for this run: a later check that cannot reach GitHub
  /// does not take it away.
  UpdateOffer? get offer => _offer;
  UpdateState get state => _state;

  /// How much of the APK has come while [state] is [UpdateState.downloading], 0 to 1. Null while it
  /// is not known: before the size is known, and while the file is checked and handed to Android.
  double? get progress => _progress;

  /// The offer for the toast: [offer], unless the toast of that version or a newer one was put away.
  UpdateOffer? get toast {
    final offer = _offer, gone = _toastGone;
    if (offer == null || gone == null) return offer;
    return (compareVersions(offer.version, gone) ?? 1) > 0 ? offer : null;
  }

  /// The toast was swiped away, or tapped: it stays away for this version, across restarts.
  Future<void> putToastAway() async {
    final offer = _offer;
    if (offer == null) return;
    _toastGone = offer.version;
    _tell();
    await check.store.putSetting(toastGoneKey, offer.version);
  }

  /// The app is on the screen: [look] now, and every [AppUpdate.checkEvery] until [stop]. GitHub is
  /// asked only when [AppUpdate.check] finds it time.
  Future<void> start() async {
    if (_timer != null || !await (_allowed ??= installer.canInstall())) return;
    _timer ??= Timer.periodic(AppUpdate.checkEvery, (_) => look());
    await look();
  }

  /// The app left the screen.
  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// One event whenever [offer], [toast] or [state] changed.
  Stream<void> get changes => _changes.stream;

  void _tell() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Asks GitHub, as [AppUpdate.check] does, or Google Play in the Play build.
  Future<void> look({bool always = false}) async {
    if (!await (_allowed ??= installer.canInstall())) return;
    _toastGone ??= await check.store.setting(toastGoneKey);
    final found = await check.check(always: always);
    if (found == null || found == _offer) return;
    // The fetch under way ends first: the next look finds the newer one again.
    if (_state == UpdateState.downloading && !found.ready) return;
    final had = _offer;
    if (had != null) {
      final newer = compareVersions(found.version, had.version)!;
      if (newer < 0 || (newer == 0 && !found.ready)) return;
    }
    _offer = found;
    _state = found.ready ? UpdateState.restart : UpdateState.idle;
    _tell();
  }

  /// "Update": fetches and checks the APK, then hands it to Android's installer. From Google Play it
  /// is fetched first, and the next press restarts the app into it.
  Future<void> update() async {
    final offer = _offer;
    if (offer == null || _state == UpdateState.downloading) return;
    if (_state == UpdateState.restart) {
      if (await installer.install('') == InstallStart.started) return;
      _state = UpdateState.failed;
      _tell();
      return;
    }
    _state = UpdateState.downloading;
    _progress = null;
    _tell();
    final folder = await installer.folder();
    final fetched = folder == null ? const UpdateFetch.failed() : await check.fetch(offer, folder, progress: _heard);
    // The check of the file and the hand-off to Android have no size: the bar goes back to waiting.
    _progress = null;
    switch (fetched.outcome) {
      case UpdateFetchOutcome.damaged:
        _state = UpdateState.damaged;
      case UpdateFetchOutcome.failed:
        _state = UpdateState.failed;
      case UpdateFetchOutcome.restart:
        _state = UpdateState.restart;
      case UpdateFetchOutcome.declined:
        _state = UpdateState.idle;
      case UpdateFetchOutcome.ready:
        _state = switch (await installer.install(fetched.path!)) {
          InstallStart.started => UpdateState.idle,
          InstallStart.allow => UpdateState.allow,
          InstallStart.failed => UpdateState.failed,
        };
    }
    _tell();
  }

  /// One step of the download. The screens hear a change only once per whole percent.
  void _heard(int received, int total) {
    if (total <= 0) return;
    final now = (received.clamp(0, total) * 100 ~/ total) / 100;
    if (now == _progress) return;
    _progress = now;
    _tell();
  }

  Future<void> dispose() {
    stop();
    return _changes.close();
  }
}
