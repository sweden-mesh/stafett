import 'package:flutter/material.dart';

import '../../app/app_update.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import 'rebuild_on.dart';

/// What is said of a newer beta: that it is there, or how far its update has come.
String updateWords(UpdateOffer offer, UpdateState state) => switch (state) {
  UpdateState.idle => strings.updateAvailable(offer.version),
  UpdateState.downloading => strings.updateFetching(offer.version),
  UpdateState.damaged => strings.updateDamaged,
  UpdateState.failed => strings.updateFailed,
  UpdateState.allow => strings.updateAllow,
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
                OutlinedButton(key: const Key('update-now'), onPressed: updates.update, child: Text(strings.updateNow)),
            ],
          ),
        );
      },
    );
  }
}
