import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite/sqflite.dart';

import '../src/link/ble_link.dart';
import '../src/link/ble_radio.dart';
import '../src/link/link.dart';
import '../src/link/universal_ble_radio.dart';
import 'gps_bridge.dart';
import 'phone.dart';
import 'server.dart';
import 'shelf.dart';

/// A test app of its own, for measuring how good a radio's GPS is. It is built from this file and
/// not from `lib/main.dart`, so that nothing of it is in Stafett:
///
///     flutter build apk --release -t lib/bridge/main.dart -Pstafett.bridge=true --dart-define-from-file=FILE
///
/// FILE holds GPS_ADDRESS, GPS_KEY and GPS_DEVICE. The app holds the key, so it is never published.
const String _address = String.fromEnvironment('GPS_ADDRESS');
const String _key = String.fromEnvironment('GPS_KEY');
const String _device = String.fromEnvironment('GPS_DEVICE');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final shelf = await Shelf.open(databaseFactory, '${await getDatabasesPath()}/bridge.db');
  runApp(MaterialApp(title: 'GPS bridge', home: BridgeScreen(shelf: shelf, radio: UniversalBleRadio())));
}

class BridgeScreen extends StatefulWidget {
  const BridgeScreen({super.key, required this.shelf, required this.radio});

  final Shelf shelf;
  final BleRadio radio;

  @override
  State<BridgeScreen> createState() => _BridgeScreenState();
}

class _BridgeScreenState extends State<BridgeScreen> {
  final Map<String, FoundRadio> _found = {};
  StreamSubscription<FoundRadio>? _finds;
  GpsBridge? _bridge;
  String _words = '';

  @override
  void initState() {
    super.initState();
    unawaited(_begin());
  }

  @override
  void dispose() {
    unawaited(_finds?.cancel());
    unawaited(_bridge?.stop());
    super.dispose();
  }

  Future<void> _begin() async {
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
    final kept = await widget.shelf.setting('radio');
    if (kept != null) return _start(kept);
    await _search();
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

  Future<void> _start(String radio) async {
    try {
      final server = GpsServer(_address, _key, _device);
      final bridge = GpsBridge(
        link: BleLink(radio, radio: widget.radio),
        shelf: widget.shelf,
        server: server,
        phone: const AndroidPhone(),
      );
      await widget.shelf.set('radio', radio);
      setState(() => _bridge = bridge);
      await bridge.start();
    } on ArgumentError catch (error) {
      setState(() => _words = '${error.message}');
    }
  }

  Future<void> _other() async {
    await _bridge?.stop();
    if (!mounted) return;
    setState(() => _bridge = null);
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
              ListTile(title: Text(radio.name), subtitle: Text('${radio.signal} dBm'), onTap: () => _start(radio.id)),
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
      Text('Radio: ${bridge.linkState.name}${bridge.fault == null ? '' : ', ${bridge.fault!.name}'}'),
      Text('Radio has a position: ${switch (bridge.hasPosition) { null => 'not asked yet', true => 'yes', false => 'no' }}'),
      Text('Phone has a position: ${bridge.phoneHasPosition ? 'yes' : 'no'}'),
      Text('A reading every ${bridge.interval} s, ${bridge.taken} taken since the start'),
      Text('Waiting to be sent: ${bridge.waiting}${bridge.refused == 0 ? '' : ', refused by the server: ${bridge.refused}'}'),
      Text('Server: ${switch (bridge.server.status) { 0 => 'no answer', 200 => 'ok', final status => 'status $status' }}'),
      TextButton(onPressed: bridge.connect, child: const Text('Connect again')),
      TextButton(onPressed: _other, child: const Text('Another radio')),
    ],
  );
}
