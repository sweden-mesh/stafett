import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:stafett/src/app/map_tiles.dart';
import 'package:stafett/src/app/message_hops.dart';
import 'package:stafett/src/firstrun/phone_country.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/store/chat_store.dart' show ConversationId;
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
    // A tile an earlier test left loading stays pending in the image cache, and never comes.
    imageCache
      ..clear()
      ..clearLiveImages();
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

  /// The tiles are read from disk and drawn on the real event loop: a golden waits until every
  /// tile on the map has its picture. Now and then a tile's picture never comes in a widget test,
  /// whatever the wait; then the map is closed and opened again by [reopen], at most six times.
  Future<void> tilesIn(WidgetTester tester, Future<void> Function() reopen) async {
    bool drawn() {
      final images = tester.widgetList<RawImage>(find.descendant(of: full, matching: find.byType(RawImage)));
      return images.isNotEmpty && images.every((image) => image.image != null);
    }

    for (var attempt = 0; attempt < 6 && !drawn(); attempt++) {
      for (var i = 0; i < 20 && !drawn(); i++) {
        await really(tester, () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (drawn()) break;
      await tester.pageBack();
      await changed(tester);
      imageCache.clear();
      await reopen();
    }
    expect(drawn(), isTrue, reason: 'the tiles came');
    await changed(tester);
  }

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

  group('an alarm', () {
    final slot = ChannelSlot.parse(Uint8List.fromList(channelFrame(1, '#sos', secret: List.filled(16, 7))));

    Future<Scene> heard(WidgetTester tester, List<String> texts, {bool tiles = true, ThemeMode mode = ThemeMode.light, ChannelSlot? on}) async {
      final radio = meshRadio()..slots[1] = channelFrame(1, '#sos', secret: List.filled(16, 7));
      final scene = await really(tester, () => Scene.open(radio: radio));
      for (final (i, text) in texts.indexed) {
        await really(tester, () => scene.heardOnChannel(on ?? slot, text, time: 1700000300 + i));
      }
      if (tiles) giveTiles(scene);
      await openChat(tester, scene, (on ?? slot).name, mode: mode);
      return scene;
    }

    final button = find.text('Show on a map');

    testWidgets('that says where its sender is opens that place on a map, with their name', (tester) async {
      await heard(tester, ['$hill: !SOS 57.7826,14.1619 bat41%']);
      expect(find.text('!SOS 57.7826,14.1619 bat41%'), findsOneWidget, reason: 'the message stays as it was sent');
      await tester.tap(button);
      await changed(tester);
      expect(pins(tester, full), [const LatLng(57.7826, 14.1619)]);
      expect(find.text('Alarm from $hill'), findsOneWidget);
      await tester.pageBack();
      await changed(tester);
      expect(button, findsOneWidget);
    });

    testWidgets('with no place, an all-clear, and a place in other words have no such button', (tester) async {
      await heard(tester, ['$hill: !SOS no GPS bat41%', '$hill: !ALLCLEAR bat41%', '$hill: we are at 57.7826,14.1619']);
      expect(button, findsNothing);
    });

    testWidgets('in another group is an ordinary message', (tester) async {
      await heard(tester, ['$hill: !SOS 57.7826,14.1619 bat41%'], on: trailSlot);
      expect(find.text('!SOS 57.7826,14.1619 bat41%'), findsOneWidget);
      expect(button, findsNothing);
    });

    testWidgets('has no button where the app has no map', (tester) async {
      await heard(tester, ['$hill: !SOS 57.7826,14.1619 bat41%'], tiles: false);
      expect(button, findsNothing);
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how it looks in the chat, ${mode.name}', (tester) async {
        await heard(tester, ['$hill: !SOS no GPS bat41%', '$hill: !SOS 57.7826,14.1619 bat41%', '$lake: We are on our way'], mode: mode);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/alarm_chat_${mode.name}.png'));
      });
    }
  });

  group('the way a message travelled', () {
    // Invented places. The mast at 57.0 N 14.0 E and the ridge half a degree east are known; 5A fits
    // two radios that both say where they are, 0E fits none, and the hut gives no position.
    const mastAt = LatLng(57.0, 14.0), ridgeAt = LatLng(57.0, 14.5), townAt = LatLng(57.5, 14.2);

    /// A group message that passed [hops], with the tiles given or not, and "Advanced" open.
    Future<Scene> passed(
      WidgetTester tester,
      List<int> hops, {
      bool tiles = true,
      ThemeMode mode = ThemeMode.light,
      bool lakePlaced = false,
      bool twoLakes = false,
      (double, double)? phoneAt,
    }) async {
      final radio = meshRadio()
        ..contacts.removeWhere((c) => c[1] == 120 || (lakePlaced && c[1] == 40))
        ..contacts.addAll([
          if (lakePlaced) contactFrame(seed: 40, name: lake, lat: 57300000, lon: 13800000),
          if (twoLakes) contactFrame(seed: 41, name: lake, lat: 56000000, lon: 13000000),
          contactFrame(seed: 120, name: mast, type: 2, lat: 57000000, lon: 14000000),
          contactFrame(seed: 0x5B, name: 'SE-XXX-Ridge-5B01', type: 2, lat: 57000000, lon: 14500000),
          contactFrame(seed: 0x5A, name: 'SE-XXX-Lake-5A01', type: 2, lat: 57200000, lon: 14100000),
          contactFrame(seed: 0x5A, name: 'SE-XXX-Harbour-5A77', type: 2, lat: 55000000, lon: 14000000)..[9] = 0xEE,
          contactFrame(seed: 0x5C, name: 'SE-XXX-Hut-5C01', type: 2),
          contactFrame(seed: 0x5D, name: 'SE-XXX-Town-5D01', type: 2, lat: 57500000, lon: 14200000),
        ]);
      final scene = await really(tester, () => Scene.open(radio: radio));
      if (tiles) giveTiles(scene);
      scene.bench.app.phonePosition = () async => phoneAt;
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

    group('from the sender to your phone (NEWCOMER-APP-57)', () {
      const lakeAt = LatLng(57.3, 13.8), phoneAt = LatLng(57.6, 14.6);
      String? pinWords(WidgetTester tester, int i) {
        final words = tester.widgetList<Text>(find.descendant(of: find.byKey(Key('map-pin-$i')), matching: find.byType(Text)));
        return [for (final text in words) text.data].join(' ');
      }

      test('the stops in travel order: sender, the relays on the map, the phone; each end unknown is left out and said', () {
        const a = WayHop('77', [WayRadio('A', latitude: 57, longitude: 14)]);
        const b = WayHop('5B', [WayRadio('B', latitude: 57, longitude: 14.5)]);
        const none = WayHop('0E', []);
        final way = wayMapOf([a, none, b], sender: (57.3, 13.8), phone: (57.6, 14.6));
        expect(way.stops, [(WayStop.sender, 57.3, 13.8), (WayStop.relay, 57.0, 14.0), (WayStop.relay, 57.0, 14.5), (WayStop.phone, 57.6, 14.6)]);
        expect((way.leftOut, way.senderLeftOut, way.phoneLeftOut), (1, false, false));
        final ends = wayMapOf([a, none, b]);
        expect(ends.stops, [(WayStop.relay, 57.0, 14.0), (WayStop.relay, 57.0, 14.5)]);
        expect((ends.leftOut, ends.senderLeftOut, ends.phoneLeftOut), (1, true, true), reason: 'relays counted as before');
        expect(wayMapOf([a], phone: (1.0, 2.0)).stops.last.$1, WayStop.phone, reason: 'the phone is last');
        expect(wayMapOf([a], sender: (1.0, 2.0)).stops.first.$1, WayStop.sender, reason: 'the sender is first');
        expect(placeOfContact(null), isNull);
        expect(placeOfContact(lakeContact), isNull, reason: '0, 0 is no position');
      });

      testWidgets('both known: the line runs sender, relays, phone, with pins 1 to 5 and the two ends marked apart', (tester) async {
        await passed(tester, all, lakePlaced: true, phoneAt: (phoneAt.latitude, phoneAt.longitude));
        await tester.tap(find.byKey(const Key('way-place-0-0')));
        await changed(tester);
        expect(pins(tester, full), [lakeAt, mastAt, ridgeAt, townAt, phoneAt]);
        expect(lines(tester, full).single.points, [lakeAt, mastAt, ridgeAt, townAt, phoneAt]);
        expect([for (var i = 0; i < 5; i++) pinWords(tester, i)], ['1 Sender', '2', '3', '4', '5 Your phone']);
        expect(find.descendant(of: find.byKey(const Key('map-pin-0')), matching: find.byKey(const Key('map-pin-shape-sender'))), findsOneWidget);
        expect(find.descendant(of: find.byKey(const Key('map-pin-4')), matching: find.byKey(const Key('map-pin-shape-phone'))), findsOneWidget);
        expect(find.byKey(const Key('map-pin-shape-relay')), findsNWidgets(3));
        final square = tester.widget<Container>(find.byKey(const Key('map-pin-shape-sender'))).decoration! as BoxDecoration;
        final circle = tester.widget<Container>(find.byKey(const Key('map-pin-shape-relay')).first).decoration! as BoxDecoration;
        expect((square.shape, circle.shape), (BoxShape.rectangle, BoxShape.circle), reason: 'told apart by shape, not by colour alone');
        expect(find.byKey(const Key('map-sender-left-out')), findsNothing);
        expect(find.byKey(const Key('map-phone-left-out')), findsNothing);
        expect(tester.widget<Text>(find.byKey(const Key('map-left-out'))).data, '3 relays on the way have no known position and are not on the map.');
      });

      testWidgets('neither known: the relays only, numbered from 1, and both ends said to be left out', (tester) async {
        await passed(tester, all);
        await tester.tap(find.byKey(const Key('way-place-0-0')));
        await changed(tester);
        expect(pins(tester, full), [mastAt, ridgeAt, townAt]);
        expect([for (var i = 0; i < 3; i++) pinWords(tester, i)], ['1', '2', '3']);
        expect(tester.widget<Text>(find.byKey(const Key('map-sender-left-out'))).data, '$lake is not on the map: where they are is not known.');
        expect(
          tester.widget<Text>(find.byKey(const Key('map-phone-left-out'))).data,
          'Your phone is not on the map: its position is not known. Stafett shows it only when the phone already allows location, and does not send it.',
        );
        expect(tester.widget<Text>(find.byKey(const Key('map-left-out'))).data, '3 relays on the way have no known position and are not on the map.');
      });

      testWidgets('two people with the sender\'s name: neither is guessed', (tester) async {
        await passed(tester, [120], lakePlaced: true, twoLakes: true);
        await tester.tap(find.byKey(const Key('way-place-0-0')));
        await changed(tester);
        expect(pins(tester, full), [mastAt]);
        expect(find.byKey(const Key('map-sender-left-out')), findsOneWidget);
      });

      testWidgets('in a direct chat the sender is the person the chat is with', (tester) async {
        final radio = meshRadio()
          ..contacts.removeWhere((c) => c[1] == 40 || c[1] == 120)
          ..contacts.addAll([
            contactFrame(seed: 40, name: lake, lat: 57300000, lon: 13800000),
            contactFrame(seed: 120, name: mast, type: 2, lat: 57000000, lon: 14000000),
          ]);
        final scene = await really(tester, () => Scene.open(radio: radio));
        giveTiles(scene);
        await really(
          tester,
          () => scene.store.addIncoming(
            ConversationId.contact(lakeContact),
            IncomingMessage.parse(Uint8List.fromList(directFrame(seed: 40, text: 'Straight to you', time: 9, pathLength: 1))),
            title: lake,
            hops: Uint8List.fromList([120]),
          ),
        );
        await openChat(tester, scene, lake);
        await openWay(tester, 'Straight to you');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('way-advanced')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('way-place-0-0')));
        await changed(tester);
        expect(pins(tester, full), [lakeAt, mastAt]);
        expect(pinWords(tester, 0), '1 Sender');
      });

      testWidgets('the phone\'s position is never asked for: only what Android already allows is read', (tester) async {
        final phoneCalls = <String>[], permissionCalls = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(const MethodChannel('stafett/phone'), (call) async {
          phoneCalls.add(call.method);
          return null; // as Android answers when location is not allowed
        });
        messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
          permissionCalls.add(call.method);
          return null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(const MethodChannel('stafett/phone'), null);
          messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), null);
        });
        final scene = await passed(tester, all);
        scene.bench.app.phonePosition = PhoneCountry(MemoryChatStore()).lastPosition;
        expect(phoneCalls, isEmpty, reason: 'not read before the map is opened');
        await tester.tap(find.byKey(const Key('way-place-0-0')));
        await changed(tester);
        expect(phoneCalls, ['lastPosition']);
        expect(permissionCalls, isEmpty, reason: 'no question about location');
        expect(pins(tester, full), [mastAt, ridgeAt, townAt]);
        expect(find.byKey(const Key('map-phone-left-out')), findsOneWidget);
      });
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how the map of the way from the sender to your phone looks, ${mode.name}', (tester) async {
        await passed(tester, [0x5A, 120, 0x5B, 0x5D], lakePlaced: true, phoneAt: (57.6, 14.6), mode: mode);
        Future<void> open() async {
          await tester.tap(find.byKey(const Key('way-place-1-0')));
          await changed(tester);
        }

        await open();
        await tilesIn(tester, open);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/way_map_ends_${mode.name}.png'));
      });
    }

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('how the map of the way looks, ${mode.name}', (tester) async {
        await passed(tester, all, mode: mode);
        Future<void> open() async {
          await tester.tap(find.byKey(const Key('way-place-0-0')));
          await changed(tester);
        }

        await open();
        await tilesIn(tester, open);
        await expectLater(find.byType(StafettApp), matchesGoldenFile('goldens/way_map_${mode.name}.png'));
      });
    }
  });
}
