import 'package:flutter/material.dart';

import '../../radio/outbox.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';

/// "What the ticks mean", opened from the three dots: each mark a message of yours can show, drawn
/// as the chat draws it, with its words and what it means. Two ticks are one thing to learn, "it got
/// out": the page says what that is with one person and what it is in a group, and that no mark
/// means "read". Nothing here has to be read before the
/// first message; it is where the answer is when somebody wonders.
class TicksScreen extends StatelessWidget {
  const TicksScreen({super.key});

  /// The marks in the order a message goes through them, the two problems last.
  static const List<(DeliveryState, String)> marks = [
    (DeliveryState.sending, Strings.tickSending),
    (DeliveryState.sent, Strings.tickSent),
    (DeliveryState.delivered, Strings.tickDelivered),
    (DeliveryState.repeated, Strings.tickPassedOn),
    (DeliveryState.notConfirmed, Strings.tickMaybe),
    (DeliveryState.failed, Strings.tickFailed),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text(Strings.ticksTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, Space.l),
        children: [
          for (final (state, means) in marks)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.l),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The widest drawing is two ticks: every sentence starts at the same place.
                  SizedBox(
                    width: Space.xl + Space.s,
                    child: Padding(
                      // In the middle of the first line of the words.
                      padding: const EdgeInsets.only(top: 5),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ExcludeSemantics(
                          child: DeliveryMark(key: Key('tick-${state.name}'), state: state, showWords: false),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(deliveryWords(state), style: StafettType.bodyBold.copyWith(color: colors.ink)),
                        Text(means, style: StafettType.body.copyWith(color: colors.ink)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          // What no mark says, at the size of the rest: it is the thing people get wrong.
          Text(Strings.ticksNotRead, key: const Key('ticks-not-read'), style: StafettType.body.copyWith(color: colors.ink)),
          const SizedBox(height: Space.m),
          Text(Strings.ticksHow, style: StafettType.meta.copyWith(color: colors.inkMuted)),
        ],
      ),
    );
  }
}
