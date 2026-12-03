import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../store/chat_store.dart';
import '../widgets/rebuild_on.dart';

/// One conversation. For now only its title, which follows a rename; the messages and the field to
/// write in come with the chat ticket.
class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key, required this.app, required this.id, required this.title});

  final AppState app;
  final ConversationId id;

  /// The title until the store has answered.
  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: RebuildOn(
          streams: [app.store.changes],
          builder: (context) => FutureBuilder<Conversation?>(
            future: app.store.conversation(id),
            builder: (context, kept) => Text(kept.data?.title ?? title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ),
      body: const SizedBox.expand(),
    );
  }
}
