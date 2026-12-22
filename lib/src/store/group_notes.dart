import 'chat_store.dart';

/// What the person wrote about a group on the group's page (backlog NEWCOMER-APP-52): kept on this
/// phone only, and never sent.
///
/// - one setting per group, named by the conversation's id, holds the text as it was written. No
///   table and no new schema version, as for a person's notes (`PersonNotes`): a note outlives a
///   deleted chat as the group outlives it on the radio;
/// - a note of nothing but spaces is no note: the setting goes.
class GroupNotes {
  const GroupNotes._();

  /// The setting that holds the note about [group].
  static String settingKey(ConversationId group) => 'notes.${group.value}';

  /// The note about [group]; empty when there is none.
  static Future<String> read(ChatStore store, ConversationId group) async => await store.setting(settingKey(group)) ?? '';

  static Future<void> write(ChatStore store, ConversationId group, String note) =>
      store.putSetting(settingKey(group), note.trim().isEmpty ? null : note);
}
