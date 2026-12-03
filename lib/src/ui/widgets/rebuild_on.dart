import 'dart:async';

import 'package:flutter/widgets.dart';

/// Builds again after every event of any of [streams].
class RebuildOn extends StatefulWidget {
  const RebuildOn({super.key, required this.streams, required this.builder});

  final List<Stream<Object?>> streams;
  final WidgetBuilder builder;

  @override
  State<RebuildOn> createState() => _RebuildOnState();
}

class _RebuildOnState extends State<RebuildOn> {
  late final List<StreamSubscription<Object?>> _subscriptions;

  @override
  void initState() {
    super.initState();
    _subscriptions = [
      for (final stream in widget.streams)
        stream.listen((_) {
          if (mounted) setState(() {});
        }),
    ];
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
