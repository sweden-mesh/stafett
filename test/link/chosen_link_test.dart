import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/link/chosen_link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'slow_link.dart';

void main() {
  group('two choices while the old link closes', () {
    for (final forgotten in [false, true]) {
      test(forgotten ? 'none after one: none stays' : 'one after another: the last stays', () async {
        final link = ChosenLink(), old = SlowToClose(), first = ScriptedLink(), last = forgotten ? null : ScriptedLink();
        await link.choose(old);
        await old.open();
        final slow = link.choose(first);
        await pumpEventQueue();
        await link.choose(last);
        expect(link.chosen, last);
        old.gone.complete();
        await slow;
        expect((link.chosen, link.hasRadio), (last, !forgotten));
        final frames = <int>[];
        link.frames.listen((frame) => frames.add(frame.first));
        first.fromRadio([1]);
        last?.fromRadio([2]);
        await pumpEventQueue();
        expect(frames, forgotten ? isEmpty : [2]);
      });
    }
  });
}
