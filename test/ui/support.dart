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

/// The typeface an Android phone has (Roboto) and the icon font, so that a golden shows letters and
/// not boxes. The app bundles no typeface: the files are read from the Flutter SDK's own cache, for
/// the tests only. With no SDK cache to read, the goldens cannot be compared and the test says so.
Future<void> loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  final fonts = Directory('$root/bin/cache/artifacts/material_fonts');
  if (root == null || !fonts.existsSync()) fail('no Roboto to draw with: FLUTTER_ROOT has no bin/cache/artifacts/material_fonts');
  Future<void> load(String family, List<File> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await loader.load();
  }

  await load('Roboto', [for (final weight in ['Regular', 'Medium', 'Bold']) File('${fonts.path}/Roboto-$weight.ttf')]);
  await load('MaterialIcons', [File('${fonts.path}/MaterialIcons-Regular.otf')]);
  // The public address is in the platform's "monospace". The SDK carries Roboto Mono with its tools.
  final mono = File('$root/bin/cache/dart-sdk/bin/resources/devtools/assets/fonts/Roboto_Mono/RobotoMono-Regular.ttf');
  if (mono.existsSync()) await load(StafettType.mono, [mono]);
}

/// A phone screen of 390 by 844.
void phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
}

// Invented names. People mostly carry a name a person would give; the names that look like codes
// belong to the fixed radios on masts, which are not shown as people. One such name is kept, as a
// sender in a group, because a name is whatever its owner set.
const hill = 'Karin';
const lake = 'Nils';
const tall = 'Tall-7 Mobile';
const mast = 'SE-XXX-Mast-77AF';

/// A name too long for one line of a row.
const longName = 'Ann-Charlotte Bergman Sundqvist';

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

/// The radio of [meshRadio], which also answers the command that makes it say its name.
class HelloRadio extends Radio {
  HelloRadio() {
    final mesh = meshRadio();
    slots = mesh.slots;
    contacts = mesh.contacts;
  }

  /// Command 7: the radio says its name.
  static const int sayName = 7;

  bool refuseAdvert = false;

  @override
  Iterable<List<int>> answer(Uint8List f) => f[0] == sayName && !silent ? [refuseAdvert ? [1, 2] : ok] : super.answer(f);
}

/// A radio whose own name is as long as a name can be: 31 bytes.
class LongNamedRadio extends Radio {
  LongNamedRadio() {
    final mesh = meshRadio();
    slots = mesh.slots;
    contacts = mesh.contacts;
  }

  static const String name = 'Ann-Charlotte Bergman Sundqvist';

  @override
  Iterable<List<int>> answer(Uint8List f) => f[0] == cmdAppStart && !silent ? [selfInfoFrame(name: name)] : super.answer(f);
}

/// A store whose clock a test sets, and the bench around it.
class Scene {
  Scene(this.bench, this.store, this._clock);

  final Bench bench;
  final MemoryChatStore store;
  final List<DateTime> _clock;

  set time(DateTime at) => _clock[0] = at;

  /// [autoGroups]: as `app_state.bench`'s. [own]: a store of the test's own, whose clock it then sets itself.
  static Future<Scene> open({bool connect = true, Radio? radio, bool autoGroups = true, MemoryChatStore? own}) async {
    final clock = [noon];
    final store = own ?? MemoryChatStore(now: () => clock[0]);
    return Scene(
      await app_state.bench(store: store, connect: connect, radio: radio ?? meshRadio(), autoGroups: autoGroups),
      store,
      clock,
    );
  }

  /// [hops]: the radios that passed it on before this one heard it.
  Future<void> heardOnChannel(ChannelSlot slot, String text, {int time = 1700000300, int hops = 2}) => store.addIncoming(
    ConversationId.channel(slot),
    IncomingMessage.parse(Uint8List.fromList(channelMessageFrame(channel: slot.index, text: text, time: time, pathLength: hops))),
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

  /// Twelve conversations, newest first: the first has a name and a message too long for a row and
  /// three unread messages; the rest are people and groups from today back to last year.
  Future<void> twelveConversations() async {
    final people = [
      for (final (i, name) in ['Elsa', 'Olle Berg', 'Ove', 'Maja', 'North-3 Cabin', 'Anders', 'Sven Mobile'].indexed)
        person(130 + 10 * i, name),
    ];
    final said = [
      'See you at the car park',
      'Thanks, that worked',
      'Fog on the south side',
      'Is the shelter free on Saturday?',
      'Wood is stacked by the door',
      'Call me on the radio at eight',
      'Good night',
    ];
    final days = [
      DateTime(2025, 11, 2, 10),
      DateTime(2026, 9, 14, 17, 30),
      DateTime(2026, 11, 20, 8),
      DateTime(2026, 11, 26, 19, 45),
      DateTime(2026, 11, 28, 9, 12),
      DateTime(2026, 11, 30, 13),
      DateTime(2026, 12, 1, 18, 40),
    ];
    time = DateTime(2025, 6, 24, 15);
    await heardOnChannel(publicSlot, '$mast: Midsummer net at nine');
    for (var i = people.length - 1; i >= 0; i--) {
      time = days[people.length - 1 - i];
      await heardFrom(people[i], said[i], time: 1700001000 + i);
      await store.markRead(ConversationId.contact(people[i]));
    }
    await store.markRead(ConversationId.channel(publicSlot));
    time = DateTime(2026, 12, 2, 21, 3);
    await wrote(ConversationId.channel(trailSlot), '#vandring', 'Trail is clear up to the ridge', DeliveryState.repeated, outboxId: 901);
    time = DateTime(2026, 12, 3, 8, 15);
    await wrote(ConversationId.contact(hillContact), hill, 'Are you coming up today?', DeliveryState.notConfirmed, outboxId: 902);
    time = DateTime(2026, 12, 3, 10, 2);
    await wrote(ConversationId.contact(lakeContact), lake, 'On my way', DeliveryState.delivered, outboxId: 903);
    final long = person(220, longName);
    for (final (i, text) in ['First', 'Second', 'The long way round the lake is open again, but bring boots: the bridge by the mill is under water'].indexed) {
      time = DateTime(2026, 12, 3, 11, 53 + i);
      await heardFrom(long, text, time: 1700002000 + i);
    }
    time = noon;
  }
}
