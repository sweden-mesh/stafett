import 'package:flutter/material.dart';

import '../strings.dart';
import '../theme/stafett_theme.dart';

/// The mark beside a person's name when another person the radio knows has the same name now
/// (backlog NEWCOMER-APP-25): an exclamation mark in ink on a yellow disc, the night's bronze in the
/// dark, with the accent's edge around it. The mark and its disc are the accent pair, at least 7:1
/// in both sets (pinned in the theme's test), and the edge sets the disc off from the paper. Not
/// colour alone: a screen reader says what it means.
class NameClashMark extends StatelessWidget {
  const NameClashMark({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final size = MediaQuery.textScalerOf(context).scale(18);
    return Semantics(
      label: strings.nameClashMark,
      child: ExcludeSemantics(
        child: Container(
          key: const Key('name-clash'),
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: colors.accent,
            shape: BoxShape.circle,
            border: Border.all(color: colors.accentEdge, width: Shape.hairline),
          ),
          child: Icon(Icons.priority_high, size: size * 0.7, color: colors.onAccent),
        ),
      ),
    );
  }
}
