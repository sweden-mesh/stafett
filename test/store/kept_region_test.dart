import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/scope/scope_engine.dart';
import 'package:stafett/src/store/kept_region.dart';
import 'package:stafett/src/store/kept_votes.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

import '../scope/scope_controller_test.dart' show announcement, bench, relay;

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
  const day = Duration(days: 1);

  test('the region learned before a restart is in use at once after it, a day later: not the country\'s', () async {
    final store = MemoryChatStore();
    final first = bench(country: 'SE');
    final kept = await KeptRegion.attach(store, first.controller);
    await KeptVotes.attach(store, first.controller);
    await first.start();
    await first.hear(announcement('jkp'));
    await kept.saved;
    expect(KeptRegion.read(await store.setting(KeptRegion.settingKey))?.$1, 'jkp');

    final again = bench(country: 'SE');
    await again.pass(day); // the votes are long out of their window
    await KeptRegion.attach(store, again.controller);
    await KeptVotes.attach(store, again.controller);
    expect(again.controller.choice, const ScopeChoice('jkp', ScopeSource.learned));
  });

  test('a region dropped by two unrepeated sends is saved as none: the next start has the country\'s', () async {
    final store = MemoryChatStore();
    final first = bench(country: 'SE');
    final kept = await KeptRegion.attach(store, first.controller);
    await first.start();
    await first.hear(announcement('jkp'));
    await first.hear(relay);
    await first.unrepeatedMessage();
    await first.unrepeatedMessage();
    await kept.saved;
    expect(await store.setting(KeptRegion.settingKey), isNull);

    final again = bench(country: 'SE');
    await KeptRegion.attach(store, again.controller);
    expect(again.controller.choice, const ScopeChoice('se', ScopeSource.country));
  });

  test('another announcement for the same region saves the newer time; the same choice saves nothing new', () async {
    final store = MemoryChatStore();
    final b = bench(country: 'SE');
    final kept = await KeptRegion.attach(store, b.controller);
    await b.start();
    await b.hear(announcement('jkp'));
    await kept.saved;
    final first = KeptRegion.read(await store.setting(KeptRegion.settingKey))!;
    await b.pass(const Duration(minutes: 5));
    await b.hear(announcement('jkp', repeater: 2));
    await kept.saved;
    final later = KeptRegion.read(await store.setting(KeptRegion.settingKey))!;
    expect(later.$1, 'jkp');
    expect(later.$2 - first.$2, const Duration(minutes: 5).inMilliseconds);
  });

  test('what is not a kept region reads as none, and a name that is not a region is not taken', () {
    expect(KeptRegion.read(null), isNull);
    expect(KeptRegion.read('not json'), isNull);
    expect(KeptRegion.read('[1]'), isNull);
    expect(KeptRegion.read('{"g":"jkp","t":"x"}'), isNull);
    expect(KeptRegion.read('{"g":"jkp","t":7}'), ('jkp', 7));
    expect(KeptRegion.write(null, 7), isNull);
    final engine = ScopeEngine(countryCode: 'SE')..restoreLearned('Not A Region', 1, 2);
    expect(engine.choice(2), const ScopeChoice('se', ScopeSource.country));
  });

  test('a region that could not be saved is saved later, also when it is the same, and closing goes on', () async {
    final store = _FullStore();
    final b = bench(country: 'SE');
    final kept = await KeptRegion.attach(store, b.controller);
    await b.start();
    await b.hear(announcement('jkp'));
    await kept.saved;
    store.full = false;
    await b.hear(announcement('jkp', repeater: 2));
    await kept.dispose();
    expect(KeptRegion.read(await store.setting(KeptRegion.settingKey))?.$1, 'jkp');
  });
}
