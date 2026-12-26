/// The alarm of a lou radio (MeshCore-lou-core, docs/companion-lou.md): one message on the hashtag
/// group #sos, in FieldMesh's words, `!SOS 48.7758,9.1829 bat78%` or `!SOS no GPS bat78%`.
library;

/// The one group alarms are sent in and heard in.
const String alarmGroup = '#sos';

/// True for a message that is an alarm: `!SOS` anywhere in a text heard in [alarmGroup], and only
/// there. The same words in any other group are an ordinary message: FieldMesh keeps the same
/// rule, and it is what stops a joke in a busy group from sounding like an emergency.
bool isAlarm({required String group, required String text}) => group == alarmGroup && text.contains('!SOS');

/// True for the message that ends an alarm, in [alarmGroup] only.
bool isAllClear({required String group, required String text}) => group == alarmGroup && text.contains('!ALLCLEAR');

/// What an alarm or an all-clear says. [place] and [battery] (percent) are null where it says
/// none; [whole] is true when the text holds nothing more, so that plain words can stand for it.
typedef AlarmFacts = ({(double, double)? place, int? battery, bool whole});

final RegExp _alarmForm = RegExp(r'!(?:SOS(?: (?:no GPS|(-?\d{1,2}(?:\.\d+)?),(-?\d{1,3}(?:\.\d+)?)))?|ALLCLEAR)(?: bat(\d{1,3})%)?');

AlarmFacts alarmFacts(String text) {
  final found = _alarmForm.firstMatch(text);
  if (found == null) return (place: null, battery: null, whole: false);
  final latitude = double.tryParse(found.group(1) ?? ''), longitude = double.tryParse(found.group(2) ?? '');
  // 0,0 is what a radio with no place writes, and beyond the poles there is nobody.
  final known = latitude != null && longitude != null && latitude.abs() <= 90 && longitude.abs() <= 180 && (latitude != 0 || longitude != 0);
  final battery = int.tryParse(found.group(3) ?? '');
  return (
    place: known ? (latitude, longitude) : null,
    battery: battery != null && battery <= 100 ? battery : null,
    whole: found.group(0) == text.trim() && (known || latitude == null),
  );
}
