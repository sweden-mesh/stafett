import 'dart:convert';
import 'dart:typed_data';

import 'package:stafett/connector/meshcore_protocol.dart' show floodScopeKeyForRegion;
import 'package:stafett/src/radio/battery.dart';
import 'package:stafett/src/app/app_state.dart';
import 'package:stafett/src/background/app_lifecycle.dart';
import 'package:stafett/src/firstrun/kept_radio.dart';
import 'package:stafett/src/firstrun/own_radios.dart';
import 'package:stafett/src/firstrun/phone_permissions.dart';
import 'package:stafett/src/firstrun/radios.dart';
import 'package:stafett/src/firstrun/setup_advert.dart';
import 'package:stafett/src/link/chosen_link.dart';
import 'package:stafett/src/link/link.dart';
import 'package:stafett/src/link/scripted_link.dart';
import 'package:stafett/src/store/memory_chat_store.dart';
import 'package:stafett/src/ui/screens/first_run_screen.dart';

import '../app/app_state_test.dart' show Radio;
import '../link/fake_ble_radio.dart' hide FakeTimer, FakeTimers;
import '../radio/support.dart';

const cmdSelfAdvert = 7;
const cmdSetRadio = 11;
const cmdSetTxPower = 12;
const cmdSetScope = 63;
const cmdGetScope = 64;

/// The phone's permissions with nothing behind them: the test says what Android answers.
class FakePermissions implements PhonePermissions {
  bool bluetooth = true;
  bool notifications = true;

  /// Android 11 or older: the search needs the location permission.
  bool oldAndroid = false;

  /// The phone's location switch. Only looked at on an old Android.
  bool locationOn = true;

  /// What Android answers the next time it is asked. A grant is remembered, as on a phone.
  Permit bluetoothAnswer = Permit.granted;
  Permit notificationAnswer = Permit.granted;

  /// Every call that shows something to the person, oldest first.
  final List<String> calls = [];

  @override
  Future<bool> scanNeedsLocation() async => oldAndroid;

  @override
  Future<bool> locationIsOn() async => !oldAndroid || locationOn;

  @override
  Future<bool> hasBluetooth() async => bluetooth;

  @override
  Future<Permit> askBluetooth() async {
    calls.add('askBluetooth');
    if (bluetoothAnswer == Permit.granted) bluetooth = true;
    return bluetoothAnswer;
  }

  @override
  Future<bool> hasNotifications() async => notifications;

  @override
  Future<Permit> askNotifications() async {
    calls.add('askNotifications');
    if (notificationAnswer == Permit.granted) notifications = true;
    return notificationAnswer;
  }

  @override
  Future<void> openAppSettings() async => calls.add('openAppSettings');

  @override
  Future<void> openBluetoothSettings() async => calls.add('openBluetoothSettings');

  @override
  Future<void> openLocationSettings() async => calls.add('openLocationSettings');
}

/// A radio as the first run meets it: a name, radio settings, and answers to what setup sends.
/// Everything else is answered as [Radio] does.
class SetupRadio {
  String name = 'Ida Lund';
  List<int> key = publicKey;
  int frequencyKhz = 869618;
  int bandwidthHz = 62500;
  int spreadingFactor = 8;
  int codingRate = 8;

  /// dBm, and where the radio says it stands (0, 0 for nowhere), in millionths of a degree.
  int txPower = -2;
  int latitude = 0;
  int longitude = 0;

  /// The radio says OK to a new power and keeps the old one.
  bool ignoreTx = false;
  bool refuseTx = false;

  /// Repeats as a client: said in device info, and set by the radio-settings command's last byte,
  /// off when that byte is left out (MyMesh.cpp).
  bool clientRepeat = true;

  /// The firmware's version code in device info; the radio refuses "get scope" when set.
  int versionCode = 14;
  bool refuseGetScope = false;

  /// The question about the scope gets no answer.
  bool silentGetScope = false;

  /// The scope the radio holds; null for none.
  String? scope;

  /// The firmware learns its scope by itself when it is told `<auto>` (auto-scope). Without it the
  /// word is taken for a region's name, as stock firmware does.
  bool learns = false;

  /// The learning is on.
  bool learning = false;
  bool refuseName = false;
  bool refuseSettings = false;
  bool refuseScope = false;
  bool refuseAdvert = false;

  /// It takes the advert command and says nothing.
  bool advertUnanswered = false;

  /// The board's name in device info.
  String model = 'Heltec V3';

  /// What it says to the battery question, in millivolts. Null: it refuses the question.
  int? battery = 3920;

  /// It hears the battery question and has not answered yet.
  bool batteryWaits = false;

  final Radio rest = Radio()
    ..contacts = []
    ..slots = {};

  /// The name the firmware gives a radio with [key].
  String get factoryName => key.take(4).map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

  List<int> get selfInfo => [
    5, 1, txPower & 0xFF, 22, ...key,
    ...i32(latitude), ...i32(longitude),
    3, 1, 0x25, 1,
    ...u32(frequencyKhz), ...u32(bandwidthHz), spreadingFactor, codingRate,
    ...utf8.encode(name),
  ];

  static const refused = [1, 6];

  Iterable<List<int>> answer(Uint8List f) {
    if (rest.silent) return const [];
    switch (f[0]) {
      case cmdAppStart:
        return [selfInfo];
      case cmdDeviceQuery:
        return [
          rest.answer(f).single.toList()
            ..[1] = versionCode
            ..[80] = clientRepeat ? 1 : 0
            ..setRange(20, 60, padded(model, 40)),
        ];
      case cmdSetName:
        if (refuseName) return [refused];
        name = utf8.decode(f.sublist(1));
        return [ok];
      case cmdSetRadio:
        if (refuseSettings) return [refused];
        final data = ByteData.sublistView(f);
        frequencyKhz = data.getUint32(1, Endian.little);
        bandwidthHz = data.getUint32(5, Endian.little);
        spreadingFactor = f[9];
        codingRate = f[10];
        clientRepeat = f.length > 11 && f[11] != 0;
        return [ok];
      case cmdSetTxPower:
        if (refuseTx) return [refused];
        if (!ignoreTx) txPower = f[1].toSigned(8);
        return [ok];
      case cmdGetScope:
        if (silentGetScope) return const [];
        if (refuseGetScope) return [refused];
        final held = scope;
        if (learning) {
          return [
            [28, ...padded(held ?? '<auto>', 31), ...(held == null ? List.filled(16, 0) : floodScopeKeyForRegion(held)), 1],
          ];
        }
        return [
          held == null ? [28] : [28, ...padded(held, 31), ...floodScopeKeyForRegion(held), if (learns) 0],
        ];
      case cmdSetScope:
        if (refuseScope) return [refused];
        final name = f.length == 1 ? null : utf8.decode(f.sublist(1, f.indexOf(0, 1)));
        if (learns && name == '<auto>') {
          learning = true;
        } else {
          learning = false;
          scope = name;
        }
        return [ok];
      case cmdGetBattery:
        if (batteryWaits) return const [];
        final now = battery;
        return [now == null ? refused : [respBattery, now & 0xFF, now >> 8, ...u32(120), ...u32(1400)]];
      case cmdSelfAdvert:
        if (advertUnanswered) return const [];
        return [refuseAdvert ? refused : ok];
      default:
        return rest.answer(f);
    }
  }
}

/// A Bluetooth radio whose writes are answered by [radio].
class AnsweringDevice extends FakeBleDevice {
  AnsweringDevice(super.calls, this.radio);

  final SetupRadio radio;

  /// Every frame the app wrote, oldest first.
  final List<Uint8List> frames = [];

  @override
  Future<void> write(Uint8List bytes, {Duration? timeout}) async {
    await super.write(bytes, timeout: timeout);
    frames.add(bytes);
    for (final answer in radio.answer(bytes)) {
      notify(answer);
    }
  }
}

const boxId = 'C4:5B:BE:00:1A:2B';
const boxName = 'MeshCore-1A2B';
const otherId = 'C4:5B:BE:00:77:AF';
const otherName = 'MeshCore-3C4D';
const usbPort = '/dev/bus/usb/001/004 - Heltec V3 - 303A:1001';

/// The app on a link nobody chose yet, a phone with fake Bluetooth and permissions, and one radio
/// that answers on Bluetooth ([boxId]) and on the cable.
class Rig {
  Rig._(this.store, this.timers);

  final MemoryChatStore store;
  final FakeTimers timers;
  final ChosenLink link = ChosenLink();
  final FakeBleRadio ble = FakeBleRadio();
  final FakePermissions permissions = FakePermissions();
  final SetupRadio radio = SetupRadio();
  final List<ScriptedLink> usbLinks = [];
  List<String> usbPorts = [];

  /// When set, the cable's link cannot be opened.
  bool usbBroken = false;
  late final AnsweringDevice box = AnsweringDevice(ble.calls, radio);
  late final Radios radios = Radios(
    bluetooth: ble,
    usbPorts: () async => usbPorts,
    usbLink: (port) {
      final link = ScriptedLink()..onSend = radio.answer;
      if (usbBroken) link.refuseOpen = LinkFault.other;
      usbLinks.add(link);
      return link;
    },
    timer: timers.call,
  );
  late final AppState app;
  late final OwnRadios own;
  late final FirstRun firstRun;

  /// [advert] turns the setup advert on. Nothing here reaches a radio: every link is a fake.
  static Future<Rig> open({
    String? country = 'SE',
    bool advert = false,
    KeptRadio? kept,
    bool heldByYou = false,
    AppLifecycle lifecycle = const AlwaysInFront(),
    void Function(SetupRadio radio)? setUp,
    MemoryChatStore? store,
  }) async {
    final timers = FakeTimers();
    final rig = Rig._(store ?? MemoryChatStore(now: () => phoneTime.add(timers.time)), timers);
    setUp?.call(rig.radio);
    rig.ble.devices[boxId] = rig.box;
    if (kept != null) {
      await rig.store.saveKeptRadio(kept);
      await rig.link.choose(rig.radios.linkFor(kept));
    }
    if (heldByYou) await rig.store.putSetting(AppState.heldKey, 'on');
    rig.app = await AppState.open(
      rig.link,
      rig.store,
      now: () => phoneTime.add(timers.time),
      newTimer: timers.call,
      elapsed: () => timers.time,
      countryCode: country,
      lifecycle: lifecycle,
    );
    rig.own = await OwnRadios.open(rig.app, rig.link, linkFor: rig.radios.linkFor);
    rig.firstRun = FirstRun(
      radios: rig.radios,
      permissions: rig.permissions,
      countryCode: country,
      advert: SetupAdvert(enabled: advert),
    );
    return rig;
  }

  /// Every frame the app sent to the radio, over Bluetooth and over the cable, oldest first on each.
  List<Uint8List> get sent => [...box.frames, for (final link in usbLinks) ...link.sent];

  int count(int command) => sent.where((f) => f[0] == command).length;
}
