import 'package:flutter/material.dart';

import '../../app/app_update.dart';
import '../../app/play_update.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import 'rebuild_on.dart';

/// What is said of a newer beta: that it is there, or how far its update has come.
String updateWords(UpdateOffer offer, UpdateState state) => switch (state) {
  UpdateState.idle => _available(offer),
  UpdateState.downloading => switch (offer.name) {
    final name? => strings.updateFetching(name),
    null => strings.updateFetchingPlay,
  },
  UpdateState.damaged => strings.updateDamaged,
  UpdateState.failed => strings.updateFailed,
  UpdateState.allow => strings.updateAllow,
  UpdateState.restart => strings.updateReady,
};

/// Where updates come from, for "About Stafett". Null when nothing looks for them.
String? updatesFrom(Updates? updates) => switch (updates?.check) {
  null => null,
  PlayUpdate() => strings.aboutUpdatesFromPlay,
  _ => strings.aboutUpdatesFrom,
};

/// Google Play does not say which version it has.
String _available(UpdateOffer offer) => switch (offer.name) {
  final name? => strings.updateAvailable(name),
  null => strings.updateAvailablePlay,
};

/// While the update runs: a bar in the place of "Update" (NEWCOMER-APP-37), filled as the APK comes,
/// and moving without a fill while its size is unknown, while it is checked and while Android takes it.
class UpdateProgressBar extends StatelessWidget {
  const UpdateProgressBar({super.key, required this.progress});

  final double? progress;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final value = progress;
    return Semantics(
      label: strings.updateProgress,
      value: value == null ? null : '${(value * 100).round()} %',
      child: ExcludeSemantics(
        child: SizedBox(
          height: Shape.pill,
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Space.xs),
              child: LinearProgressIndicator(
                key: const Key('update-progress'),
                value: value,
                minHeight: Space.xs * 2,
                color: colors.accent,
                backgroundColor: colors.surface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A newer beta in Settings, under the version line (backlog NEWCOMER-APP-22): what is said of it
/// and "Update", which gives its place to a bar while the update runs. Nothing at all while there is
/// no offer.
class UpdateOfferView extends StatelessWidget {
  const UpdateOfferView({super.key, required this.updates});

  final Updates updates;

  @override
  Widget build(BuildContext context) {
    return RebuildOn(
      streams: [updates.changes],
      builder: (context) {
        final offer = updates.offer;
        if (offer == null) return const SizedBox.shrink();
        final colors = StafettColors.of(context);
        final fetching = updates.state == UpdateState.downloading;
        return Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(updateWords(offer, updates.state), key: const Key('update-words'), style: StafettType.body.copyWith(color: colors.ink)),
              const SizedBox(height: Space.s),
              if (fetching)
                UpdateProgressBar(progress: updates.progress)
              else
                OutlinedButton(key: const Key('update-now'), onPressed: updates.update, child: Text(updates.state == UpdateState.restart ? strings.updateRestart : strings.updateNow)),
            ],
          ),
        );
      },
    );
  }
}

/// A newer beta, in a toast just above the list's tabs (backlog NEWCOMER-APP-50), in the place of
/// the band the list had for it. Swiped away in
/// any of the four directions, it stays away for that version, and comes back for a newer one. A tap
/// puts it away too, and opens Settings at the update ([onOpen]). Nothing while there is no
/// [Updates.toast].
class UpdateToast extends StatefulWidget {
  const UpdateToast({super.key, required this.updates, required this.onOpen});

  final Updates updates;
  final VoidCallback onOpen;

  @override
  State<UpdateToast> createState() => _UpdateToastState();
}

class _UpdateToastState extends State<UpdateToast> {
  /// The version swiped away here, so that the toast leaves the tree in the frame it is dismissed.
  String? _gone;

  void _putAway() {
    setState(() => _gone = widget.updates.toast?.version);
    widget.updates.putToastAway();
  }

  @override
  Widget build(BuildContext context) {
    return RebuildOn(
      streams: [widget.updates.changes],
      builder: (context) {
        final offer = widget.updates.toast;
        if (offer == null || offer.version == _gone) return const SizedBox.shrink();
        final colors = StafettColors.of(context);
        final card = Semantics(
          button: true,
          onDismiss: _putAway,
          child: Material(
            color: colors.surface,
            elevation: 3,
            // The edge shows it on a dark screen, where the shadow does not.
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Shape.bubble),
              side: BorderSide(color: colors.rule, width: Shape.hairline),
            ),
            child: InkWell(
              key: const Key('update-toast'),
              borderRadius: BorderRadius.circular(Shape.bubble),
              onTap: () {
                _putAway();
                widget.onOpen();
              },
              child: Padding(
                padding: const EdgeInsets.all(Space.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_available(offer), style: StafettType.body.copyWith(color: colors.ink)),
                    const SizedBox(height: Space.xs),
                    Text(strings.updateToastHint, style: StafettType.meta.copyWith(color: colors.inkMuted)),
                  ],
                ),
              ),
            ),
          ),
        );
        // Two of them, one for each axis: a Dismissible takes one.
        return Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
          child: Dismissible(
            key: ValueKey('update-toast-across-${offer.version}'),
            direction: DismissDirection.horizontal,
            resizeDuration: null,
            onDismissed: (_) => _putAway(),
            child: Dismissible(
              key: ValueKey('update-toast-up-down-${offer.version}'),
              direction: DismissDirection.vertical,
              resizeDuration: null,
              onDismissed: (_) => _putAway(),
              child: card,
            ),
          ),
        );
      },
    );
  }
}
