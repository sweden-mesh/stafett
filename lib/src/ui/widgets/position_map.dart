import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../app/map_tiles.dart';
import '../../app/message_hops.dart' show WayStop;
import '../strings.dart';
import '../theme/stafett_theme.dart';

/// A repeater's position on a map (mockup 09): a pin where it is, and a tap that moves the pin.
/// The tiles come from [tiles] only, so a test gives its own and nothing is fetched. The attribution
/// the tile server asks for stands in the corner, always visible.
class PositionMap extends StatelessWidget {
  const PositionMap({super.key, required this.tiles, required this.center, required this.pin, required this.onPick});

  static const double height = 220;

  /// Close enough to see the streets around a pin; far enough to see a county without one.
  static const double pinZoom = 14;
  static const double wideZoom = 5;

  /// Where the map opens when neither the repeater nor the radio has a position: the middle of Sweden, not 0,0.
  static const LatLng sweden = LatLng(62.0, 15.0);

  final MapTiles tiles;

  /// Where the map opens. A change after the first build does not move it.
  final LatLng center;

  /// Where the pin stands, or null for none.
  final LatLng? pin;
  final ValueChanged<LatLng> onPick;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Shape.bubble),
      side: BorderSide(color: colors.rule, width: Shape.line),
    );
    return Container(
      key: const Key('ctl-map'),
      height: height,
      foregroundDecoration: ShapeDecoration(shape: shape),
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(shape: shape, color: colors.paper),
      child: FlutterMap(
        options: MapOptions(
          initialCenter: center,
          initialZoom: pin == null ? wideZoom : pinZoom,
          maxZoom: MapTiles.maxZoom.toDouble(),
          onTap: (_, point) => onPick(point),
          interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        ),
        children: [
          TileLayer(
            tileProvider: _StafettTiles(tiles),
            maxNativeZoom: MapTiles.maxZoom,
            tileDisplay: const TileDisplay.instantaneous(),
          ),
          if (pin != null)
            MarkerLayer(
              markers: [
                Marker(
                  key: const Key('ctl-map-pin'),
                  point: pin!,
                  width: 40,
                  height: 40,
                  alignment: Alignment.topCenter,
                  child: const Icon(Icons.location_on, size: 40, color: Color(0xFFB3261E)),
                ),
              ],
            ),
          Align(
            alignment: Alignment.bottomRight,
            child: Container(
              color: const Color(0xCCFFFFFF),
              padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 2),
              child: Text(
                strings.ctlMapAttribution,
                key: const Key('ctl-map-attribution'),
                style: StafettType.small.copyWith(color: const Color(0xFF1A1A1A)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Places on a map with a pin at each and, with [line], a line through them in their order (backlog
/// NEWCOMER-APP-53): where a person is, or the relays a message passed. It opens on all of them,
/// no closer than [PositionMap.pinZoom]. The tiles come from [tiles] only, as for [PositionMap].
///
/// With [onTap] it is a small map in a page that scrolls: the map does not move under a finger, and
/// a tap anywhere on it is [onTap]. Without, it fills its place and moves and zooms.
///
/// With [stops], one for each place, the pins are numbered 1..n in their order (backlog
/// NEWCOMER-APP-57): a relay's is a circle, the sender's and the phone's a square with the words
/// under it. A pin does nothing on a tap.
class PlacesMap extends StatelessWidget {
  const PlacesMap({super.key, required this.tiles, required this.places, this.line = false, this.onTap, this.stops});

  final MapTiles tiles;

  /// At least one.
  final List<LatLng> places;
  final bool line;
  final VoidCallback? onTap;
  final List<WayStop>? stops;

  @override
  Widget build(BuildContext context) {
    final map = FlutterMap(
      options: MapOptions(
        initialCenter: places.first,
        initialZoom: PositionMap.pinZoom,
        initialCameraFit: places.length < 2
            ? null
            : CameraFit.coordinates(coordinates: places, padding: const EdgeInsets.all(48), maxZoom: PositionMap.pinZoom),
        maxZoom: MapTiles.maxZoom.toDouble(),
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
      ),
      children: [
        TileLayer(
          tileProvider: _StafettTiles(tiles),
          maxNativeZoom: MapTiles.maxZoom,
          tileDisplay: const TileDisplay.instantaneous(),
        ),
        if (line && places.length > 1)
          PolylineLayer(polylines: [Polyline(points: places, strokeWidth: 4, color: _pin)]),
        MarkerLayer(
          markers: [
            for (final (i, place) in places.indexed)
              if (stops case final stops?)
                Marker(
                  key: Key('map-pin-$i'),
                  point: place,
                  width: _NumberedPin.width,
                  height: _NumberedPin.height,
                  child: _NumberedPin(number: i + 1, stop: stops[i]),
                )
              else
                Marker(
                  key: Key('map-pin-$i'),
                  point: place,
                  width: 40,
                  height: 40,
                  alignment: Alignment.topCenter,
                  child: const Icon(Icons.location_on, size: 40, color: _pin),
                ),
          ],
        ),
        const Align(alignment: Alignment.bottomRight, child: _Attribution()),
      ],
    );
    final tap = onTap;
    if (tap == null) return map;
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: tap, child: IgnorePointer(child: map));
  }
}

const Color _pin = Color(0xFFB3261E);

/// A numbered pin of the way: its number in a circle for a relay, in a square for the sender and
/// the phone, which also have their words under it. The point is the middle of the circle or square.
class _NumberedPin extends StatelessWidget {
  const _NumberedPin({required this.number, required this.stop});

  static const double width = 110, height = 64, _badge = 28, _words = 18;

  final int number;
  final WayStop stop;

  @override
  Widget build(BuildContext context) {
    final end = stop != WayStop.relay;
    final words = switch (stop) {
      WayStop.sender => strings.wayMapSender,
      WayStop.phone => strings.wayMapPhone,
      WayStop.relay => null,
    };
    return Column(
      children: [
        const SizedBox(height: _words),
        Container(
          key: Key('map-pin-shape-${stop.name}'),
          width: _badge,
          height: _badge,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: end ? const Color(0xFF1A1A1A) : _pin,
            shape: end ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: end ? BorderRadius.circular(4) : null,
            border: Border.all(color: const Color(0xFFFFFFFF), width: 2),
          ),
          child: Text('$number', style: StafettType.small.copyWith(color: const Color(0xFFFFFFFF), fontWeight: FontWeight.bold)),
        ),
        if (words != null)
          Container(
            height: _words,
            color: const Color(0xCCFFFFFF),
            padding: const EdgeInsets.symmetric(horizontal: Space.xs),
            child: Text(words, maxLines: 1, style: StafettType.small.copyWith(color: const Color(0xFF1A1A1A))),
          ),
      ],
    );
  }
}

/// What the tile server asks to be shown on every map of its tiles.
class _Attribution extends StatelessWidget {
  const _Attribution();

  @override
  Widget build(BuildContext context) => Container(
    color: const Color(0xCCFFFFFF),
    padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 2),
    child: Text(strings.ctlMapAttribution, style: StafettType.small.copyWith(color: const Color(0xFF1A1A1A))),
  );
}

/// flutter_map's way to the tiles, through [MapTiles] and nothing else.
class _StafettTiles extends TileProvider {
  _StafettTiles(this.tiles);

  final MapTiles tiles;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) => _Tile(tiles, coordinates.z, coordinates.x, coordinates.y);
}

/// One tile as a picture. Equal tiles are one entry in Flutter's picture cache, which is the only
/// place a tile is kept while keeping on the phone is off.
@immutable
class _Tile extends ImageProvider<_Tile> {
  const _Tile(this.tiles, this.z, this.x, this.y);

  final MapTiles tiles;
  final int z;
  final int x;
  final int y;

  @override
  Future<_Tile> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Tile key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(_load(decode));

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    final bytes = await tiles.tile(z, x, y);
    if (bytes == null) throw StateError('no tile $z/$x/$y');
    final codec = await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    return ImageInfo(image: (await codec.getNextFrame()).image);
  }

  @override
  bool operator ==(Object other) => other is _Tile && identical(other.tiles, tiles) && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(identityHashCode(tiles), z, x, y);
}
