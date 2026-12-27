import 'dart:async';
import 'package:flutter/widgets.dart';

import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import '../link/link.dart';
import '../radio/battery.dart';
import '../radio/outbox.dart';
import '../radio/preset.dart';
import '../scope/scope_engine.dart';
import 'l10n/app_localizations.dart';

export 'l10n/app_localizations.dart' show AppLocalizations;

/// Every sentence the app shows is in `lib/l10n/app_en.arb`, and a language is one more file beside
/// it (`app_sv.arb`): the code under `l10n/` is generated from those files at every build.
///
/// The rules the sentences are written by: plain words, a number where there is one, no
/// exclamation marks, a button says what it does, and a fault is two sentences: what happened,
/// then what to do. `test/ui/vocabulary_test.dart` reads the English file and holds it to them.
///
/// [strings] is the words in the language in use. The notifications are written where there is no
/// screen to ask, so the language is held here: `main` sets it from the phone's languages before
/// anything is shown, and the app sets it again whenever the phone's language changes.
AppLocalizations get strings => _strings;
AppLocalizations _strings = lookupAppLocalizations(const Locale('en'));

void useStrings(AppLocalizations words) => _strings = words;

/// The words for the phone's languages, the most wanted first: the first one the app has, as
/// Flutter itself picks it, and English when it has none of them.
AppLocalizations stringsFor(List<Locale> wanted) =>
    lookupAppLocalizations(basicLocaleListResolution(wanted, AppLocalizations.supportedLocales));

/// Region names as they are drawn in a sentence: "se-jkp" stays whole at the end of a line.
String wholeRegions(String regions) => regions.replaceAll('-', '\u2011');

/// The app's name is the same in every language.
const appName = 'Stafett';

/// The number a radio without a screen has. It stands in bold wherever a sentence says it.
const pinWithoutScreen = '123456';

bool _datesReady = false;

/// The "Details" line of a fault that has no plain words, from what the link knows of it. Null when
/// it knows nothing.
String? faultDetailWords(FaultDetail? about) {
  if (about == null) return null;
  if (about.notMeshCore) return strings.faultNotMeshCore;
  final code = about.code;
  if (code != null) return strings.faultBluetoothCode(code);
  return about.text.isEmpty ? strings.faultBluetooth : strings.faultBluetoothText(about.text);
}

/// What is said with more than one sentence of the file, or with a number or a date worked out
/// first. The names are the ones the screens used before the words moved to the file.
extension Said on AppLocalizations {
  /// The unread count as the badge shows it.
  String unreadBadge(int count) => count > 99 ? unreadBadgeMost : '$count';

  /// What stands under the newest of your messages when it did not get through: what happened, and
  /// what may be the reason. [attempts] is the times the radio sent it.
  String problemWords(DeliveryState state, {required bool channel, required int attempts}) {
    if (state == DeliveryState.failed) return problemNotSent;
    final twice = attempts >= 2;
    if (channel) return twice ? problemGroupTwice : problemGroupOnce;
    return twice ? problemPersonTwice : problemPersonOnce;
  }

  /// How full the radio's battery is. Null for a voltage that says nothing of it.
  String? batteryWords(BatteryLevel? level) => switch (level) {
    null => null,
    BatteryLevel.full => batteryFull,
    BatteryLevel.good => batteryGood,
    BatteryLevel.half => batteryHalf,
    BatteryLevel.low => batteryLow,
    BatteryLevel.nearlyEmpty => batteryNearlyEmpty,
  };

  /// [location]: Android 11 and older, where the permission in the phone's settings is "Location".
  String refusedForGood({required bool location}) => location ? refusedForGoodLocation : refusedForGoodNearby;

  String get pinWhere => pinWhereWith(pinWithoutScreen);
  String get faultPin => faultPinWith(pinWithoutScreen);

  /// Over the list of radios found: which one to pick, for somebody who knows none of the names.
  String get pickClosest => pickClosestSays(signalStrong);
  String usbDetail(String model) => model.isEmpty ? usbPlugged : usbPluggedModel(model);

  /// A country by its two-letter code. A code without a name in the file stands as it is.
  String countryName(String countryCode) => countryNamed(countryCode.toUpperCase());
  String areaWhy(String countryCode) => areaWhyIn(countryName(countryCode));
  String areaSwitch(String countryCode) => areaSwitchTo(countryName(countryCode));
  String areaThen(String countryCode) => areaThenFor(countryName(countryCode));

  /// Frequency, bandwidth, spreading factor and coding rate, as radio people write them.
  String radioSettings({
    required int frequencyKhz,
    required int bandwidthHz,
    required int spreadingFactor,
    required int codingRate,
  }) => radioSettingsWritten('${frequencyKhz / 1000}', '${bandwidthHz / 1000}', spreadingFactor, codingRate);

  /// One of them alone.
  String radioSetting(RadioSetting setting, RadioParameters of) => switch (setting) {
    RadioSetting.frequency => '${of.frequencyKhz / 1000} MHz',
    RadioSetting.bandwidth => '${of.bandwidthHz / 1000} kHz',
    RadioSetting.spreadingFactor => 'SF${of.spreadingFactor}',
    RadioSetting.codingRate => 'CR${of.codingRate}',
  };

  /// The region in use and why, in one or two sentences.
  String regionInUse(ScopeChoice choice) {
    final region = choice.scope;
    return switch (choice.source) {
      ScopeSource.learned => regionLearned('$region'),
      ScopeSource.country => regionCountry('$region'),
      ScopeSource.none => regionNoneHeard,
      ScopeSource.chosen => region == null ? regionChosenNone : regionChosen(region),
      ScopeSource.radio => region == null ? regionRadioHadNone : regionRadioHad(region),
    };
  }

  /// How full the radio's own list is. [room] is 0 when the radio did not say how many fit.
  String contactsOnRadio(int count, int room) => room > 0 ? rememberedOf(count, room) : remembered(count);

  /// The names of the days and the months are intl's, in the language of the words. The order they
  /// stand in is the file's (`chatDayPattern` and the three beside it), as are "Today",
  /// "Yesterday" and the words of a 12-hour clock.
  DateFormat _written(String pattern) {
    if (!_datesReady) {
      // Done when it returns: the future it gives is already complete.
      unawaited(initializeDateFormatting());
      _datesReady = true;
    }
    return DateFormat(pattern, localeName);
  }

  /// The day a run of messages came, as it stands between two days in a chat: "Today", "Yesterday",
  /// else the weekday and the date, with the year when it is not this one.
  String chatDay(DateTime at, DateTime now) {
    bool sameDay(DateTime other) => at.year == other.year && at.month == other.month && at.day == other.day;
    if (sameDay(now)) return today;
    if (sameDay(DateTime(now.year, now.month, now.day - 1))) return yesterday;
    return _written(at.year == now.year ? chatDayPattern : chatDayPatternYear).format(at);
  }

  /// The time of day, by the phone's 24-hour setting.
  String clock(DateTime at, {required bool use24Hour}) {
    if (use24Hour) return _written('HH:mm').format(at);
    final time = _written('h:mm').format(at);
    return at.hour < 12 ? clockAm(time) : clockPm(time);
  }

  /// When a conversation's latest message came, as chat apps say it: the time for today,
  /// "Yesterday", the weekday for the five days before that, then the day and the month, with the
  /// year when it is not this one. A time on a day after today (a clock that was wrong) is a date.
  String listTime(DateTime at, DateTime now, {required bool use24Hour}) {
    // Counted in calendar days, in UTC so that a day with a changed clock is still one day.
    final daysAgo = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
    if (daysAgo == 0) return clock(at, use24Hour: use24Hour);
    if (daysAgo == 1) return yesterday;
    if (daysAgo > 1 && daysAgo < 7) return _written('EEEE').format(at);
    return _written(at.year == now.year ? listDayPattern : listDayPatternYear).format(at);
  }

  /// A day as the list of chats writes a date, for a changed name or an alarm: the day and the month,
  /// with the year when it is not this one.
  String nameDay(DateTime at, DateTime now) => _written(at.year == now.year ? listDayPattern : listDayPatternYear).format(at);

  /// When Stafett last heard from a person, for the line under their name in a direct chat: "just
  /// now", minutes for the last hour, the time for the rest of today, then "yesterday", the weekday
  /// and the date as the list of chats says them. A time after [now] (a clock that was wrong) is
  /// taken as now.
  String lastHeard(DateTime at, DateTime now, {required bool use24Hour}) {
    final minutes = now.difference(at).inMinutes;
    if (minutes < 1) return lastHeardNow;
    if (minutes < 60) return lastHeardMinutes(minutes);
    final daysAgo = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
    if (daysAgo == 0) return lastHeardToday(clock(at, use24Hour: use24Hour));
    if (daysAgo == 1) return lastHeardYesterday;
    return lastHeardOn(listTime(at, now, use24Hour: use24Hour));
  }
}
