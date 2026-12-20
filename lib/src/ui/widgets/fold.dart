import 'package:flutter/material.dart';

import '../strings.dart';
import '../theme/stafett_theme.dart';

/// The row that opens and closes "Advanced", with one line that says nobody needs it to chat.
/// Nothing moves: the part under it is there or it is not. Settings has one, and so has "How this
/// message travelled", for the radios' codes and positions.
class Fold extends StatelessWidget {
  const Fold({super.key, required this.open, required this.onTap, this.tapKey = const Key('advanced'), this.inset = Space.m, this.what});

  final bool open;
  final VoidCallback onTap;

  /// The room at the left and the right: none inside a sheet, which has its own.
  final double inset;

  /// The line under "Advanced", when it is not that nobody needs it to chat.
  final String? what;

  /// The key of the place to tap, for the tests.
  final Key tapKey;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        key: tapKey,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: Shape.row),
          padding: EdgeInsets.symmetric(horizontal: inset, vertical: Space.s),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(strings.advanced, style: StafettType.body.copyWith(color: colors.ink)),
                    Text(what ?? strings.advancedWhat, style: StafettType.meta.copyWith(color: colors.inkMuted)),
                  ],
                ),
              ),
              const SizedBox(width: Space.m),
              Text(
                open ? strings.hide : strings.show,
                style: StafettType.meta.copyWith(color: colors.ink, decoration: TextDecoration.underline),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
