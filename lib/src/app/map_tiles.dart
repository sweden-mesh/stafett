import 'dart:io';
import 'dart:typed_data';

import '../store/chat_store.dart';
import 'version.dart';

/// The map's pictures, for a repeater owner's map of its position (backlog NEWCOMER-APP-35). No
/// Flutter in it.
///
/// The rules (operator 2026-12-20: "tiles downloaded are OK. allow for offline caching option also"):
/// - a tile is fetched from OpenStreetMap's tile server only when the map shows it, never ahead of
///   time, and with a User-Agent that names Stafett ([HttpTileWeb]), as the server's usage policy
///   asks (https://operations.osmfoundation.org/policies/tiles/);
/// - with "Keep map tiles for offline use" off (the start), nothing is written to the phone: a
///   tile lives only in the picture cache of the running app;
/// - with it on, each fetched tile is kept in [folder], at most [cap] bytes in all: past that, the
///   tiles fetched longest ago go first. A kept tile younger than [fresh] is used without asking
///   the server; an older one is fetched again, and still used when the phone is offline;
/// - switching it off, or "Clear map tiles", deletes every kept tile.
class MapTiles {
  MapTiles(this.web, this.store, this.folder, {this.cap = defaultCap, DateTime Function() now = DateTime.now}) : _now = now;

  /// The most the kept tiles take, 50 MB: some 2,000 tiles, a county and its towns close up.
  static const int defaultCap = 50 * 1000 * 1000;

  /// How long a kept tile is used without asking again: the tile server's own advice is at least
  /// 7 days.
  static const Duration fresh = Duration(days: 7);

  /// The closest zoom the tile server draws.
  static const int maxZoom = 19;

  /// The setting that holds whether tiles are kept: `on`, or anything else for off.
  static const String keepKey = 'map.offline';

  final TileWeb web;
  final ChatStore store;

  /// Where kept tiles are written, one file a tile: `<z>-<x>-<y>.png`.
  final String folder;
  final int cap;
  final DateTime Function() _now;
  bool? _keep;

  /// Where tile [z]/[x]/[y] is fetched from.
  static Uri tileUri(int z, int x, int y) => Uri.parse('https://tile.openstreetmap.org/$z/$x/$y.png');

  /// Whether fetched tiles are kept on the phone.
  Future<bool> keeping() async => _keep ??= await store.setting(keepKey) == 'on';

  /// Switches keeping on or off. Off deletes the kept tiles.
  Future<void> keep(bool on) async {
    await store.putSetting(keepKey, on ? 'on' : 'off');
    _keep = on;
    if (!on) await clear();
  }

  /// The bytes the kept tiles take.
  Future<int> size() async => _files().fold<int>(0, (all, file) => all + file.lengthSync());

  /// Deletes every kept tile.
  Future<void> clear() async {
    for (final file in _files()) {
      file.deleteSync();
    }
  }

  /// The PNG of tile [z]/[x]/[y], or null when there is none: offline with nothing kept, or refused.
  Future<Uint8List?> tile(int z, int x, int y) async {
    final keep = await keeping();
    final file = File('$folder/$z-$x-$y.png');
    final kept = keep && file.existsSync() ? file : null;
    if (kept != null && _now().difference(kept.lastModifiedSync()) < fresh) return kept.readAsBytesSync();
    final fetched = await web.get(tileUri(z, x, y));
    if (fetched == null) return kept?.readAsBytesSync();
    // Keeping may have been switched off while the tile was on its way.
    if (keep && await keeping()) {
      Directory(folder).createSync(recursive: true);
      file.writeAsBytesSync(fetched);
      file.setLastModifiedSync(_now());
      _trim();
    }
    return fetched;
  }

  /// The kept tiles, the one fetched longest ago first.
  List<File> _files() {
    final dir = Directory(folder);
    if (!dir.existsSync()) return [];
    final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.png')).toList();
    final when = {for (final file in files) file.path: file.lastModifiedSync()};
    return files..sort((a, b) => when[a.path]!.compareTo(when[b.path]!));
  }

  /// Deletes the oldest kept tiles until all of them fit in [cap].
  void _trim() {
    final files = _files();
    var total = files.fold<int>(0, (all, file) => all + file.lengthSync());
    for (final file in files) {
      if (total <= cap) break;
      total -= file.lengthSync();
      file.deleteSync();
    }
  }
}

/// What [MapTiles] needs of the network: one GET, so that a test needs none.
abstract interface class TileWeb {
  /// The body of a GET, or null when there is none: offline, refused, or anything but 200.
  Future<Uint8List?> get(Uri uri);
}

/// [TileWeb] on `dart:io`'s client, one client kept for all tiles, so that the connection is reused.
class HttpTileWeb implements TileWeb {
  HttpTileWeb({this.timeout = const Duration(seconds: 15)});

  /// The usage policy asks for a User-Agent that names the app and how to reach its makers.
  static const String userAgent = 'Stafett/$stafettVersion (+https://github.com/sweden-mesh/stafett)';

  final Duration timeout;
  late final HttpClient _client = HttpClient()
    ..connectionTimeout = timeout
    ..userAgent = userAgent;

  @override
  Future<Uint8List?> get(Uri uri) async {
    if (uri.scheme != 'https') return null;
    try {
      final request = await _client.getUrl(uri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await response.timeout(timeout).forEach(bytes.add);
      return bytes.takeBytes();
    } on Object {
      return null;
    }
  }
}
