import 'dart:convert';
import 'dart:typed_data';

import '../connector/meshcore_protocol.dart' show cmdAppStart, cmdDeviceQuery, cmdSetDeviceTime;
import '../src/link/link.dart';
import '../src/radio/lou_radio.dart' show cmdRunConsole;
import 'command_list.dart';

/// Whether the radio may have been given a frame. One that was on its way when the link went counts:
/// nobody knows whether it came.
class Write {
  Write(this.given);
  bool given;
}

/// The only way from the bridge to the radio. It lets through the three frames that begin a
/// session, and a console line that is on the list. Every other frame of the companion protocol
/// is stopped here, whoever above asked for it: none of what is let through transmits.
class GuardedLink implements Link {
  GuardedLink(this._link);

  final Link _link;

  /// The newest frame that was let through.
  Write? last;

  static bool allowed(Uint8List frame) {
    if (frame.isEmpty) return false;
    if (frame[0] != cmdRunConsole) return const {cmdDeviceQuery, cmdAppStart, cmdSetDeviceTime}.contains(frame[0]);
    try {
      return commandAllowed(ascii.decode(frame.sublist(1)));
    } on FormatException {
      return false;
    }
  }

  @override
  Future<void> send(Uint8List frame) async {
    if (!allowed(frame)) throw const LinkException(LinkFault.other, 'not on the list of what the bridge may send');
    final write = last = Write(state == LinkState.connected);
    try {
      await _link.send(frame);
    } on LinkException {
      if (state == LinkState.connected) write.given = false; // the phone refused it
      rethrow;
    }
  }

  @override
  LinkState get state => _link.state;

  @override
  Stream<LinkState> get states => _link.states;

  @override
  LinkFault? get fault => _link.fault;

  @override
  bool get reconnectsItself => _link.reconnectsItself;

  @override
  Stream<Uint8List> get frames => _link.frames;

  @override
  Future<void> open() => _link.open();

  @override
  Future<void> close() => _link.close();
}
