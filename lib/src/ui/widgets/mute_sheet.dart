import 'package:flutter/material.dart';

import '../../store/chat_store.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import 'sheet.dart';

/// The hours a mute can last, before the mute with no end (NEWCOMER-APP-52).
const List<int> muteHours = [1, 4, 8, 24];

/// "Mute": one question, for how long, and its answers, each a row a thumb high: for 1, 4, 8 or 24
/// hours, or until the person unmutes it; then "Cancel". An answer mutes the conversation in
/// [store] from [now] at once. Nothing is said to the radio.
Future<void> askMute(BuildContext context, {required ChatStore store, required ConversationId id, required DateTime Function() now}) {
  final colors = StafettColors.of(context);
  Widget answer(BuildContext sheet, String words, Key key, int? hours) => TextButton(
    key: key,
    style: TextButton.styleFrom(alignment: Alignment.centerLeft, minimumSize: const Size.fromHeight(Shape.touch)),
    onPressed: () {
      Navigator.of(sheet).pop();
      store.setMuted(id, muted: true, until: hours == null ? null : now().add(Duration(hours: hours)));
    },
    child: Text(words),
  );
  return showSheet<void>(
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
            child: Text(strings.muteHow, style: StafettType.bodyBold.copyWith(color: colors.ink)),
          ),
          const SizedBox(height: Space.s),
          for (final hours in muteHours) answer(sheet, strings.muteForHours(hours), Key('mute-$hours'), hours),
          answer(sheet, strings.muteForever, const Key('mute-forever'), null),
          const SizedBox(height: Space.xs),
          TextButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(strings.cancel)),
        ],
      ),
    ),
    tall: true,
  );
}

/// What a conversation's notifications are now, in a sentence: on, muted until a time today or
/// tomorrow, or muted until it is unmuted.
String muteWords(Conversation? conversation, DateTime now, {required bool use24Hour}) {
  if (conversation == null || !conversation.muted) return strings.notMuted;
  final until = conversation.mutedUntil?.toLocal();
  if (until == null) return strings.mutedForever;
  final at = now.toLocal();
  final time = strings.clock(until, use24Hour: use24Hour);
  return until.year == at.year && until.month == at.month && until.day == at.day
      ? strings.mutedUntil(time)
      : strings.mutedUntilTomorrow(time);
}
