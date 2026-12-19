import 'country_scopes.dart';
import 'region_announcement.dart';

/// The region names a group's name is read for: the countries' (country_scopes.dart, from the
/// presets file) and the Swedish counties' (meshcore-se-regioner, data/regioner.csv, 2026-12-19).
/// A name on no list is never taken from a group's name.
Set<String> get knownRegions => {
  ...countryScopes(),
  'se-sth', 'se-upp', 'se-sor', 'se05', 'se-jkp', 'se-kro', 'se08', 'se-gtl', 'se-blk', 'se12', 'se13',
  'se-vgr', 'se17', 'se18', 'se-vml', 'se20', 'se-gav', 'se-vnl', 'se23', 'se-vbt', 'se-nbt',
};

/// The region a group's name ends or starts with, or null (backlog NEWCOMER-APP-15): the longest
/// name on [known] that is the whole name without `#`, or its end after a hyphen, or its start
/// before one. `#test-se-jkp` gives `se-jkp`, `#se-jkp-chat` gives `se-jkp`; `#test`, `#public`
/// and `#jkp-test` give none. Capital letters count as small ones.
String? regionFromGroupName(String groupName, {Set<String>? known}) {
  var name = groupName.trim().toLowerCase();
  if (name.startsWith('#')) name = name.substring(1);
  String? best;
  for (final region in known ?? knownRegions) {
    final fits = name == region || name.endsWith('-$region') || name.startsWith('$region-');
    if (fits && (best == null || region.length > best.length)) best = region;
  }
  return best;
}

/// Why a group's messages carry the region they do.
enum GroupRegionWhy {
  /// Its name ends or starts with a known region's name.
  name,

  /// The person chose it in the group's menu: a region, or none.
  chosen,

  /// The group has nothing of its own: the app's region, whatever it is.
  app,
}

/// The region a group's messages carry, and why.
class GroupRegionInUse {
  const GroupRegionInUse.app() : region = null, why = GroupRegionWhy.app;
  const GroupRegionInUse(this.region, this.why);

  /// The region's name; null for none, and when the group follows the app.
  final String? region;
  final GroupRegionWhy why;

  /// The group's messages carry the app's region.
  bool get followsApp => why == GroupRegionWhy.app;

  @override
  bool operator ==(Object other) => other is GroupRegionInUse && other.region == region && other.why == why;

  @override
  int get hashCode => Object.hash(region, why);

  @override
  String toString() => 'GroupRegionInUse(${region ?? '-'}, ${why.name})';
}

/// What the person chose for one group in its menu: nothing yet (the name decides, else the app),
/// the same as the app, no region, or a named one.
class GroupRegion {
  const GroupRegion.automatic() : name = null, _kind = _Kind.automatic;
  const GroupRegion.app() : name = null, _kind = _Kind.app;
  const GroupRegion.none() : name = null, _kind = _Kind.none;

  /// Throws [ArgumentError] when [name] is not a region's name as [RegionAnnouncement] writes it.
  GroupRegion.named(String this.name) : _kind = _Kind.named {
    if (!RegionAnnouncement.isRegionName(name!)) throw ArgumentError.value(name, 'name', 'not a region name');
  }

  /// Reads what [written] gives. Anything else, and null, is automatic.
  factory GroupRegion.read(Object? written) {
    if (written == 'app') return const GroupRegion.app();
    if (written == 'none') return const GroupRegion.none();
    if (written is String && written.startsWith('scope:')) {
      final name = written.substring(6);
      if (RegionAnnouncement.isRegionName(name)) return GroupRegion.named(name);
    }
    return const GroupRegion.automatic();
  }

  final String? name;
  final _Kind _kind;

  bool get isAutomatic => _kind == _Kind.automatic;
  bool get isApp => _kind == _Kind.app;
  bool get isNone => _kind == _Kind.none;

  /// `automatic`, `app`, `none`, or `scope:` and the name (a region may be called "none").
  String get written => switch (_kind) {
    _Kind.automatic => 'automatic',
    _Kind.app => 'app',
    _Kind.none => 'none',
    _Kind.named => 'scope:$name',
  };

  /// The region in use for a group called [groupName].
  GroupRegionInUse inUse(String groupName) {
    switch (_kind) {
      case _Kind.named:
        return GroupRegionInUse(name, GroupRegionWhy.chosen);
      case _Kind.none:
        return const GroupRegionInUse(null, GroupRegionWhy.chosen);
      case _Kind.app:
        return const GroupRegionInUse.app();
      case _Kind.automatic:
        final fromName = regionFromGroupName(groupName);
        return fromName == null ? const GroupRegionInUse.app() : GroupRegionInUse(fromName, GroupRegionWhy.name);
    }
  }

  @override
  bool operator ==(Object other) => other is GroupRegion && other._kind == _kind && other.name == name;

  @override
  int get hashCode => Object.hash(_kind, name);

  @override
  String toString() => 'GroupRegion($written)';
}

enum _Kind { automatic, app, none, named }
