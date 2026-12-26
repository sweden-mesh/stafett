import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/ui/stafett_app.dart';

import '../app/app_state_test.dart' show Radio;
import '../radio/support.dart';
import '../ui/chat_screen_test.dart' as chat show openChat;
import '../ui/first_run_support.dart';
import '../ui/first_run_test.dart' show kept;
import '../ui/my_radio_test.dart' as my show openMyRadio, openPage;
import '../ui/screens_test.dart' as screens show show;
import '../ui/screens_test.dart' show really, showGroups;
import '../ui/support.dart';

/// The Play Store's screenshots, drawn by the app's own screens with invented people and messages:
///
///   STORE_PICTURES=build/store flutter test test/store/pictures_test.dart
///
/// Without STORE_PICTURES nothing is drawn. Play wants 2 to 8 pictures, the long side at most twice
/// the short one: 1080 by 2160 here. docs/store/screenshots.md has the list.
final out = Platform.environment['STORE_PICTURES'];

class _Save extends GoldenFileComparator {
  @override
  Future<bool> compare(Uint8List picture, Uri golden) async {
    File('$out/${golden.path}').writeAsBytesSync(picture);
    return true;
  }

  @override
  Future<void> update(Uri golden, Uint8List picture) async {}
}

const channel = '#stafett-demo';
final demoSecret = List<int>.generate(16, (i) => 0x90 + i);

/// Public, the test channel and a private group; Karin, Nils and Elsa among the people.
Radio demoRadio() => Radio()
  ..slots = {
    0: channelFrame(0, 'Public', secret: publicSecret),
    1: channelFrame(1, 'Family', secret: List<int>.generate(16, (i) => 0x11 * i)),
    2: channelFrame(2, channel, secret: demoSecret),
  }
  ..contacts = [for (final (seed, name) in [(1, 'Karin'), (40, 'Nils'), (130, 'Elsa')]) contactFrame(seed: seed, name: name)];

Future<void> picture(WidgetTester tester, String name) async {
  tester.view.physicalSize = const Size(1080, 2160);
  tester.view.devicePixelRatio = 1080 / 390;
  await tester.pumpAndSettle();
  await expectLater(find.byType(StafettApp), matchesGoldenFile('$name.png'));
}

void main() {
  if (out == null) {
    test('the Play Store pictures', () {}, skip: 'drawn on request: STORE_PICTURES=<folder>');
    return;
  }
  setUpAll(() async {
    await loadFonts();
    Directory(out!).createSync(recursive: true);
    goldenFileComparator = _Save();
  });

  final karin = person(1, 'Karin'), nils = person(40, 'Nils'), elsa = person(130, 'Elsa');

  Future<Scene> talk(WidgetTester tester) async {
    final scene = await really(tester, () => Scene.open(radio: demoRadio()));
    final slots = scene.bench.app.channels.inUse;
    final demo = slots.firstWhere((s) => s.name == channel), family = slots.firstWhere((s) => s.name == 'Family');
    scene.time = DateTime(2026, 12, 1, 18, 40);
    await scene.heardFrom(nils, 'Back at the cabin now', time: 1);
    scene.time = DateTime(2026, 12, 2, 20, 15);
    await scene.heardOnChannel(publicSlot, 'Elsa: Good evening from the lake', time: 2);
    scene.time = DateTime(2026, 12, 3, 9, 2);
    await scene.heardOnChannel(demo, 'Karin: Is anyone out skiing today?', time: 3);
    scene.time = DateTime(2026, 12, 3, 9, 6);
    await scene.heardOnChannel(demo, 'Nils: Yes, the north trail is open', time: 4);
    scene.time = DateTime(2026, 12, 3, 9, 14);
    await scene.wrote(ConversationId.channel(demo), channel, 'We start from the car park at ten', DeliveryState.repeated, outboxId: 1);
    scene.time = DateTime(2026, 12, 3, 9, 20);
    await scene.heardOnChannel(demo, 'Elsa: I will bring coffee', time: 5);
    scene.time = DateTime(2026, 12, 3, 10, 5);
    await scene.wrote(ConversationId.contact(karin), 'Karin', 'Are you coming up today?', DeliveryState.delivered, outboxId: 2);
    scene.time = DateTime(2026, 12, 3, 10, 12);
    await scene.heardFrom(karin, 'Yes, there by eleven', time: 6);
    scene.time = DateTime(2026, 12, 3, 10, 14);
    await scene.wrote(ConversationId.contact(karin), 'Karin', 'The key is under the bench', DeliveryState.delivered, outboxId: 3);
    for (final id in [ConversationId.channel(publicSlot), ConversationId.channel(demo), ConversationId.contact(nils), ConversationId.contact(karin)]) {
      await scene.store.markRead(id);
    }
    scene.time = DateTime(2026, 12, 3, 11, 20);
    await scene.heardOnChannel(family, 'Nils: Dinner at six', time: 7);
    scene.time = DateTime(2026, 12, 3, 11, 42);
    await scene.heardFrom(elsa, 'Kettle is on if you pass by', time: 8);
    scene.time = noon;
    return scene;
  }

  testWidgets('1 and 2, the conversations', (tester) async {
    final scene = await talk(tester);
    await screens.show(tester, scene.bench.app, onOpenRadio: () {});
    await picture(tester, '1-people');
    await showGroups(tester);
    await picture(tester, '2-groups');
  });

  testWidgets('3 and 4, a chat with a person and one in a group', (tester) async {
    final scene = await talk(tester);
    await chat.openChat(tester, scene, 'Karin');
    await picture(tester, '3-chat');
    await tester.pumpWidget(const SizedBox());
    await chat.openChat(tester, scene, channel);
    await picture(tester, '4-group-chat');
  });

  testWidgets('5, a group\'s code to join by', (tester) async {
    final scene = await talk(tester);
    await chat.openChat(tester, scene, 'Family');
    await tester.tap(find.byKey(const Key('chat-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show the group\'s QR code'));
    await picture(tester, '5-join-a-group');
  });

  testWidgets('6, a lou radio\'s settings', (tester) async {
    final rig = await openRig(
      tester,
      kept: kept,
      setUp: (radio) => radio.rest
        ..version = 'v1.19.0-lou-24'
        ..console = {
          'lou': 'lou=1 chip=nrf52 has=power,lowbatt power=recommended held=- region=learning lowbatt=3300',
          'power': 'profile=recommended idle=0 gps=0 lna.off=0 rx=on',
          'get lowbatt': '> 3300 mV (battery 3900 mV, warn from 3500 mV)',
        },
    );
    await my.openMyRadio(tester, rig, tall: false);
    for (var i = 0; i < 5 && rig.app.louSettings == null; i++) {
      await settle(tester);
    }
    await my.openPage(tester, 'radio');
    await picture(tester, '6-radio');
  });
}
