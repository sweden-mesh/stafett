import 'dart:convert';

import '../radio/incoming_message.dart';
import '../store/chat_store.dart';

/// Knows the owner's own group messages when another of their radios hears one and hands it over as if
/// somebody else had written it.
///
/// The rules:
/// - a message is the owner's own when one of their other radios sent the same words to the same group
///   in the same second, under a name that radio has had. The radio that hands it over is never the
///   one that sent it, so with one radio nothing is ever taken for the owner's own;
/// - every name a radio has sent under is kept, by its key: the message can come long after the radio
///   was turned off or renamed, and after a restart of the app;
/// - when in doubt the message is shown. An extra line is better than a lost message.
class OwnMessages {
  OwnMessages._(this._store);

  static const String settingKey = 'radio.names';

  final ChatStore _store;

  /// The names, by the radio's key.
  final Map<String, Set<String>> _names = {};

  /// What was sent since the app started: the group, the second, the words and the radio's key. The
  /// store has it too, but maybe later than another radio hears it.
  final Set<(ConversationId, int, String, String)> _sent = {};

  static Future<OwnMessages> load(ChatStore store) async {
    final own = OwnMessages._(store);
    try {
      final kept = jsonDecode(await store.setting(settingKey) ?? '{}') as Map<String, Object?>;
      kept.forEach((radio, names) => own._names[radio] = {...(names! as List<Object?>).cast<String>()});
    } on Object {
      // Not what [keepNames] writes. What was read before the fault counts, the rest comes again with the
      // next messages.
    }
    return own;
  }

  /// The radio with the key [radio], called [name], sent [words] to [group] with the time [second].
  /// True when the name is new, and is to be kept with [keepNames].
  bool sent(ConversationId group, int second, String words, {required String radio, required String name}) {
    _sent.add((group, second, words, radio));
    return (_names[radio] ??= {}).add(name);
  }

  Future<void> keepNames() =>
      _store.putSetting(settingKey, jsonEncode({for (final MapEntry(:key, :value) in _names.entries) key: value.toList()}));

  /// Whether [message], handed over by the radio with the key [by], is the owner's own.
  Future<bool> isOwn(ConversationId group, ChannelMessage message, {required String? by}) async {
    if (by == null || !_names.keys.any((radio) => radio != by)) return false;
    // The radio puts "name: " before the words. A name with a colon or a bracket is not read back as it
    // was, so what was sent is taken apart the same way before the two are compared.
    bool same(String words, String? radio) =>
        radio != by &&
        (_names[radio] ?? const {}).any(
          (name) => IncomingMessage.splitSender('$name: $words') == (message.senderName, message.text),
        );
    if (_sent.any((s) => s.$1 == group && s.$2 == message.senderTime && same(s.$3, s.$4))) return true;
    try {
      final kept = await _store.sentAt(group, message.senderTime);
      return kept.any((m) => same(m.text, m.radio));
    } on Object {
      return false;
    }
  }
}
