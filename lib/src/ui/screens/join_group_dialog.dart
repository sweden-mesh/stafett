import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../radio/channel_list.dart';
import '../../radio/group_link.dart';
import '../../radio/radio_exception.dart';
import '../../store/chat_store.dart';
import '../strings.dart';
import '../theme/stafett_theme.dart';

/// Asks before a private group from a link or a QR code is joined. Pops with the group's slot when
/// it was joined, and with null on "Not now".
class JoinGroupDialog extends StatefulWidget {
  const JoinGroupDialog({super.key, required this.app, required this.group});

  final AppState app;
  final GroupLink group;

  @override
  State<JoinGroupDialog> createState() => _JoinGroupDialogState();
}

class _JoinGroupDialogState extends State<JoinGroupDialog> {
  bool _joining = false;
  String? _fault;

  Future<void> _join() async {
    if (_joining) return;
    if (!widget.app.session.isStarted) {
      setState(() => _fault = strings.joinLinkNoRadio);
      return;
    }
    setState(() {
      _joining = true;
      _fault = null;
    });
    try {
      final slot = await widget.app.channels.joinPrivate(widget.group);
      // Also when the dialog was closed meanwhile: the radio has the group now.
      await widget.app.store.keepConversation(ConversationId.channel(slot), title: slot.name);
      widget.app.shareGroups();
      if (mounted) Navigator.of(context).pop<ChannelSlot>(slot);
      return;
    } on RadioNoRoom {
      _fault = strings.channelsFull;
    } on RadioException {
      _fault = strings.radioNoAnswer;
    }
    if (mounted) setState(() => _joining = false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = StafettColors.of(context);
    final fault = _fault;
    return AlertDialog(
      key: const Key('join-group'),
      title: Text(strings.joinLinkTitle(widget.group.name)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.joinLinkWhat, style: StafettType.body.copyWith(color: colors.ink)),
          if (fault != null) ...[
            const SizedBox(height: Space.s),
            Text(fault, key: const Key('join-group-fault'), style: StafettType.metaBold.copyWith(color: colors.warning)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop<ChannelSlot>(), child: Text(strings.joinLinkLater)),
        FilledButton(onPressed: _joining ? null : _join, child: Text(strings.join)),
      ],
    );
  }
}
