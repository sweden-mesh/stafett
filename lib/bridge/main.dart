import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite/sqflite.dart';

import '../src/link/ble_link.dart';
import '../src/link/ble_radio.dart';
import '../src/link/link.dart';
import '../src/link/universal_ble_radio.dart';
import 'gps_bridge.dart';
import 'phone.dart';
import 'radios.dart';
import 'sender.dart';
import 'server.dart';
import 'shelf.dart';

/// A test app of its own, for measuring how good a radio's GPS is. It is built from this file and
/// not from `lib/main.dart`, so that nothing of it is in Stafett:
///
///     flutter build apk --release -t lib/bridge/main.dart -Pstafett.bridge=true --dart-define-from-file=FILE
///
/// FILE holds GPS_ADDRESS, GPS_KEY and GPS_RADIOS (radios.dart). The app holds the key, so it is never published.
const String _address = String.fromEnvironment('GPS_ADDRESS');
const String _key = String.fromEnvironment('GPS_KEY');
const String _radios = String.fromEnvironment('GPS_RADIOS');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final folder = await getDatabasesPath();
  Widget home;
  try {
    final radios = Radios.parse(_radios);
    home = BridgeScreen(
      radios: radios,
      // Which radio was chosen. The readings, the interval and the last command are each radio's own.
      choice: await Shelf.open(databaseFactory, '$folder/choice.db'),
      senders: {
        for (final device in radios.devices)
          device: Sender(await Shelf.open(databaseFactory, '$folder/radio-$device.db'), GpsServer(_address, _key, device)),
      },
      radio: UniversalBleRadio(),
    );
  } on ArgumentError catch (error) {
    home = Scaffold(body: Center(child: Text('${error.message}')));
  }
  runApp(MaterialApp(title: 'GPS bridge', home: home));
}

class BridgeScreen extends StatefulWidget {
  const BridgeScreen({
    super.key,
    required this.radios,
    required this.choice,
    required this.senders,
    required this.radio,
    this.phone = const AndroidPhone(),
  });

  final Radios radios;
  final Shelf choice;
  final Map<String, Sender> senders;
  final Phone phone;
  final BleRadio radio;

  @override
  State<BridgeScreen> createState() => _BridgeScreenState();
}

class _BridgeScreenState extends State<BridgeScreen> {
  final Map<String, FoundRadio> _found = {};
  StreamSubscription<FoundRadio>? _finds;
  late final Others _others = Others(widget.senders);
  late final Timer _emptying;
  GpsBridge? _bridge;
  bool _leaving = false;
  String _shown = '';
  String _words = '';

  @override
  void initState() {
    super.initState();
    _emptying = Timer.periodic(GpsBridge.afterFailure, (_) async {
      await _others.send();
      if (mounted) setState(() {});
    });
    unawaited(_begin());
  }

  @override
  void dispose() {
    _emptying.cancel();
    unawaited(_finds?.cancel());
    unawaited(_bridge?.stop());
    super.dispose();
  }

  Future<void> _begin() async {
    await _others.tryAgain();
    final answers = await [
      Permission.locationWhenInUse,
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.notification,
    ].request();
    if (!mounted) return;
    if (!answers[Permission.locationWhenInUse]!.isGranted || !answers[Permission.bluetoothConnect]!.isGranted) {
      return setState(() => _words = 'The app needs the exact location and Bluetooth. Allow both in the phone\'s settings.');
    }
    if (await widget.choice.setting('chosen') case final chosen?) {
      final [id, shown] = (jsonDecode(chosen) as List).cast<String>();
      if (!mounted) return;
      if (widget.radios.deviceOf(shown) != null) return _start(id, shown);
    }
    if (mounted) await _search();
  }

  Future<void> _search() async {
    final scanner = BleScanner(widget.radio);
    _finds ??= scanner.found.listen((radio) => setState(() => _found[radio.id] = radio));
    try {
      await scanner.start();
    } on LinkException catch (error) {
      if (mounted) setState(() => _words = error.detail);
    }
  }

  Future<void> _start(String id, String shown) async {
    if (_bridge != null) return;
    final device = widget.radios.deviceOf(shown)!;
    final bridge = GpsBridge(link: BleLink(id, radio: widget.radio), sender: widget.senders[device]!, phone: widget.phone);
    _others.measured = device;
    // At once, so that the list is gone before a second tap.
    setState(() {
      _bridge = bridge;
      _shown = shown;
    });
    // As one setting: an address kept with another radio's name would store its readings as the other's.
    await tried(() => widget.choice.set('chosen', jsonEncode([id, shown])));
    await bridge.start();
  }

  Future<void> _other() async {
    // Bluetooth can take seconds to let go, and the next radio must not begin before that: the end of this
    // one turns the phone's GPS off.
    setState(() => _leaving = true);
    await tried(() async => _bridge?.stop());
    _others.measured = null;
    if (!mounted) return;
    setState(() {
      _bridge = null;
      _leaving = false;
    });
    await _search();
  }

  @override
  Widget build(BuildContext context) {
    final bridge = _bridge;
    return Scaffold(
      appBar: AppBar(title: const Text('GPS bridge')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_words.isNotEmpty) Text(_words),
          if (bridge == null) ...[
            const Text('Choose the radio to measure.'),
            for (final radio in _found.values)
              ListTile(
                enabled: widget.radios.deviceOf(radio.name) != null,
                title: Text(radio.name),
                subtitle: Text(widget.radios.deviceOf(radio.name) == null ? 'Not one of ours to measure' : '${radio.signal} dBm'),
                onTap: () => _start(radio.id, radio.name),
              ),
            TextButton(onPressed: _search, child: const Text('Search again')),
          ] else
            ListenableBuilder(listenable: bridge, builder: (context, _) => _state(bridge)),
        ],
      ),
    );
  }

  Widget _state(GpsBridge bridge) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(_shown, style: Theme.of(context).textTheme.titleLarge),
      Text('Radio: ${bridge.linkState.name}${bridge.fault == null ? '' : ', ${bridge.fault!.name}'}'),
      Text('Radio has a position: ${switch (bridge.hasPosition) { null => 'not asked yet', true => 'yes', false => 'no' }}'),
      Text('Phone has a position: ${bridge.phoneHasPosition ? 'yes' : 'no'}'),
      Text('A reading every ${bridge.interval} s, ${bridge.taken} taken since the start'),
      Text('Waiting to be sent: ${bridge.waiting}${bridge.refused == 0 ? '' : ', refused by the server: ${bridge.refused}'}'),
      if (_others.waiting + _others.refused > 0)
        Text('Waiting from the other radio: ${_others.waiting}${_others.refused == 0 ? '' : ', refused by the server: ${_others.refused}'}'),
      Text('Server: ${switch (bridge.server.status) { 0 => 'no answer', 200 => 'ok', final status => 'status $status' }}'),
      TextButton(onPressed: bridge.connect, child: const Text('Connect again')),
      TextButton(onPressed: _leaving ? null : _other, child: const Text('Another radio')),
    ],
  );
}
