import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/radio_parts.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';

import '../radio/support.dart';

void main() {
  final phoneTime = DateTime.utc(2026, 12, 26, 12);

  RadioParts parts(ScriptedLink link, FakeTimers timers) =>
      RadioParts(link, now: () => phoneTime, newTimer: timers.call, timeout: const Duration(seconds: 7));

  test('put away, every part ends its news, and the link is left as it is', () async {
    final link = ScriptedLink();
    await link.open();
    final radio = parts(link, FakeTimers());
    final ended = <String>{};
    void watch(String name, Stream<Object?> news) => news.listen((_) {}, onDone: () => ended.add(name));
    watch('session', radio.session.starts);
    watch('contacts', radio.contacts.changed);
    watch('channels', radio.channels.changed);
    watch('inbox', radio.inbox.messages);
    watch('outbox', radio.outbox.updates);
    watch('scope', radio.scope.choices);
    await pumpEventQueue();
    expect(ended, isEmpty);
    await radio.dispose();
    await pumpEventQueue();
    expect(ended, {'session', 'contacts', 'channels', 'inbox', 'outbox', 'scope'});
    expect(link.state, LinkState.connected, reason: 'who gave the link closes it');
  });

  test('a radio that says nothing is given the time asked for', () async {
    final timers = FakeTimers();
    final link = ScriptedLink();
    await link.open();
    final radio = parts(link, timers);
    Object? failed;
    radio.session.start().catchError((Object error) => failed = error);
    await pumpEventQueue();
    timers.elapse(const Duration(seconds: 6));
    await pumpEventQueue();
    expect(failed, isNull);
    timers.elapse(const Duration(seconds: 2));
    await pumpEventQueue();
    expect(failed, isNotNull);
    await radio.dispose();
  });
}
