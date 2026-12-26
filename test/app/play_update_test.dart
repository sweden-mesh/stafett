import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/app/app_update.dart';
import 'package:stafett/src/app/phone/phone_play.dart';
import 'package:stafett/src/app/play_update.dart';
import 'package:stafett/src/store/memory_chat_store.dart';

/// Google Play with no phone: [code] is what it has for this app, null for nothing newer.
class FakePlay implements PlayStore {
  FakePlay({this.code, this.fetched = false});

  int? code;
  bool fetched;

  /// What the next [fetch] ends with, after [hold] when that is set.
  PlayFetch answer = PlayFetch.fetched;
  Completer<void>? hold;
  bool restarts = true;
  int fetches = 0, restarted = 0;

  @override
  Future<({int code, bool fetched})?> newer() async => code == null ? null : (code: code!, fetched: fetched);

  @override
  Future<PlayFetch> fetch(UpdateProgress progress) async {
    fetches++;
    progress(1, 4);
    await hold?.future;
    return answer;
  }

  @override
  Future<bool> restart() async {
    restarted++;
    return restarts;
  }
}

/// A fetch whose size is unknown at first, and that ends past what was said.
class SizedPlay extends FakePlay {
  SizedPlay() : super(code: 31);

  @override
  Future<PlayFetch> fetch(UpdateProgress progress) async {
    progress(0, 0);
    progress(5, 4);
    await pumpEventQueue();
    return PlayFetch.fetched;
  }
}

/// [play] behind the same [Updates] as GitHub's offers.
Updates playUpdates(FakePlay play, [MemoryChatStore? store]) {
  final source = PlayUpdate(play, store ?? MemoryChatStore());
  return Updates(source, source);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('nothing newer: no offer, and "Update" does nothing', () async {
    final play = FakePlay();
    final updates = playUpdates(play);
    await updates.look();
    await updates.update();
    expect(updates.offer, isNull);
    expect(play.fetches, 0);
  });

  test('a newer build is offered without a version, and nothing is fetched before "Update"', () async {
    final play = FakePlay(code: 31);
    final updates = playUpdates(play);
    await updates.look();
    expect(updates.offer?.name, isNull);
    expect(updates.state, UpdateState.idle);
    expect(play.fetches, 0);
    expect(play.restarted, 0);
  });

  test('fetched with its progress, then a second press restarts the app', () async {
    final play = FakePlay(code: 31)..hold = Completer<void>();
    final updates = playUpdates(play);
    await updates.look();
    final done = updates.update();
    await pumpEventQueue();
    expect(updates.state, UpdateState.downloading);
    expect(updates.progress, 0.25);
    play.hold!.complete();
    await done;
    expect(updates.state, UpdateState.restart);
    expect(play.restarted, 0, reason: 'never without the person');
    await updates.update();
    expect(play.restarted, 1);
    expect(play.fetches, 1);
    expect(updates.state, UpdateState.restart, reason: 'on its way down: no word of a failure');
  });

  test('no to Play\'s question: the offer stays as it was, with nothing said', () async {
    final play = FakePlay(code: 31)..answer = PlayFetch.declined;
    final updates = playUpdates(play);
    await updates.look();
    await updates.update();
    expect(updates.state, UpdateState.idle);
    expect(updates.offer, isNotNull);
  });

  test('a fetch that failed says so and can be pressed again', () async {
    final play = FakePlay(code: 31)..answer = PlayFetch.failed;
    final updates = playUpdates(play);
    await updates.look();
    await updates.update();
    expect(updates.state, UpdateState.failed);
    play.answer = PlayFetch.fetched;
    await updates.update();
    expect(updates.state, UpdateState.restart);
  });

  testWidgets('a fetch Play says nothing about for five minutes gives the button back', (tester) async {
    final play = FakePlay(code: 31)..hold = Completer<void>();
    final updates = playUpdates(play);
    await updates.look();
    unawaited(updates.update());
    await tester.pump(PlayUpdate.silence - const Duration(seconds: 1));
    expect(updates.state, UpdateState.downloading);
    await tester.pump(const Duration(seconds: 1));
    expect(updates.state, UpdateState.failed);
    play.hold!.complete(); // too late: found at the next look instead
    play.fetched = true;
    await tester.pump();
    await updates.look();
    expect(updates.state, UpdateState.restart);
  });

  test('a restart Play could not make is said', () async {
    final play = FakePlay(code: 31, fetched: true)..restarts = false;
    final updates = playUpdates(play);
    await updates.look();
    await updates.update();
    expect(updates.state, UpdateState.failed);
    expect(play.fetches, 0);
  });

  test('fetched before the app was closed: only the restart is left', () async {
    final updates = playUpdates(FakePlay(code: 31, fetched: true));
    await updates.look();
    expect(updates.state, UpdateState.restart);
  });

  test('a look that finds the offered build fetched meanwhile goes on to the restart, and stays there', () async {
    final play = FakePlay(code: 31);
    final updates = playUpdates(play);
    await updates.look();
    play.fetched = true;
    await updates.look();
    expect(updates.state, UpdateState.restart);
    play.fetched = false;
    await updates.look();
    expect(updates.state, UpdateState.restart, reason: 'the same build, already here');
  });

  // The app looks again each time it comes back to the screen, also from Play's own question.
  test('a still newer build found during a fetch waits: no second fetch beside the first', () async {
    final play = FakePlay(code: 31)..hold = Completer<void>();
    final updates = playUpdates(play);
    await updates.look();
    final done = updates.update();
    await pumpEventQueue();
    play.code = 32;
    await updates.look();
    expect(updates.state, UpdateState.downloading);
    await updates.update();
    expect(play.fetches, 1);
    play.hold!.complete();
    await done;
    expect(updates.state, UpdateState.restart);
  });

  // Play says 0 bytes in all until it knows the size.
  test('a fetch of unknown size shows no share, and one past its end shows all of it', () async {
    final play = SizedPlay();
    final updates = playUpdates(play);
    await updates.look();
    final shares = <double?>[];
    final heard = updates.changes.listen((_) => shares.add(updates.progress));
    await updates.update();
    await pumpEventQueue();
    await heard.cancel();
    expect(shares, [null, 1, null]);
  });

  test('the toast put away stays away for that build, and comes for the next', () async {
    final store = MemoryChatStore();
    final play = FakePlay(code: 9);
    final updates = playUpdates(play, store);
    await updates.look();
    expect(updates.toast, isNotNull);
    await updates.putToastAway();
    final again = playUpdates(play, store);
    await again.look();
    expect(again.toast, isNull);
    play.code = 10;
    await again.look();
    expect(again.toast, isNotNull, reason: 'build 10 is newer than 9');
  });

  group('the phone', () {
    const channel = MethodChannel('stafett/play');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    void phone(Future<Object?> Function(MethodCall call) answer) {
      messenger.setMockMethodCallHandler(channel, answer);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    test('the sideloaded build has no store: nothing newer, a fetch fails, no restart', () async {
      final play = PhonePlay();
      expect(await play.newer(), isNull);
      expect(await play.fetch((_, _) {}), PlayFetch.failed);
      expect(await play.restart(), isFalse);
    });

    test('what Play has is read, and an answer without a build number is nothing', () async {
      Object? found = {'code': 31, 'fetched': true};
      phone((call) async => call.method == 'newer' ? found : null);
      expect(await PhonePlay().newer(), (code: 31, fetched: true));
      found = {'code': 32};
      expect(await PhonePlay().newer(), (code: 32, fetched: false));
      found = <Object?, Object?>{};
      expect(await PhonePlay().newer(), isNull);
      phone((_) async => throw PlatformException(code: 'play'));
      expect(await PhonePlay().newer(), isNull);
    });

    for (final (said, how) in [('fetched', PlayFetch.fetched), ('declined', PlayFetch.declined), ('failed', PlayFetch.failed), ('?', PlayFetch.failed)]) {
      test('a fetch that ends "$said", with its progress', () async {
        final heard = <(int, int)>[];
        phone((call) async {
          final step = channel.codec.encodeMethodCall(const MethodCall('progress', [5, 20]));
          await messenger.handlePlatformMessage(channel.name, step, (_) {});
          return said;
        });
        expect(await PhonePlay().fetch((a, b) => heard.add((a, b))), how);
        expect(heard, [(5, 20)]);
      });
    }

    test('the restart is asked of Play', () async {
      final asked = <String>[];
      phone((call) async {
        asked.add(call.method);
        return true;
      });
      expect(await PhonePlay().restart(), isTrue);
      expect(asked, ['restart']);
    });
  });
}
