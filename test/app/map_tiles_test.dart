import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/map_tiles.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

/// A tile server with no network: each tile is [size] bytes, and [offline] answers nothing.
class FakeTileWeb implements TileWeb {
  FakeTileWeb({this.size = 1000, this.body});

  final int size;

  /// The tile's bytes for a [Uri]; by default [size] bytes of the zoom level.
  final Uint8List Function(Uri uri)? body;
  bool offline = false;
  final List<Uri> asked = [];

  @override
  Future<Uint8List?> get(Uri uri) async {
    asked.add(uri);
    if (offline) return null;
    return body?.call(uri) ?? Uint8List.fromList(List.filled(size, int.parse(uri.pathSegments.first)));
  }
}

void main() {
  late Directory dir;
  late MemoryChatStore store;
  late FakeTileWeb web;
  var now = DateTime(2026, 12, 20, 12);

  MapTiles tiles({int cap = MapTiles.defaultCap}) => MapTiles(web, store, '${dir.path}/map-tiles', cap: cap, now: () => now);
  List<String> kept() => Directory('${dir.path}/map-tiles').existsSync()
      ? (Directory('${dir.path}/map-tiles').listSync().map((f) => f.path.split('/').last).toList()..sort())
      : [];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stafett-map-tiles');
    store = MemoryChatStore();
    web = FakeTileWeb();
    now = DateTime(2026, 12, 20, 12);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a tile comes from OpenStreetMap\'s tile server, and the User-Agent names Stafett and its version', () async {
    expect(await tiles().tile(14, 8907, 4789), hasLength(1000));
    expect(web.asked, [Uri.parse('https://tile.openstreetmap.org/14/8907/4789.png')]);
    expect(HttpTileWeb.userAgent, startsWith('Stafett/0.1.0'));
    expect(HttpTileWeb.userAgent, contains('https://github.com/sweden-mesh/stafett'));
  });

  test('off, the start: nothing is written to the phone, and each showing asks the server', () async {
    final map = tiles();
    expect(await map.keeping(), isFalse);
    await map.tile(14, 1, 2);
    await map.tile(14, 1, 2);
    expect(kept(), isEmpty);
    expect(web.asked, hasLength(2), reason: 'only the picture cache of the running app holds it');
    web.offline = true;
    expect(await map.tile(14, 1, 2), isNull);
  });

  test('the switch is kept among the settings, and read back by a new start', () async {
    await tiles().keep(true);
    expect(await store.setting(MapTiles.keepKey), 'on');
    expect(await tiles().keeping(), isTrue);
    await tiles().keep(false);
    expect(await tiles().keeping(), isFalse);
  });

  test('on: a tile is kept, used without asking for 7 days, then asked for again, and kept still when offline', () async {
    final map = tiles();
    await map.keep(true);
    await map.tile(14, 1, 2);
    expect(kept(), ['14-1-2.png']);
    now = now.add(const Duration(days: 6, hours: 23));
    expect(await map.tile(14, 1, 2), hasLength(1000));
    expect(web.asked, hasLength(1));
    now = now.add(const Duration(hours: 2));
    web.offline = true;
    expect(await map.tile(14, 1, 2), hasLength(1000), reason: 'offline, the old one is better than none');
    expect(web.asked, hasLength(2));
  });

  test('the cap: past it the tiles fetched longest ago go first, and the rest fit', () async {
    final map = tiles(cap: 3500);
    await map.keep(true);
    for (var x = 0; x < 5; x++) {
      now = now.add(const Duration(minutes: 1));
      await map.tile(14, x, 0);
    }
    expect(kept(), ['14-2-0.png', '14-3-0.png', '14-4-0.png']);
    expect(await map.size(), 3000);
  });

  test('"Clear map tiles" and switching off both delete every kept tile', () async {
    final map = tiles();
    await map.keep(true);
    await map.tile(14, 1, 2);
    await map.tile(14, 1, 3);
    expect(await map.size(), 2000);
    await map.clear();
    expect(kept(), isEmpty);
    expect(await map.keeping(), isTrue, reason: 'clearing leaves the switch as it is');
    await map.tile(14, 1, 2);
    await map.keep(false);
    expect(kept(), isEmpty);
    expect(await map.size(), 0);
  });
}
