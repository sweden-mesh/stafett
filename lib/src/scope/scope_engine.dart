import 'country_scopes.dart';
import 'region_announcement.dart';

/// Where the scope in use came from.
enum ScopeSource {
  /// The owner chose it under "Advanced". Nothing replaces it.
  chosen,

  /// The repeaters nearby announce it.
  learned,

  /// The country's documented default, used while no repeater announces a region.
  country,

  /// No scope: messages go to everyone who relays unscoped traffic.
  none,

  /// The owner left the choice to the radio's own learning. The app sets nothing; the scope is what
  /// the radio said it holds when it was last asked.
  radio,
}

class ScopeChoice {
  const ScopeChoice(this.scope, this.source);

  /// The region's name, or null for no scope.
  final String? scope;
  final ScopeSource source;

  @override
  bool operator ==(Object other) => other is ScopeChoice && other.scope == scope && other.source == source;

  @override
  int get hashCode => Object.hash(scope, source);

  @override
  String toString() => '${scope ?? '*'} ($source)';
}

/// Decides which scope the radio's messages carry. No I/O and no clock of its own: the caller passes
/// the time in milliseconds from any steady clock, and sets the radio's default scope when [choice]
/// changes.
///
/// The rules are those of the lou-22 companion firmware, so the app and such a radio agree:
/// - every repeater has one vote, its latest announcement, for [voteWindow];
/// - a region with more than half of the votes is taken at once; without such a majority the
///   region in use is kept while it still has a vote;
/// - two flood messages in a row that no repeater repeats, while repeaters are heard relaying, drop
///   the scope in use at once and block it for [blockTime]. Nothing is sent again.
/// Below a learned region comes the country's default, and below that no scope.
///
/// One rule differs from the firmware (operator 2026-12-19): a learned region is kept with no time
/// limit. Silence does not drop it, nor does a restart ([restoreLearned]): only another region's
/// election or the two misses above do. The firmware's three hours of silence counted from a boot,
/// and dropping on silence made the region fall back to the country's after every restart.
class ScopeEngine {
  ScopeEngine({this.countryCode, String? chosen}) : _chosen = chosen;

  static const int voteWindow = 30 * 60 * 1000;
  static const int blockTime = 30 * 60 * 1000;
  static const int repeatWait = 15 * 1000;
  static const int relayHeardWindow = 10 * 60 * 1000;
  static const int missesToDrop = 2;

  /// The phone's country, ISO 3166-1 alpha-2, or null when unknown.
  String? countryCode;

  String? _chosen;
  String? _learned;
  int? _learnedAt;
  int? _lastRelayHeard;
  int _misses = 0;
  final Map<String, _Vote> _votes = {};
  final Map<String, int> _blockedUntil = {};

  /// The owner's own choice under "Advanced"; null hands the decision back to the engine.
  set chosen(String? scope) => _chosen = (scope == null || scope.isEmpty) ? null : scope;
  String? get chosen => _chosen;

  /// The region learned, and when it was last confirmed: elected, announced again, or adopted.
  /// What is kept across a restart. Null when none is learned.
  String? get learned => _learned;
  int? get learnedAt => _learned == null ? null : _learnedAt;

  /// Takes back the region learned before a restart, unless one is learned already. A name that is
  /// not a region is ignored.
  void restoreLearned(String region, int at, int now) {
    if (_learned != null || !RegionAnnouncement.isRegionName(region) || _blocked(region, now)) return;
    _learned = region;
    _learnedAt = at;
  }

  /// A region learned elsewhere (a radio's own learning) is taken as the learned one, unless it is
  /// blocked.
  void adopt(String region, int now) {
    if (_blocked(region, now)) return;
    if (_learned != region) _misses = 0;
    _learned = region;
    _learnedAt = now;
  }

  /// Whether [scope] was dropped by two misses less than [blockTime] ago.
  bool isBlocked(String scope, int now) => _blocked(scope, now);

  /// A repeater announced its region.
  void heardAnnouncement(RegionAnnouncement a, int now) {
    _votes[a.repeater] = _Vote(a.region, a.snr, now);
    _elect(now);
  }

  /// The votes that still count at [now]: one per repeater, its latest announcement and when it was
  /// heard. What [restoreVotes] takes back after a restart.
  List<HeardVote> heardVotes(int now) {
    _votes.removeWhere((_, v) => now - v.at > voteWindow);
    return [for (final e in _votes.entries) HeardVote(e.key, e.value.region, e.value.snr, e.value.at)];
  }

  /// Takes back votes kept from before a restart (operator 2026-12-19): those younger than
  /// [voteWindow] count as if just heard at their own times, and the region is elected again. A
  /// vote from the future (a clock set back) is dropped. A newer vote from the same repeater wins.
  void restoreVotes(Iterable<HeardVote> votes, int now) {
    for (final v in votes) {
      if (v.at > now || now - v.at > voteWindow || !RegionAnnouncement.isRegionName(v.region)) continue;
      final held = _votes[v.repeater];
      if (held != null && held.at >= v.at) continue;
      _votes[v.repeater] = _Vote(v.region, v.snr, v.at);
    }
    _elect(now);
  }

  /// Some repeater was heard relaying any packet. Without this, a missing repeat proves nothing:
  /// there may be no repeater in range at all.
  void heardRelay(int now) => _lastRelayHeard = now;

  /// The outcome of one flood message sent with the scope in use, or with [scope] when the caller
  /// knows the scope in use better (a radio's own learning): was a repeat of it heard within
  /// [repeatWait]? Call it once per message, [repeatWait] after sending. True when it dropped the
  /// scope.
  bool floodOutcome({required bool repeated, required int now, String? scope}) {
    final inUse = _chosen ?? scope ?? choice(now).scope;
    if (repeated || inUse == null) {
      _misses = 0;
      return false;
    }
    final relaying = _lastRelayHeard != null && now - _lastRelayHeard! <= relayHeardWindow;
    if (!relaying) return false;
    _misses += 1;
    if (_misses < missesToDrop) return false;
    _misses = 0;
    if (_chosen != null) return false; // the owner's choice is never dropped, only reported by the caller
    _blockedUntil[inUse] = now + blockTime;
    if (_learned == inUse) _learned = null;
    return true;
  }

  /// The scope to use now.
  ScopeChoice choice(int now) {
    if (_chosen != null) return ScopeChoice(_chosen, ScopeSource.chosen);
    return automaticChoice(now);
  }

  /// What [choice] is with no choice of the owner's: the learned region, else the country's, else
  /// none. What "Decide for me" would use now.
  ScopeChoice automaticChoice(int now) {
    _expire(now);
    if (_learned != null) return ScopeChoice(_learned, ScopeSource.learned);
    final country = scopeFor(countryCode);
    if (country != null && !_blocked(country, now)) return ScopeChoice(country, ScopeSource.country);
    return const ScopeChoice(null, ScopeSource.none);
  }

  /// The country defaults (country_scopes.dart, from the presets file); replaceable in tests.
  String? Function(String? countryCode) scopeFor = scopeForCountry;

  bool _blocked(String scope, int now) {
    final until = _blockedUntil[scope];
    if (until == null) return false;
    if (now >= until) {
      _blockedUntil.remove(scope);
      return false;
    }
    return true;
  }

  void _expire(int now) {
    _votes.removeWhere((_, v) => now - v.at > voteWindow);
  }

  void _elect(int now) {
    _votes.removeWhere((_, v) => now - v.at > voteWindow);
    final count = <String, int>{};
    for (final v in _votes.values) {
      if (!_blocked(v.region, now)) count[v.region] = (count[v.region] ?? 0) + 1;
    }
    if (count.isEmpty) return;
    final total = count.values.fold(0, (a, b) => a + b);
    String? majority;
    count.forEach((region, n) {
      if (n * 2 > total) majority = region;
    });
    if (majority != null) {
      if (majority != _learned) _misses = 0;
      _learned = majority;
      _learnedAt = now;
      return;
    }
    if (_learned != null && count.containsKey(_learned)) {
      _learnedAt = now;
      return; // no majority: keep what is in use
    }
    // Nothing in use and no majority: the most votes, then the strongest signal, then the name.
    final snr = <String, double>{};
    for (final v in _votes.values) {
      snr[v.region] = (snr[v.region] ?? 0) + v.snr;
    }
    final ranked = count.keys.toList()
      ..sort((a, b) {
        final byCount = count[b]!.compareTo(count[a]!);
        if (byCount != 0) return byCount;
        final bySnr = snr[b]!.compareTo(snr[a]!);
        return bySnr != 0 ? bySnr : a.compareTo(b);
      });
    _learned = ranked.first;
    _learnedAt = now;
    _misses = 0;
  }
}

/// One repeater's vote as it is kept across a restart.
class HeardVote {
  const HeardVote(this.repeater, this.region, this.snr, this.at);

  final String repeater;
  final String region;
  final double snr;

  /// When it was heard, in the engine's milliseconds (the phone's clock).
  final int at;

  Map<String, Object> toJson() => {'r': repeater, 'g': region, 's': snr, 't': at};

  /// Null for anything that is not a vote written by [toJson].
  static HeardVote? fromJson(Object? json) {
    if (json is! Map) return null;
    final r = json['r'], g = json['g'], s = json['s'], t = json['t'];
    if (r is! String || g is! String || s is! num || t is! int) return null;
    return HeardVote(r, g, s.toDouble(), t);
  }

  @override
  bool operator ==(Object other) =>
      other is HeardVote && other.repeater == repeater && other.region == region && other.snr == snr && other.at == at;

  @override
  int get hashCode => Object.hash(repeater, region, snr, at);
}

class _Vote {
  const _Vote(this.region, this.snr, this.at);
  final String region;
  final double snr;
  final int at;
}
