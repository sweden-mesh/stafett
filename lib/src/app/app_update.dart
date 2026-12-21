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
///   that is higher than the app's own ([compareVersions]) and has both files. At the start it asks
///   at most once a day ([AppUpdate.checkEvery], the time kept among the store's settings); from
///   Settings it asks every time. Offline, refused (GitHub allows 60 unsigned reads an hour), an
///   answer it cannot read, or nothing newer: no offer, and nothing is said;
/// - [AppUpdate.fetch] saves the APK and keeps it only when its SHA-256 is the one the release
///   gives. A file that does not match is deleted and never handed to the installer;
/// - nothing is installed without the person: the tap on "Update", then Android's own question.
class AppUpdate {
  AppUpdate(this.web, this.store, {DateTime Function() now = DateTime.now, this.current = stafettVersion, Uri? releases})
    : _now = now,
      releases = releases ?? releasesUri;

  /// The newest releases first, pre-releases among them.
  static final Uri releasesUri = Uri.parse('https://api.github.com/repos/sweden-mesh/stafett/releases?per_page=10');

  /// The start asks no more often than this.
  static const Duration checkEvery = Duration(days: 1);

  /// The setting that holds when the last check was made, in milliseconds since the epoch.
  static const String checkedKey = 'update.checked';

  final UpdateWeb web;
  final ChatStore store;
  final String current;
  final Uri releases;
  final DateTime Function() _now;

  /// The release to offer, or null. [always] asks even when the last check is less than
  /// [checkEvery] ago.
  Future<UpdateOffer?> check({bool always = false}) async {
    try {
      final now = _now();
      final last = int.tryParse(await store.setting(checkedKey) ?? '');
      if (!always && last != null) {
        final since = now.difference(DateTime.fromMillisecondsSinceEpoch(last));
        if (!since.isNegative && since < checkEvery) return null;
      }
      await store.putSetting(checkedKey, '${now.millisecondsSinceEpoch}');
      final body = await web.read(releases);
      if (body == null) return null;
      return newestOffer(jsonDecode(utf8.decode(body)), current);
    } on Object {
      return null;
    }
  }

  /// Saves the APK of [offer] in [folder] and checks it against the release's SHA-256. [progress]
  /// hears the bytes received so far and the total, -1 while the total is unknown.
  Future<UpdateFetch> fetch(UpdateOffer offer, String folder, {UpdateProgress? progress}) async {
    final path = '$folder/stafett-${offer.version}.apk';
    final file = File(path);
    try {
      final said = await web.read(offer.sha256);
      final wanted = said == null ? null : RegExp('^[0-9a-fA-F]{64}').stringMatch(utf8.decode(said, allowMalformed: true).trim());
      if (wanted == null) return const UpdateFetch.failed();
      if (!await web.save(offer.apk, path, progress: progress)) {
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

/// A release newer than the app, with the two files to fetch.
class UpdateOffer {
  const UpdateOffer({required this.version, required this.apk, required this.sha256});

  /// As the app writes its own: `0.1.0-beta.9`, without the tag's `v`.
  final String version;
  final Uri apk;
  final Uri sha256;

  @override
  bool operator ==(Object other) => other is UpdateOffer && other.version == version && other.apk == apk && other.sha256 == sha256;

  @override
  int get hashCode => Object.hash(version, apk, sha256);

  @override
  String toString() => 'UpdateOffer($version)';
}

/// What became of a fetch.
enum UpdateFetchOutcome { ready, damaged, failed }

class UpdateFetch {
  const UpdateFetch.ready(String this.path) : outcome = UpdateFetchOutcome.ready;
  const UpdateFetch.damaged() : outcome = UpdateFetchOutcome.damaged, path = null;
  const UpdateFetch.failed() : outcome = UpdateFetchOutcome.failed, path = null;

  final UpdateFetchOutcome outcome;

  /// The checked APK, when [outcome] is ready.
  final String? path;
}

/// What [AppUpdate] needs of the network: two kinds of GET, so that a test needs none.
abstract interface class UpdateWeb {
  /// The body of a GET, or null when there is none: offline, refused, or anything but 200.
  Future<List<int>?> read(Uri uri);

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
    if (uri.scheme != 'https') return null;
    final request = await client.getUrl(uri).timeout(timeout);
    // GitHub's API answers nothing without a name, and asks for this kind of answer.
    request.headers.set(HttpHeaders.userAgentHeader, 'Stafett');
    request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json, application/octet-stream');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      return null;
    }
    return response;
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
}

/// What Android's installer said when it was handed the APK.
enum InstallStart { started, allow, failed }

/// Android's package installer, behind the app's few lines of Android code.
abstract interface class Installer {
  /// A folder the APK can be saved in. Null where there is none.
  Future<String?> folder();

  /// Hands the checked APK at [path] to Android, which asks the person before it installs.
  Future<InstallStart> install(String path);
}

/// The offer and the update as the screens show them: a band on the list and a line in Settings.
class Updates {
  Updates(this.check, this.installer);

  final AppUpdate check;
  final Installer installer;
  final StreamController<void> _changes = StreamController<void>.broadcast();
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

  /// One event whenever [offer] or [state] changed.
  Stream<void> get changes => _changes.stream;

  void _tell() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Asks GitHub, as [AppUpdate.check] does.
  Future<void> look({bool always = false}) async {
    final found = await check.check(always: always);
    if (found == null || found == _offer) return;
    final had = _offer;
    if (had != null && compareVersions(found.version, had.version)! <= 0) return;
    _offer = found;
    _state = UpdateState.idle;
    _tell();
  }

  /// "Update": fetches and checks the APK, then hands it to Android's installer.
  Future<void> update() async {
    final offer = _offer;
    if (offer == null || _state == UpdateState.downloading) return;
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

  Future<void> dispose() => _changes.close();
}
