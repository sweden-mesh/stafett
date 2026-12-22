import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:stafett/src/app/map_tiles.dart';
import 'package:stafett/src/app/message_hops.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/ui/screens/map_screen.dart';
import 'package:stafett/src/ui/screens/person_screen.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import '../app/map_tiles_test.dart' show FakeTileWeb;
import '../radio/support.dart';
import 'chat_screen_test.dart' show openChat, openWay, trailId;
import 'my_radio_service_test.dart' show changed;
import 'person_screen_test.dart' show pageFromPeople, tallWithPlace;
import 'position_map_test.dart' show fakeTile;
import 'screens_test.dart' show really;
import 'support.dart';

/// Positions and maps: a person's page shows where they are on a map, and "How this message
/// travelled" the way on a map (backlog NEWCOMER-APP-53).
void main() {
  setUpAll(loadFonts);

  late Directory dir;
  late FakeTileWeb web;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('stafett-places-map');
    web = FakeTileWeb(body: fakeTile);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void giveTiles(Scene scene) => scene.bench.app.mapTiles = MapTiles(web, scene.store, '${dir.path}/tiles');
  List<LatLng> pins(WidgetTester tester, Finder map) => [
    for (final layer in tester.widgetList<MarkerLayer>(find.descendant(of: map, matching: find.byType(MarkerLayer))))
      for (final marker in layer.markers) marker.point,
  ];
  Iterable<Polyline> lines(WidgetTester tester, Finder map) => [
    for (final layer in tester.widgetList<PolylineLayer>(find.descendant(of: map, matching: find.byType(PolylineLayer))))
      ...layer.polylines,
  ];
  final full = find.byKey(const Key('map-full'));

  group('a person\'s page', () {
    Future<Scene> withPlace(WidgetTester tester, {bool tiles = true, ThemeMode mode = ThemeMode.light}) async {
      final scene = await really(tester, () => Scene.open(radio: meshRadio()..contacts[0] = tallWithPlace()));
      if (tiles) giveTiles(scene);
      await pageFromPeople(tester, scene: scene, mode: mode);
      await changed(tester);
      return scene;
    }

    testWidgets('keeps the numbers, and under them a small map with a pin where they are', (tester) async {
      await withPlace(tester);
      final map = find.byKey(const Key('person-map'));
      expect(tester.widget<Text>(find.byKey(const Key('person-place'))).data, '57.783, 14.162');
      expect(map, findsOneWidget);
      expect(tester.getTopLeft(map).dy, greaterThan(tester.getBottomLeft(find.byKey(const Key('person-place'))).dy), reason: 'under the numbers');
      expect(pins(tester, map), [const LatLng(57.782614, 14.1619)]);
      expect(lines(tester, map), isEmpty);
      expect(web.asked.map((uri) => uri.host).toSet(), {'tile.openstreetmap.org'}, reason: 'the faked tiles, from the tile server only');
    });

    testWidgets('a tap on the small map opens it the whole screen big, with the pin and the name; back is the page', (tester) async {
      await withPlace(tester);
      await tester.tap(find.byKey(const Key('person-map')));
      await changed(tester);
      expect(find.byType(MapScreen), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text(tall)), findsOneWidget);
      expect(pins(tester, full), [const LatLng(57.782614, 14.1619)]);
      expect(lines(tester, full), isEmpty, reason: 'one place, no line');
      expect(find.byKey(const Key('map-left-out')), findsNothing);
      await tester.pageBack();
      await changed(tester);
      expect(find.byType(PersonScreen), findsOneWidget);
    });

    testWidgets('no position shared: no map, only the words', (tester) async {
      // The page from the direct chat's top bar, as pageFromChat opens it, with the tiles given first.
      final scene = await really(tester, () => Scene.open());
      giveTiles(scene);
      await scene.heardFrom(hillContact, 'Are you there?');
      await openChat(tester, scene, hill);
      await tester.tap(find.byKey(const Key('bar-person')));
      await changed(tester);
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('person-place'))).data, 'No position shared');
      expect(find.byKey(const Key('person-map')), findsNothing);
    });

    testWidgets('a phone with no map shows the numbers only', (tester) async {
      await withPlace(tester, tiles: false);
      expect(find.byKey(const Key('person-place')), findsOneWidget);
      expect(find.byKey(const Key('person-map')), findsNothing);
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how the page with its map looks, ${mode.name}', (tester) async {
        await withPlace(tester, mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/person_map_${mode.name}.png'));
      });
    }
  });

  group('the way a message travelled', () {
    // Invented places. The mast at 57.0 N 14.0 E and the ridge half a degree east are known; 5A fits
    // two radios that both say where they are, 0E fits none, and the hut gives no position.
    const mastAt = LatLng(57.0, 14.0), ridgeAt = LatLng(57.0, 14.5), townAt = LatLng(57.5, 14.2);

    /// A group message that passed [hops], with the tiles given or not, and "Advanced" open.
    Future<Scene> passed(WidgetTester tester, List<int> hops, {bool tiles = true, ThemeMode mode = ThemeMode.light}) async {
      final radio = meshRadio()
        ..contacts.removeWhere((c) => c[1] == 120)
        ..contacts.addAll([
          contactFrame(seed: 120, name: mast, type: 2, lat: 57000000, lon: 14000000),
          contactFrame(seed: 0x5B, name: 'SE-XXX-Ridge-5B01', type: 2, lat: 57000000, lon: 14500000),
          contactFrame(seed: 0x5A, name: 'SE-XXX-Lake-5A01', type: 2, lat: 57200000, lon: 14100000),
          contactFrame(seed: 0x5A, name: 'SE-XXX-Harbour-5A77', type: 2, lat: 55000000, lon: 14000000)..[9] = 0xEE,
          contactFrame(seed: 0x5C, name: 'SE-XXX-Hut-5C01', type: 2),
          contactFrame(seed: 0x5D, name: 'SE-XXX-Town-5D01', type: 2, lat: 57500000, lon: 14200000),
        ]);
      final scene = await really(tester, () => Scene.open(radio: radio));
      if (tiles) giveTiles(scene);
      await really(
        tester,
        () => scene.store.addIncoming(
          trailId,
          IncomingMessage.parse(Uint8List.fromList(channelMessageFrame(channel: trailSlot.index, text: '$lake: The long way', time: 9, pathLength: hops.length))),
          title: '#vandring',
          hops: Uint8List.fromList(hops),
        ),
      );
      await openChat(tester, scene, '#vandring', mode: mode);
      await openWay(tester, 'The long way');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('way-advanced')));
      await tester.pumpAndSettle();
      return scene;
    }

    final all = [120, 0x5A, 0x5B, 0x0E, 0x5C, 0x5D];

    test('on the map: each relay that is one known radio with a position, in order; the rest left out and counted', () {
      const known = WayHop('77', [WayRadio('A', latitude: 57, longitude: 14)]);
      const second = WayHop('5B', [WayRadio('B', latitude: 57, longitude: 14.5)]);
      const twoFit = WayHop('5A', [WayRadio('C', latitude: 57.2, longitude: 14.1), WayRadio('D', latitude: 55, longitude: 14)]);
      const none = WayHop('0E', []);
      const noPlace = WayHop('5C', [WayRadio('E')]);
      final onMap = wayOnMap([known, twoFit, none, noPlace, second]);
      expect([for (final radio in onMap.radios) radio.name], ['A', 'B'], reason: 'the order the message passed them');
      expect(onMap.leftOut, 3);
      expect(wayOnMap([second, known]).radios.map((r) => r.name), ['B', 'A']);
      expect(wayOnMap([twoFit]).radios, isEmpty, reason: 'never a guess between two radios with the same bytes');
      expect(wayOnMap([twoFit]).leftOut, 1);
      expect(wayOnMap(const []).leftOut, 0);
    });

    testWidgets('a position under "Advanced" opens a map with a line through the relays in order, a pin each, and how many are left out', (tester) async {
      await passed(tester, all);
      final place = find.byKey(const Key('way-place-0-0'));
      expect(tester.widget<Text>(place).data, '57.0000, 14.0000');
      await tester.tap(place);
      await changed(tester);
      expect(find.byType(MapScreen), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('How this message travelled')), findsOneWidget);
      expect(pins(tester, full), [mastAt, ridgeAt, townAt], reason: 'sender\'s side first; the two radios 5A fits are not guessed');
      expect(lines(tester, full).single.points, [mastAt, ridgeAt, townAt]);
      expect(tester.widget<Text>(find.byKey(const Key('map-left-out'))).data, '3 relays on the way have no known position and are not on the map.');
      expect(web.asked.map((uri) => uri.host).toSet(), {'tile.openstreetmap.org'});
      await tester.pageBack();
      await changed(tester);
      expect(find.byKey(const Key('way-codes')), findsOneWidget, reason: 'back is the sheet');
    });

    testWidgets('one relay left out is said in the singular; a later position opens the same map', (tester) async {
      await passed(tester, [120, 0x0E, 0x5B]);
      await tester.tap(find.byKey(const Key('way-place-2-0')));
      await changed(tester);
      expect(pins(tester, full), [mastAt, ridgeAt]);
      expect(tester.widget<Text>(find.byKey(const Key('map-left-out'))).data, '1 relay on the way has no known position and is not on the map.');
    });

    testWidgets('all on the map: no words about any left out', (tester) async {
      await passed(tester, [0x5B, 120]);
      await tester.tap(find.byKey(const Key('way-place-0-0')));
      await changed(tester);
      expect(lines(tester, full).single.points, [ridgeAt, mastAt]);
      expect(find.byKey(const Key('map-left-out')), findsNothing);
    });

    testWidgets('no relay with a known position: the positions shown are words, not a way to a map', (tester) async {
      await passed(tester, [0x5A, 0x0E, 0x5C]);
      expect(find.text('57.2000, 14.1000'), findsOneWidget, reason: 'the positions of the two that fit stay under "Advanced"');
      expect(find.byKey(const Key('way-place-0-0')), findsNothing);
      await tester.tap(find.text('57.2000, 14.1000'));
      await changed(tester);
      expect(find.byType(MapScreen), findsNothing);
    });

    testWidgets('a phone with no map: the positions are words', (tester) async {
      await passed(tester, all, tiles: false);
      expect(find.text('57.0000, 14.0000'), findsOneWidget);
      expect(find.byKey(const Key('way-place-0-0')), findsNothing);
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how the map of the way looks, ${mode.name}', (tester) async {
        await passed(tester, all, mode: mode);
        await tester.tap(find.byKey(const Key('way-place-0-0')));
        await changed(tester);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/way_map_${mode.name}.png'));
      });
    }
  });
}
