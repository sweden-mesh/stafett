import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../app/map_tiles.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/position_map.dart';

/// A map the whole screen big (backlog NEWCOMER-APP-53): where a person is, from their page, or the
/// way a message travelled, from "How this message travelled", as a line through the relays it
/// passed. [leftOut] relays with no known position are not on it, and the screen says how many.
///
/// No swipe back: a finger moves the map. The back arrow goes back.
class MapScreen extends StatelessWidget {
  const MapScreen({super.key, required this.tiles, required this.title, required this.places, this.line = false, this.leftOut = 0});

  final MapTiles tiles;
  final String title;
  final List<LatLng> places;
  final bool line;
  final int leftOut;

  static Route<void> route(MapTiles tiles, String title, List<LatLng> places, {bool line = false, int leftOut = 0}) =>
      MaterialPageRoute<void>(
        builder: (_) => MapScreen(tiles: tiles, title: title, places: places, line: line, leftOut: leftOut),
      );

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        shape: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline)),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (leftOut > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
              child: Text(
                strings.wayMapLeftOut(leftOut),
                key: const Key('map-left-out'),
                style: StafettType.body.copyWith(color: colors.ink),
              ),
            ),
          Expanded(child: PlacesMap(key: const Key('map-full'), tiles: tiles, places: places, line: line)),
        ],
      ),
    );
  }
}
