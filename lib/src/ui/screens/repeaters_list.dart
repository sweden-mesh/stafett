import 'package:flutter/material.dart';

import '../../radio/contact.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';
import '../widgets/label_row.dart';

/// What the Repeaters tab lists: every contact that is not a person's chat radio. Repeaters, room
/// servers and sensors all get the same card (NEWCOMER-APP-27, answer 5); a type this app does not
/// know is listed as a repeater would be.
bool isListedAsRepeater(Contact contact) => contact.type != ContactType.chat;

/// The Repeaters tab's rows: the contacts [isListedAsRepeater], with [typed] in their name when
/// something is typed, the one heard last first. Contacts heard at the same second keep the radio's
/// order.
List<Contact> repeatersNamed(List<Contact> contacts, String typed, DateTime now) {
  final wanted = typed.trim().toLowerCase();
  final rows = [
    for (final contact in contacts)
      if (isListedAsRepeater(contact) && (wanted.isEmpty || contact.name.toLowerCase().contains(wanted))) contact,
  ];
  final heard = {for (final contact in rows) contact: contact.lastHeard(now)?.millisecondsSinceEpoch ?? 0};
  // A stable sort: List.sort is not.
  final order = {for (var i = 0; i < rows.length; i++) rows[i]: i};
  rows.sort((a, b) {
    final byTime = heard[b]!.compareTo(heard[a]!);
    return byTime != 0 ? byTime : order[a]!.compareTo(order[b]!);
  });
  return rows;
}

/// The way to a repeater in a few words: heard directly, through how many radios, or not known.
String routeWords(Contact contact) {
  final hops = contact.hops;
  if (hops == null) return strings.routeUnknown;
  if (hops == 0) return strings.routeDirect;
  return strings.routeThrough(hops);
}

/// The picture of a repeater's row and card: a mast, a speech bubble for a room, a thermometer for a
/// sensor.
IconData repeaterIcon(ContactType type) => switch (type) {
  ContactType.room => Icons.chat,
  ContactType.sensor => Icons.thermostat,
  _ => Icons.cell_tower,
};

/// The small label beside a room's or a sensor's name. Null for a repeater.
String? repeaterLabel(ContactType type) => switch (type) {
  ContactType.room => strings.labelRoom,
  ContactType.sensor => strings.labelSensor,
  _ => null,
};

/// The Repeaters tab: the same look as the list of chats, with no button to add one. A repeater is
/// added by the radio when it hears it.
class RepeatersList extends StatelessWidget {
  const RepeatersList({super.key, required this.contacts, required this.typed, required this.now, required this.onTap});

  final List<Contact> contacts;
  final String typed;
  final DateTime now;
  final ValueChanged<Contact> onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final rows = repeatersNamed(contacts, typed, now);
    if (rows.isEmpty) {
      final none = contacts.every((c) => !isListedAsRepeater(c));
      return Align(
        alignment: none ? const Alignment(0, -0.25) : Alignment.topLeft,
        child: Padding(
          padding: none
              ? const EdgeInsets.symmetric(horizontal: Space.xl, vertical: Space.l)
              : const EdgeInsets.fromLTRB(Space.m, Space.l, Space.xl, Space.m),
          child: Text(
            none ? strings.emptyRepeaters : strings.noChatNamed,
            key: Key(none ? 'empty-repeaters' : 'no-repeater-named'),
            textAlign: none ? TextAlign.center : TextAlign.start,
            style: StafettType.body.copyWith(color: colors.ink),
          ),
        ),
      );
    }
    return ListView.builder(
      key: const PageStorageKey('repeaters'),
      itemCount: rows.length,
      itemBuilder: (context, i) => RepeaterRow(rows[i], now: now, onTap: () => onTap(rows[i])),
    );
  }
}

/// One repeater: its picture, its name with a room's or a sensor's label, when it was last heard,
/// and the way to it.
class RepeaterRow extends StatelessWidget {
  const RepeaterRow(this.contact, {super.key, required this.now, required this.onTap});

  final Contact contact;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final label = repeaterLabel(contact.type);
    // Beside the name, the label and the time would leave the name no room at the phone's largest text sizes.
    final under = labelsStacked(context);
    final at = contact.lastHeard(now);
    final heard = at == null
        ? null
        : strings.listTime(
            at,
            now,
            use24Hour: MediaQuery.alwaysUse24HourFormatOf(context),
          );
    return InkWell(
      key: Key('repeater-${contact.name}'),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Shape.chatRow),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
          child: Row(
            children: [
              RepeaterPicture(type: contact.type, size: Shape.pictureList),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  contact.name,
                                  maxLines: under ? 3 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: StafettType.body.copyWith(fontWeight: StafettType.medium, color: colors.ink),
                                ),
                              ),
                              if (label != null && !under) ...[const SizedBox(width: Space.s), RepeaterLabel(label)],
                            ],
                          ),
                        ),
                        if (heard != null && !under) ...[
                          const SizedBox(width: Space.s),
                          Text(
                            heard,
                            maxLines: 1,
                            style: StafettType.meta.copyWith(color: colors.inkMuted),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: Space.xs),
                    Row(
                      children: [
                        if (label != null && under) ...[RepeaterLabel(label), const SizedBox(width: Space.s)],
                        Flexible(
                          child: Text(
                            under && heard != null ? '$heard · ${routeWords(contact)}' : routeWords(contact),
                            maxLines: under ? 3 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: StafettType.meta.copyWith(color: colors.inkMuted),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round, quiet disc with the repeater's picture on it.
class RepeaterPicture extends StatelessWidget {
  const RepeaterPicture({super.key, required this.type, required this.size});

  final ContactType type;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: colors.surface),
        child: Icon(repeaterIcon(type), size: size / 2, color: colors.ink),
      ),
    );
  }
}

/// "room" or "sensor" in a thin outline, beside the name.
class RepeaterLabel extends StatelessWidget {
  const RepeaterLabel(this.words, {super.key});

  final String words;

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: colors.inkMuted, width: Shape.hairline))),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 1),
        child: Text(words, style: StafettType.small.copyWith(color: colors.ink)),
      ),
    );
  }
}
