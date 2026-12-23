/// The alarm of a lou radio (MeshCore-lou-core, docs/companion-lou.md): one message on the hashtag
/// group #sos, in FieldMesh's words, `!SOS 48.7758,9.1829 bat78%` or `!SOS no GPS bat78%`.
library;

/// The one group alarms are sent in and heard in.
const String alarmGroup = '#sos';

/// True for a message that is an alarm: `!SOS` anywhere in a text heard in [alarmGroup], and only
/// there. The same words in any other group are an ordinary message: FieldMesh keeps the same
/// rule, and it is what stops a joke in a busy group from sounding like an emergency.
bool isAlarm({required String group, required String text}) => group == alarmGroup && text.contains('!SOS');
