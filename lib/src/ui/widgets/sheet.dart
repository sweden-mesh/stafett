import 'package:flutter/material.dart';

import '../strings.dart';
import '../theme/stafett_theme.dart';

/// The app's one sheet: flat, with a bubble's corner at the top, over the dimmed screen. A [tall]
/// one may grow to the top bar's edge instead of stopping a little over half way; what does not fit
/// scrolls inside it.
Future<T?> showSheet<T>(BuildContext context, WidgetBuilder builder, {bool tall = false}) {
  final colors = StafettColors.of(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: tall,
    useSafeArea: tall,
    // By night the paper is as dark as the dimmed screen, so the sheet takes the tone of a field.
    backgroundColor: Theme.of(context).brightness == Brightness.dark ? colors.surface : colors.paper,
    // The screen behind it is dimmed, as under the sheet of any chat app: it says that the sheet is
    // on top and that a tap outside closes it. It is there at once; nothing slides.
    barrierColor: colors.scrim,
    sheetAnimationStyle: AnimationStyle.noAnimation,
    elevation: 0,
    showDragHandle: false,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Shape.bubble)),
    ),
    clipBehavior: Clip.antiAlias,
    constraints: const BoxConstraints(minWidth: double.infinity),
    builder: builder,
  );
}

/// "Delete chat": one question, one sentence on what goes and what stays, and the two answers. True
/// when the person said yes. Nothing is said to the radio here; for a group the caller has it leave
/// the radios (`AppState.forgetGroup`).
Future<bool> askDeleteChat(BuildContext context, {required bool group}) async {
  final colors = StafettColors.of(context);
  final yes = await showSheet<bool>(
    context,
    (sheet) => SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(Space.m, Space.l, Space.m, Space.m),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(strings.deleteChatAsk, style: StafettType.bodyBold.copyWith(color: colors.ink)),
          ),
          const SizedBox(height: Space.s),
          Text(
            group ? strings.deleteChatGroup : strings.deleteChatPerson,
            key: const Key('delete-what'),
            style: StafettType.body.copyWith(color: colors.ink),
          ),
          const SizedBox(height: Space.m),
          // An outline: yellow is for the thing to do next, and this is not one.
          OutlinedButton(
            key: const Key('delete-yes'),
            onPressed: () => Navigator.of(sheet).pop(true),
            child: Text(strings.deleteChat),
          ),
          const SizedBox(height: Space.xs),
          TextButton(onPressed: () => Navigator.of(sheet).pop(false), child: Text(strings.cancel)),
        ],
      ),
    ),
  );
  return yes == true;
}
