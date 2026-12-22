import 'package:flutter/material.dart';

import '../theme/stafett_theme.dart';

/// One row of a list in Settings (NEWCOMER-APP-60): its name in bold, one line under it, and an
/// arrow at the right when a tap opens something. A hairline under it, as between chat rows. This
/// is an app, not a web page: what opens a page is a row, never underlined words.
class SettingsRow extends StatelessWidget {
  const SettingsRow({super.key, required this.title, this.what, this.whatKey, this.onTap});

  final String title;

  /// The line under the name; null for none.
  final String? what;
  final Key? whatKey;

  /// Opens what the row names. Null for a row that only says something: no arrow, no tap.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final what = this.what;
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: Shape.touch),
          padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s + Space.xs),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: colors.divider, width: Shape.hairline)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: StafettType.bodyBold.copyWith(color: colors.ink)),
                    if (what != null) Text(what, key: whatKey, style: StafettType.meta.copyWith(color: colors.inkMuted)),
                  ],
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: Space.s),
                ExcludeSemantics(child: Icon(Icons.chevron_right, color: colors.inkMuted)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
