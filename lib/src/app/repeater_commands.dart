/// The repeater's command line, as the firmware has it (src/helpers/CommonCLI.cpp and
/// CommonRadioPrefs.cpp of the Observer fork, checked 2026-12-20): the commands the search offers,
/// and the ones Stafett never sends.
library;

/// One command the search offers: how it is typed, and what it does.
class RepeaterCommand {
  const RepeaterCommand(this.line, this.what);

  /// As typed, with `<value>` where something goes.
  final String line;
  final String what;
}

/// What the search offers. Not offered: the private key, erasing, firmware updates (see
/// [refusal]), and the serial console's own commands, which the firmware answers only there.
const List<RepeaterCommand> repeaterCommands = [
  RepeaterCommand('ver', 'Its firmware'),
  RepeaterCommand('clock', 'Its clock'),
  RepeaterCommand('neighbors', 'Repeaters it hears directly'),
  RepeaterCommand('stats', 'Its counters'),
  RepeaterCommand('clear stats', 'Starts its counters again'),
  RepeaterCommand('advert', 'Sends an advert to the whole mesh'),
  RepeaterCommand('advert.zerohop', 'Sends an advert to the radios near it'),
  RepeaterCommand('reboot', 'Restarts it'),
  RepeaterCommand('get name', 'Its name'),
  RepeaterCommand('get role', 'What it is'),
  RepeaterCommand('get public.key', 'Its address'),
  RepeaterCommand('get radio', 'Frequency, bandwidth, SF and CR'),
  RepeaterCommand('get tx', 'Its transmit power, in dBm'),
  RepeaterCommand('set tx <dBm>', 'Its transmit power: within the legal limit with your antenna'),
  RepeaterCommand('get repeat', 'Whether it passes messages on'),
  RepeaterCommand('set repeat on|off', 'Off: it stops being a repeater'),
  RepeaterCommand('get flood.max', 'How many hops a message travels'),
  RepeaterCommand('set flood.max <hops>', 'At most 64'),
  RepeaterCommand('get flood.max.advert', 'How many hops an advert travels'),
  RepeaterCommand('set flood.max.advert <hops>', 'At most 64'),
  RepeaterCommand('get flood.max.unscoped', 'How many hops a message with no region travels'),
  RepeaterCommand('set flood.max.unscoped <hops>', 'At most 64'),
  RepeaterCommand('get path.hash.mode', 'Route mark size: 1 is 2 bytes, 2 is 3 bytes'),
  RepeaterCommand('set path.hash.mode 1|2', '2 bytes (1) or 3 bytes (2, the default)'),
  RepeaterCommand('get advert.interval', 'Minutes between adverts to the radios near it'),
  RepeaterCommand('set advert.interval <minutes>', 'Up to 240, 0 for off'),
  RepeaterCommand('get flood.advert.interval', 'Hours between adverts to the whole mesh'),
  RepeaterCommand('set flood.advert.interval <hours>', '3 to 168, 0 for off'),
  RepeaterCommand('get txdelay', 'How long it waits before passing on a message'),
  RepeaterCommand('set txdelay <factor>', 'Longer waits mean fewer collisions, slower delivery'),
  RepeaterCommand('get direct.txdelay', 'The same for messages sent along a known route'),
  RepeaterCommand('set direct.txdelay <factor>', 'The same for messages sent along a known route'),
  RepeaterCommand('get rxdelay', 'Extra wait for messages heard weakly'),
  RepeaterCommand('set rxdelay <0-20>', 'Extra wait for messages heard weakly'),
  RepeaterCommand('get af', 'Airtime factor: how long it stays quiet after sending'),
  RepeaterCommand('set af <factor>', 'Airtime factor: how long it stays quiet after sending'),
  RepeaterCommand('get int.thresh', 'Interference threshold'),
  RepeaterCommand('set int.thresh <dB>', 'Interference threshold'),
  RepeaterCommand('get loop.detect', 'How hard it drops looping messages'),
  RepeaterCommand('set loop.detect off|minimal|moderate|strict', 'How hard it drops looping messages'),
  RepeaterCommand('get advert.loc', 'Whether its adverts carry its position'),
  RepeaterCommand('set advert.loc none|share|prefs', 'Whether its adverts carry its position'),
  RepeaterCommand('get guest.password', 'The guest password'),
  RepeaterCommand('set guest.password <password>', 'The guest password'),
  RepeaterCommand('get owner.info', 'The owner\'s note'),
  RepeaterCommand('set owner.info <text>', 'The owner\'s note, | for a new line'),
  RepeaterCommand('region', 'Its regions'),
  RepeaterCommand('region home', 'Its home region'),
  RepeaterCommand('region default', 'Its default region'),
  RepeaterCommand('region save', 'Keeps the regions over a restart'),
];

/// The commands whose words contain [query], all of them for an empty one.
List<RepeaterCommand> commandsMatching(String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return repeaterCommands;
  return [
    for (final c in repeaterCommands)
      if (c.line.toLowerCase().contains(q) || c.what.toLowerCase().contains(q)) c,
  ];
}

/// Why Stafett will not send [line], or null when it will. Refused: its private key, erasing it,
/// firmware updates (operator 2026-12-20), and a route mark size other than 2 or 3 bytes
/// (`path.hash.mode` 1 or 2; 0, one byte, is against the national guidelines).
RepeaterRefusal? refusal(String line) {
  final words = line.trim().toLowerCase().split(RegExp(r'\s+'));
  if (words.isEmpty || words.first.isEmpty) return null;
  final first = words.first;
  final second = words.length > 1 ? words[1] : '';
  if ((first == 'get' || first == 'set') && second == 'prv.key') return RepeaterRefusal.privateKey;
  if (first == 'erase') return RepeaterRefusal.erase;
  if (first == 'start' && second == 'ota') return RepeaterRefusal.firmware;
  if (first == 'set' && second == 'path.hash.mode') {
    final mode = words.length > 2 ? words[2] : '';
    if (mode != '1' && mode != '2') return RepeaterRefusal.pathHash;
  }
  return null;
}

/// What [refusal] found.
enum RepeaterRefusal { privateKey, erase, firmware, pathHash }
