import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/scope/region_announcement.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/kept_votes.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../scope/scope_controller_test.dart' show announcement, bench;

/// A store on a full phone, while [full].
class _FullStore extends MemoryChatStore {
  bool full = true;

  @override
  Future<void> putSetting(String key, String? value) async {
    if (full) throw StateError('the disk is full');
    return super.putSetting(key, value);
  }
}

void main() {
  const minute = Duration(minutes: 1);

  test('the votes heard before a restart elect the region at once after it', () async {
    final store = MemoryChatStore();
    final first = bench(country: 'SE');
    final kept = await KeptVotes.attach(store, first.controller);
    await first.start();
    await first.hear(announcement('jkp'));
    await first.hear(announcement('jkp', repeater: 2));
    await kept.saved;
    expect(first.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));

    final again = bench(country: 'SE');
    await KeptVotes.attach(store, again.controller);
    expect(again.controller.choice, const ScopeChoice('jkp', ScopeSource.learned),
        reason: 'not the country\'s region until the repeaters announce again');
  });

  test('a vote older than the vote window does not count after a restart', () async {
    final store = MemoryChatStore();
    final first = bench(country: 'SE');
    final kept = await KeptVotes.attach(store, first.controller);
    await first.start();
    await first.hear(announcement('jkp'));
    await kept.saved;

    final late = bench(country: 'SE');
    await late.pass(minute * 31); // the new bench's clock runs on from the same phone time
    await KeptVotes.attach(store, late.controller);
    expect(late.controller.choice, const ScopeChoice('se', ScopeSource.country));

    final soon = bench(country: 'SE');
    await soon.pass(minute * 29);
    await KeptVotes.attach(store, soon.controller);
    expect(soon.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
  });

  test('a newer announcement from the same repeater replaces its kept vote', () async {
    final store = MemoryChatStore();
    final b = bench(country: 'SE');
    final kept = await KeptVotes.attach(store, b.controller);
    await b.start();
    await b.hear(announcement('jkp'));
    await b.hear(announcement('ost'));
    await kept.saved;
    final votes = KeptVotes.read(await store.setting(KeptVotes.settingKey));
    expect(votes.map((v) => v.region), ['ost']);
  });

  test('restored votes lose to a newer vote of the same repeater, and a vote from the future is dropped', () {
    final engine = ScopeEngine(countryCode: 'SE');
    engine.heardAnnouncement(const RegionAnnouncement(repeater: 'aa', region: 'ost', snr: 5), 1000);
    engine.restoreVotes([const HeardVote('aa', 'jkp', 5, 900), const HeardVote('bb', 'jkp', 5, 2000)], 1500);
    expect(engine.heardVotes(1500).map((v) => '${v.repeater}:${v.region}'), ['aa:ost']);
    expect(engine.choice(1500).scope, 'ost');
  });

  test('anything in the setting that is not votes reads as none', () {
    expect(KeptVotes.read(null), isEmpty);
    expect(KeptVotes.read('not json'), isEmpty);
    expect(KeptVotes.read('{"r":"aa"}'), isEmpty);
    expect(KeptVotes.read('[{"r":"aa","g":"jkp","s":5,"t":"x"},{"r":"bb","g":"jkp","s":5,"t":7}]'),
        [const HeardVote('bb', 'jkp', 5, 7)]);
  });

  test('a kept vote with a name that is not a region is not taken', () {
    final engine = ScopeEngine();
    engine.restoreVotes([const HeardVote('aa', 'Not A Region', 5, 100)], 200);
    expect(engine.heardVotes(200), isEmpty);
  });

  test('votes that could not be saved are saved with the next one, and closing goes on', () async {
    final store = _FullStore();
    final b = bench(country: 'SE');
    final kept = await KeptVotes.attach(store, b.controller);
    await b.start();
    await b.hear(announcement('jkp'));
    await kept.saved;
    store.full = false;
    await b.hear(announcement('jkp', repeater: 2));
    await kept.dispose();
    expect(KeptVotes.read(await store.setting(KeptVotes.settingKey)), hasLength(2));
  });
}
