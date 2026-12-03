import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stafett/src/radio/channel_list.dart';
import 'package:stafett/src/radio/contact.dart';
import 'package:stafett/src/radio/incoming_message.dart';
import 'package:stafett/src/radio/outbox.dart';
import 'package:stafett/src/store/chat_store.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/theme/stafett_theme.dart';

import '../app/app_state_test.dart' as app_state show bench;
import '../app/app_state_test.dart' show Bench, Radio;
import '../radio/support.dart';

/// The app's typeface and the icon font, so that a golden shows letters and not boxes.
Future<void> loadFonts() async {
  final typeface = FontLoader(StafettType.family);
  for (final weight in ['Regular', 'Bold']) {
    final bytes = File('assets/fonts/AtkinsonHyperlegibleNext-$weight.ttf').readAsBytesSync();
    typeface.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await typeface.load();
  final root = Platform.environment['FLUTTER_ROOT'];
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (root != null && icons.existsSync()) {
    final loader = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await loader.load();
  }
}

/// A phone screen of 390 by 844.
void phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
}

// Invented names, in the style the mesh uses.
const hill = 'SE-XXX-Hill-1A2B';
const lake = 'SE-XXX-Lake-9C0D';
const tall = 'Tall-7 Mobile';
const mast = 'SE-XXX-Mast-77AF';

final publicSecret = List<int>.generate(16, (i) => 0x30 + i);
final trailSecret = List<int>.generate(16, (i) => 0xC0 + i);
final publicSlot = ChannelSlot.parse(Uint8List.fromList(channelFrame(0, 'Public', secret: publicSecret)));
final trailSlot = ChannelSlot.parse(Uint8List.fromList(channelFrame(2, '#vandring', secret: trailSecret)));

Contact person(int seed, String name) => Contact.parse(Uint8List.fromList(contactFrame(seed: seed, name: name)));

final hillContact = person(1, hill);
final lakeContact = person(40, lake);
final tallContact = person(80, tall);

/// The moment the tests call now, by the phone's own clock.
final noon = DateTime(2026, 12, 3, 12);

/// A radio with two channels, three people and a repeater among its contacts.
Radio meshRadio() => Radio()
  ..slots = {0: channelFrame(0, 'Public', secret: publicSecret), 2: channelFrame(2, '#vandring', secret: trailSecret)}
  ..contacts = [
    contactFrame(seed: 80, name: tall),
    contactFrame(seed: 1, name: hill),
    contactFrame(seed: 120, name: mast, type: 2),
    contactFrame(seed: 40, name: lake),
  ];

/// A store whose clock a test sets, and the bench around it.
class Scene {
  Scene(this.bench, this.store, this._clock);

  final Bench bench;
  final MemoryChatStore store;
  final List<DateTime> _clock;

  set time(DateTime at) => _clock[0] = at;

  static Future<Scene> open({bool connect = true, Radio? radio}) async {
    final clock = [noon];
    final store = MemoryChatStore(now: () => clock[0]);
    return Scene(await app_state.bench(store: store, connect: connect, radio: radio ?? meshRadio()), store, clock);
  }

  Future<void> heardOnChannel(ChannelSlot slot, String text, {int time = 1700000300}) => store.addIncoming(
    ConversationId.channel(slot),
    IncomingMessage.parse(Uint8List.fromList(channelMessageFrame(channel: slot.index, text: text, time: time))),
    title: slot.name,
  );

  Future<void> heardFrom(Contact from, String text, {int time = 1700000200}) => store.addIncoming(
    ConversationId.contact(from),
    IncomingMessage.parse(Uint8List.fromList(directFrame(seed: from.publicKey[0], text: text, time: time))),
    title: from.name,
  );

  Future<void> wrote(ConversationId id, String title, String text, DeliveryState state, {required int outboxId}) => store.addOutgoing(
    id,
    OutgoingMessage(
      id: outboxId,
      channelIndex: id.isChannel ? 0 : null,
      text: text,
      senderTime: 1700000400,
      state: state,
      attempts: 1,
    ),
    title: title,
  );

  /// Five conversations: one with two unread messages, one whose latest message was not sent.
  Future<void> fiveConversations() async {
    time = DateTime(2026, 11, 28, 9, 12);
    await heardOnChannel(publicSlot, '$mast: Anyone on from the north side?');
    time = DateTime(2026, 12, 1, 18, 40);
    await heardFrom(lakeContact, 'Back at the cabin now');
    time = DateTime(2026, 12, 2, 21, 3);
    await wrote(ConversationId.channel(trailSlot), '#vandring', 'Trail is clear up to the ridge', DeliveryState.repeated, outboxId: 901);
    time = DateTime(2026, 12, 3, 8, 15);
    await wrote(ConversationId.contact(hillContact), hill, 'Are you coming up today?', DeliveryState.failed, outboxId: 902);
    for (final id in [ConversationId.channel(publicSlot), ConversationId.contact(lakeContact)]) {
      await store.markRead(id);
    }
    time = DateTime(2026, 12, 3, 11, 38);
    await heardFrom(tallContact, 'On the ridge, wind from the west', time: 1700000500);
    time = DateTime(2026, 12, 3, 11, 42);
    await heardFrom(tallContact, 'Kettle is on if you pass by', time: 1700000600);
    time = noon;
  }
}
