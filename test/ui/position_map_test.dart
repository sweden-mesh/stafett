import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:stafett/src/app/map_tiles.dart';
import 'package:stafett/src/ui/screens/repeater_controls.dart';
import 'package:stafett/src/ui/stafett_app.dart';
import 'package:stafett/src/ui/widgets/position_map.dart';

import '../app/map_tiles_test.dart' show FakeTileWeb;
import 'first_run_support.dart';
import 'my_radio_service_test.dart' show changed, kept;
import 'my_radio_test.dart' show openApp, openMyRadio;
import 'repeater_card_test.dart';
import 'repeater_controls_test.dart' show keepSettings, tapVisible;
import 'repeater_status_test.dart' show openOwner;
import 'support.dart';

/// A PNG of [width] by [height] in one byte a colour, drawn by [paint] (x, y → RGB): enough of a
/// map for a golden, made here so that no test reaches the network.
Uint8List png(int width, int height, (int, int, int) Function(int x, int y) paint) {
  int crc(List<int> bytes) {
    var c = 0xFFFFFFFF;
    for (final b in bytes) {
      c ^= b;
      for (var k = 0; k < 8; k++) {
        c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
    }
    return c ^ 0xFFFFFFFF;
  }

  List<int> u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];
  List<int> chunk(String type, List<int> data) {
    final typed = [...type.codeUnits, ...data];
    return [...u32(data.length), ...typed, ...u32(crc(typed))];
  }

  final rows = <int>[];
  for (var y = 0; y < height; y++) {
    rows.add(0);
    for (var x = 0; x < width; x++) {
      final (r, g, b) = paint(x, y);
      rows.addAll([r, g, b]);
    }
  }
  return Uint8List.fromList([
    137, 80, 78, 71, 13, 10, 26, 10,
    ...chunk('IHDR', [...u32(width), ...u32(height), 8, 2, 0, 0, 0]),
    ...chunk('IDAT', ZLibEncoder().convert(rows)),
    ...chunk('IEND', []),
  ]);
}

/// A made-up tile: land, a road each way placed by the tile's number, and water on some tiles.
Uint8List fakeTile(Uri uri) {
  final [_, x, y] = [for (final part in uri.pathSegments) int.parse(part.split('.').first)];
  final across = (37 * x + 11 * y) % 200 + 28;
  final down = (53 * y + 17 * x) % 200 + 28;
  final water = (x + y) % 3 == 0;
  return png(256, 256, (px, py) {
    if ((py - across).abs() < 4 || (px - down).abs() < 4) return (255, 255, 255);
    if (water && px + py < 200) return (190, 214, 230);
    return (236, 239, 232);
  });
}

void main() {
  setUpAll(loadFonts);

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('stafett-position-map'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(CardRig, FakeTileWeb)> openWithMap(WidgetTester tester, {ThemeMode mode = ThemeMode.light}) async {
    final web = FakeTileWeb(body: fakeTile);
    final card = await openOwner(
      tester,
      mode: mode,
      before: (c) {
        keepSettings(c);
        c.rig.app.mapTiles = MapTiles(web, c.rig.store, '${dir.path}/tiles');
      },
    );
    await tester.ensureVisible(find.byKey(const Key('ctl-map')));
    await changed(tester);
    return (card, web);
  }

  String field(WidgetTester tester, String part) => tester.widget<TextField>(find.byKey(Key('ctl-$part'))).controller!.text;
  LatLng pin(WidgetTester tester) =>
      tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers.single.point;

  test('a position from the two numbers: none for 0,0, for a number off the globe, or for no number', () {
    expect(positionOf('57.7631', ' 14.1902'), const LatLng(57.7631, 14.1902));
    expect(positionOf('0', '0'), isNull);
    expect(positionOf('0', '14.19'), isNotNull, reason: 'one zero is a place');
    expect(positionOf('91', '14'), isNull);
    expect(positionOf('57', '-181'), isNull);
    expect(positionOf('', '14'), isNull);
  });

  testWidgets('the map: the pin where the repeater is, the attribution visible, and tiles only from the tile server', (tester) async {
    final (_, web) = await openWithMap(tester);
    expect(pin(tester), const LatLng(57.7631, 14.1902));
    final attribution = find.byKey(const Key('ctl-map-attribution'));
    expect(tester.widget<Text>(attribution).data, '© OpenStreetMap contributors');
    final map = tester.getRect(find.byKey(const Key('ctl-map')));
    expect(map.contains(tester.getRect(attribution).bottomRight - const Offset(1, 1)), isTrue);
    expect(attribution.hitTestable(), findsOneWidget, reason: 'nothing covers it');
    expect(web.asked, isNotEmpty);
    expect(web.asked.map((uri) => uri.host).toSet(), {'tile.openstreetmap.org'});
    expect(web.asked.map((uri) => uri.pathSegments.first).toSet(), {'${PositionMap.pinZoom.toInt()}'});
    expect(web.asked.length, lessThan(20), reason: 'what the map shows, and no more');
  });

  testWidgets('a tap on the map moves the pin, writes the numbers, and Save sends set lat and set lon', (tester) async {
    final (card, _) = await openWithMap(tester);
    final centre = tester.getCenter(find.byKey(const Key('ctl-map')));
    // The map opens on the pin; 100 px east is further east on the same latitude.
    await tester.tapAt(centre + const Offset(100, 0));
    await changed(tester);
    final lat = double.parse(field(tester, 'lat'));
    final lon = double.parse(field(tester, 'lon'));
    expect(lat, closeTo(57.7631, 0.0002));
    expect(lon, greaterThan(14.1902 + 0.003));
    expect(field(tester, 'lon'), matches(RegExp(r'^\d+\.\d{5}$')));
    expect(pin(tester), LatLng(lat, lon));
    await tapVisible(tester, find.byKey(const Key('ctl-position-save')));
    for (var round = 0; round < 10 && !card.far.lines.last.startsWith('set lon'); round++) {
      await changed(tester);
    }
    expect(card.far.lines.reversed.take(2).toList().reversed, ['set lat ${field(tester, 'lat')}', 'set lon ${field(tester, 'lon')}']);
    for (var round = 0; round < 10 && find.byKey(const Key('ctl-position-note')).evaluate().isEmpty; round++) {
      await changed(tester);
    }
    expect(find.byKey(const Key('ctl-position-note')), findsOneWidget);
  });

  testWidgets('a number typed moves the pin; one the map cannot show takes the pin away', (tester) async {
    await openWithMap(tester);
    await tester.enterText(find.byKey(const Key('ctl-lat')), '57.78');
    await tester.pump();
    expect(pin(tester), const LatLng(57.78, 14.1902));
    await tester.enterText(find.byKey(const Key('ctl-lat')), '99');
    await tester.pump();
    expect(find.byKey(const Key('ctl-map-pin')), findsNothing);
  });

  testWidgets('without map tiles the position is the two numbers, as before', (tester) async {
    await openOwner(tester, before: keepSettings);
    expect(find.byKey(const Key('ctl-map')), findsNothing);
    expect(find.byKey(const Key('ctl-lat')), findsOneWidget);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('how the position with its map looks (${mode.name}, mockup 09)', (tester) async {
      await openWithMap(tester, mode: mode);
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('ctl-map'))), alignment: 0.15);
      await changed(tester);
      await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/repeater_position_map_${mode.name}.png'));
    });
  }

  group('Settings: keep map tiles for offline use', () {
    testWidgets('off at the start; the switch is kept in the settings, and Clear deletes the kept tiles', (tester) async {
      final web = FakeTileWeb(size: 1200000);
      final rig = await openRig(tester, kept: kept);
      final tiles = rig.app.mapTiles = MapTiles(web, rig.store, '${dir.path}/tiles');
      await openMyRadio(tester, rig);
      await openApp(tester);
      expect(find.byKey(const Key('map-keep-off')), findsOneWidget);
      expect(find.text('Map tiles are kept only while Stafett is open.'), findsOneWidget);
      expect(find.byKey(const Key('map-clear')), findsNothing, reason: 'nothing is kept');

      await tester.tap(find.byKey(const Key('map-keep-switch')));
      await changed(tester);
      expect(await tester.runAsync(() => rig.store.setting(MapTiles.keepKey)), 'on');
      expect(find.byKey(const Key('map-keep-on')), findsOneWidget);
      expect(find.text('Map tiles you have seen stay on the phone, up to 50 MB, so the map also works without the internet.'), findsOneWidget);

      // A tile the map showed meanwhile, then the screen opened again.
      await tester.runAsync(() => tiles.tile(14, 1, 2));
      await tester.pageBack();
      await changed(tester);
      await tester.pageBack();
      await changed(tester);
      await tester.tap(find.byKey(const Key('status-line')));
      await changed(tester);
      await openApp(tester);
      expect(find.byKey(const Key('map-keep-on')), findsOneWidget);
      expect(find.text('Clear map tiles (1.2 MB)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('map-clear')));
      await changed(tester);
      expect(find.byKey(const Key('map-clear')), findsNothing);
      expect(await tester.runAsync(tiles.size), 0);
      expect(find.byKey(const Key('map-keep-on')), findsOneWidget, reason: 'clearing leaves the switch on');
    });

    testWidgets('a phone with no map shows no such switch', (tester) async {
      final rig = await openRig(tester, kept: kept);
      await openMyRadio(tester, rig);
      await openApp(tester);
      expect(find.byKey(const Key('map-keep-switch')), findsNothing);
    });
  });
}
