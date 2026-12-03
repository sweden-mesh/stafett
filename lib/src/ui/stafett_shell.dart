import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../firstrun/start_connect.dart';
import '../link/chosen_link.dart';
import '../link/link.dart';
import 'screens/first_run_screen.dart';
import 'stafett_app.dart';
import 'widgets/rebuild_on.dart';

/// The app with its first run: [StafettApp] on a link that the owner chooses.
///
/// - With no radio chosen, "Pair a radio" and the status line open the first run.
/// - With one chosen, its link is opened at the start and tried again while the radio is away.
/// - While the link is off, a tap on the status line opens the first run, so that another radio
///   can be chosen or the fault be dealt with. ("My radio" takes that tap over when it exists.)
class StafettShell extends StatefulWidget {
  const StafettShell({
    super.key,
    required this.app,
    required this.link,
    required this.firstRun,
    this.now = DateTime.now,
    this.useInheritedMediaQuery = false,
  });

  final AppState app;
  final ChosenLink link;
  final FirstRun firstRun;
  final DateTime Function() now;
  final bool useInheritedMediaQuery;

  @override
  State<StafettShell> createState() => _StafettShellState();
}

class _StafettShellState extends State<StafettShell> {
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  late final StartConnect _starter = StartConnect(widget.app, timer: widget.firstRun.radios.timer);
  bool _pairing = false;

  @override
  void initState() {
    super.initState();
    if (widget.link.hasRadio) _starter.start();
  }

  @override
  void dispose() {
    _starter.stop();
    super.dispose();
  }

  Future<void> _pair() async {
    if (_pairing) return;
    _pairing = true;
    _starter.stop();
    await _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => FirstRunScreen(app: widget.app, link: widget.link, firstRun: widget.firstRun),
      ),
    );
    _pairing = false;
    if (!mounted) return;
    setState(() {});
    if (widget.link.hasRadio && widget.link.state == LinkState.off) _starter.start();
  }

  void _pairWhileOff() {
    if (widget.link.state == LinkState.off) _pair();
  }

  @override
  Widget build(BuildContext context) {
    return RebuildOn(
      streams: [widget.link.states],
      builder: (context) => StafettApp(
        app: widget.app,
        hasRadio: widget.link.hasRadio,
        onPairRadio: _pair,
        onOpenRadio: _pairWhileOff,
        navigatorKey: _navigator,
        now: widget.now,
        useInheritedMediaQuery: widget.useInheritedMediaQuery,
      ),
    );
  }
}
