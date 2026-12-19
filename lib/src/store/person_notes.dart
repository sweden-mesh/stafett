import 'chat_store.dart';

/// What the person wrote about somebody on that person's page (backlog NEWCOMER-APP-19): kept on
/// this phone only, and never sent.
///
/// - one setting per person, named by the whole public key, holds the text as it was written. No
///   table and no new schema version: like a group's region, a note is a few bytes, and it outlives
///   a deleted chat as the person outlives it on the radio;
/// - a note of nothing but spaces is no note: the setting goes.
class PersonNotes {
  const PersonNotes._();

  /// The setting that holds the note about the person with [publicKey].
  static String settingKey(List<int> publicKey) => 'notes.${publicKey.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';

  /// The note about the person with [publicKey]; empty when there is none.
  static Future<String> read(ChatStore store, List<int> publicKey) async => await store.setting(settingKey(publicKey)) ?? '';

  static Future<void> write(ChatStore store, List<int> publicKey, String note) =>
      store.putSetting(settingKey(publicKey), note.trim().isEmpty ? null : note);
}
