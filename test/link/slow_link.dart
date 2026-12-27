import 'dart:async';
import 'package:stafett/src/link/scripted_link.dart';

/// A link whose closing takes as long as the test says.
class SlowToClose extends ScriptedLink {
  final Completer<void> gone = Completer<void>();

  @override
  Future<void> close() async {
    await gone.future;
    await super.close();
  }
}
