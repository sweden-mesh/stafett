import 'dart:convert';
import 'dart:math' as math;

/// A small built-in world map: which country a position is in, with no network. Made from Natural
/// Earth's 1:50m countries (public domain) by `scripts/make-country-map.py` into
/// `assets/countries.json`. Coarse on purpose: it is asked only for the country, and only when the
/// phone has no mobile network to say it.
class CountryMap {
  CountryMap._(this._rings);

  /// The map from the asset's text: `{"SE": [[lon, lat, lon, lat, ...], ...], ...}`.
  factory CountryMap.parse(String json) {
    final rings = <String, List<List<double>>>{};
    (jsonDecode(json) as Map<String, dynamic>).forEach((code, value) {
      rings[code] = [for (final ring in value as List) (ring as List).map((v) => (v as num).toDouble()).toList()];
    });
    return CountryMap._(rings);
  }

  final Map<String, List<List<double>>> _rings;

  /// A position that falls outside every country but within this far of one (in degrees of latitude,
  /// about 55 km) is that country's: at this scale the coast is drawn some kilometres off, and a
  /// phone on a shore or an island must still be found.
  static const double nearEnough = 0.5;

  /// The ISO 3166-1 alpha-2 code of the country at [lat], [lon] (degrees), or null at sea. [near]
  /// replaces [nearEnough] for a finer map (the counties').
  String? countryAt(double lat, double lon, {double near = nearEnough}) {
    for (final entry in _rings.entries) {
      for (final ring in entry.value) {
        if (_inside(ring, lat, lon)) return entry.key;
      }
    }
    String? nearest;
    var best = near;
    final scale = math.cos(lat * math.pi / 180);
    for (final entry in _rings.entries) {
      for (final ring in entry.value) {
        final d = _distance(ring, lat, lon, scale);
        if (d < best) {
          best = d;
          nearest = entry.key;
        }
      }
    }
    return nearest;
  }

  /// Ray casting: whether the point lies inside the closed ring [lon0, lat0, lon1, lat1, ...].
  static bool _inside(List<double> ring, double lat, double lon) {
    var inside = false;
    final n = ring.length ~/ 2;
    for (var i = 0, j = n - 1; i < n; j = i++) {
      final xi = ring[2 * i], yi = ring[2 * i + 1], xj = ring[2 * j], yj = ring[2 * j + 1];
      if ((yi > lat) != (yj > lat) && lon < (xj - xi) * (lat - yi) / (yj - yi) + xi) inside = !inside;
    }
    return inside;
  }

  /// The shortest distance from the point to the ring's edges, in degrees of latitude, with
  /// longitude shrunk by [scale] (the cosine of the latitude).
  static double _distance(List<double> ring, double lat, double lon, double scale) {
    var best = double.infinity;
    final n = ring.length ~/ 2;
    for (var i = 0, j = n - 1; i < n; j = i++) {
      final ax = ring[2 * j] * scale, ay = ring[2 * j + 1], bx = ring[2 * i] * scale, by = ring[2 * i + 1];
      final px = lon * scale, py = lat;
      final dx = bx - ax, dy = by - ay;
      final len = dx * dx + dy * dy;
      final t = len == 0 ? 0.0 : (((px - ax) * dx + (py - ay) * dy) / len).clamp(0.0, 1.0);
      final ex = ax + t * dx - px, ey = ay + t * dy - py;
      best = math.min(best, math.sqrt(ex * ex + ey * ey));
    }
    return best;
  }
}
