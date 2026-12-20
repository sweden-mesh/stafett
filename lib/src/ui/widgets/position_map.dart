import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../app/map_tiles.dart';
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
