import 'package:flutter/material.dart';

import '../../radio/outbox.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/delivery_mark.dart';

/// "What the ticks mean", opened from the three dots: each mark a message of yours can show, drawn
/// as the chat draws it, with its words and what it means. One tick says the message got out: from
/// your radio in a chat with one person, by way of another radio in a group. Two ticks mean one
/// thing only, that the other person's radio has it. No mark means "read", and the page says so.
/// Nothing here has to be read before the first message; it is where the answer is when somebody
/// wonders.
class TicksScreen extends StatelessWidget {
  const TicksScreen({super.key});

  /// The marks in the order a message goes through them, the two problems last: the state, whether
  /// it is shown as a group draws it, and what it means.
  static final List<(DeliveryState, bool, String)> marks = [
    (DeliveryState.sending, false, strings.tickSending),
    (DeliveryState.sent, false, strings.tickSent),
    (DeliveryState.repeated, true, strings.tickPassedOn),
    (DeliveryState.heardNearby, true, strings.tickNearby),
    (DeliveryState.delivered, false, strings.tickDelivered),
    (DeliveryState.notConfirmed, false, strings.tickMaybe),
    (DeliveryState.failed, false, strings.tickFailed),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(strings.ticksTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.l, Space.l),
        children: [
          for (final (state, group, means) in marks)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.l),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The widest drawing is two ticks: every sentence starts at the same place.
                  SizedBox(
                    width: MediaQuery.textScalerOf(context).scale(Space.xl + Space.s),
                    child: Padding(
                      // In the middle of the first line of the words.
                      padding: const EdgeInsets.only(top: 5),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ExcludeSemantics(
                          child: DeliveryMark(key: Key('tick-${state.name}'), state: state, group: group, showWords: false),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(deliveryWords(state, group: group), style: StafettType.bodyBold.copyWith(color: colors.ink)),
                        Text(means, style: StafettType.body.copyWith(color: colors.ink)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          // What no mark says, at the size of the rest: it is the thing people get wrong.
          Text(strings.ticksNotRead, key: const Key('ticks-not-read'), style: StafettType.body.copyWith(color: colors.ink)),
          const SizedBox(height: Space.m),
          Text(strings.ticksHow, style: StafettType.meta.copyWith(color: colors.inkMuted)),
        ],
      ),
    );
  }
}
