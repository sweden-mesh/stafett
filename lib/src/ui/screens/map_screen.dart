import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../app/map_tiles.dart';
import '../../app/message_hops.dart' show WayStop;
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/position_map.dart';

/// A map the whole screen big (backlog NEWCOMER-APP-53): where a person is, from their page, or the
/// way a message travelled, from "How this message travelled", as a line through the relays it
/// passed. [leftOut] relays with no known position are not on it, and the screen says how many.
/// With [stops] the way runs from the sender to the phone with numbered pins (NEWCOMER-APP-57); a
/// [senderLeftOut] sender, named so, or a [phoneLeftOut] phone has no known position, and the screen
/// says so.
///
/// No swipe back: a finger moves the map. The back arrow goes back.
class MapScreen extends StatelessWidget {
  const MapScreen({
    super.key,
    required this.tiles,
    required this.title,
    required this.places,
    this.line = false,
    this.leftOut = 0,
    this.stops,
    this.senderLeftOut,
    this.phoneLeftOut = false,
  });

  final MapTiles tiles;
  final String title;
  final List<LatLng> places;
  final bool line;
  final int leftOut;
  final List<WayStop>? stops;
  final String? senderLeftOut;
  final bool phoneLeftOut;

  static Route<void> route(
    MapTiles tiles,
    String title,
    List<LatLng> places, {
    bool line = false,
    int leftOut = 0,
    List<WayStop>? stops,
    String? senderLeftOut,
    bool phoneLeftOut = false,
  }) => MaterialPageRoute<void>(
    builder: (_) => MapScreen(
      tiles: tiles,
      title: title,
      places: places,
      line: line,
      leftOut: leftOut,
      stops: stops,
      senderLeftOut: senderLeftOut,
      phoneLeftOut: phoneLeftOut,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final body = StafettType.body.copyWith(color: colors.ink);
    final sender = senderLeftOut;
    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        shape: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline)),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sender != null) _Note(strings.wayMapSenderLeftOut(sender), words: const Key('map-sender-left-out'), style: body),
          if (leftOut > 0) _Note(strings.wayMapLeftOut(leftOut), words: const Key('map-left-out'), style: body),
          if (phoneLeftOut) _Note(strings.wayMapPhoneLeftOut, words: const Key('map-phone-left-out'), style: body),
          Expanded(child: PlacesMap(key: const Key('map-full'), tiles: tiles, places: places, line: line, stops: stops)),
        ],
      ),
    );
  }
}

/// One line above the map about what is not on it.
class _Note extends StatelessWidget {
  const _Note(this.text, {required this.words, required this.style});

  final String text;
  final Key words;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
    child: Text(text, key: words, style: style),
  );
}
