/// The commands that may go to the radio through the bridge. The same exact list as the server's
/// (`gpsapi.py`): not "everything that starts with get", since some answers hold a password or a
/// key. Nothing that makes the radio transmit, and nothing that changes what it tells others.
final RegExp _commands = RegExp(
  r'^(?:ver|clock'
  r'|gps(?: (?:on|off|fix|nav|diag|fix_stats|period|firstfix))?'
  r'|gps period [0-9]{1,5}'
  r'|get (?:name|radio|freq|tx|role|gps|lowbatt|quiet|pos\.round|adc\.multiplier))$',
);

bool commandAllowed(String text) => _commands.hasMatch(text);

final RegExp _interval = RegExp(r'^interval ([0-9]{1,4})$');

/// The seconds of `interval N`, which is for the phone itself. Null for anything else, and for
/// less than 1 or more than 3600.
int? intervalOf(String text) {
  final seconds = int.tryParse(_interval.firstMatch(text)?[1] ?? '');
  return seconds != null && seconds >= 1 && seconds <= 3600 ? seconds : null;
}
