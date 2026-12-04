/// Every SQL statement of the store, and the schema's versions. Nothing else in the app writes SQL.
///
/// What is kept: conversations, messages and a few settings. What is never kept: a channel's secret,
/// a private key, or any key but a contact's public key. A channel is known by `ChannelSlot.id`, a
/// digest the secret cannot be worked out from.
library;

/// The schema this code reads and writes.
const int schemaVersion = 4;

/// Asked at every open: without it SQLite does not hold a message to its conversation.
const String sqlForeignKeysOn = 'PRAGMA foreign_keys = ON';

/// The statements that take a database from version `from` to `from + 1`. Version 0 is an empty
/// database. A later version adds its steps here; the steps of a released version never change.
const Map<int, List<String>> schemaSteps = {
  0: [
    // id: 'c:' and the channel's id, or 'd:' and the contact's public key, in hex; 'p:' and the first
    //   6 bytes of the key for a sender that is not among the contacts.
    // last_message_at: the phone's clock, milliseconds; null while the conversation is empty.
    '''
CREATE TABLE conversations (
  id TEXT PRIMARY KEY NOT NULL,
  title TEXT NOT NULL,
  last_message_at INTEGER,
  unread INTEGER NOT NULL DEFAULT 0
)''',
    // sender_name: a channel message's sender; '' when there is none (NULLs would not count as equal
    //   in the index below).
    // sender_time: the sender's clock, seconds. local_time: the phone's clock, milliseconds.
    // state: the name of a DeliveryState; null for an incoming message.
    // outbox_id: the id the running outbox gave; null for incoming and once that outbox is gone.
    '''
CREATE TABLE messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  conversation TEXT NOT NULL REFERENCES conversations (id),
  outgoing INTEGER NOT NULL,
  text TEXT NOT NULL,
  sender_name TEXT NOT NULL DEFAULT '',
  sender_time INTEGER NOT NULL,
  local_time INTEGER NOT NULL,
  state TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  outbox_id INTEGER
)''',
    'CREATE INDEX messages_by_conversation ON messages (conversation, id)',
    // The duplicate key of an incoming message.
    '''
CREATE UNIQUE INDEX messages_incoming_once
  ON messages (conversation, sender_name, sender_time, text) WHERE outgoing = 0''',
    'CREATE UNIQUE INDEX messages_by_outbox_id ON messages (outbox_id) WHERE outbox_id IS NOT NULL',
    'CREATE TABLE settings (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)',
  ],
  1: [
    // muted: 1 when the owner asked for no notifications from the conversation.
    'ALTER TABLE conversations ADD COLUMN muted INTEGER NOT NULL DEFAULT 0',
  ],
  2: [
    // path: for an incoming message, the path length as the radio gave it (255 for a direct route,
    //   else the hops it was passed on in the low 6 bits). Null for an outgoing message and for one
    //   kept before this version.
    'ALTER TABLE messages ADD COLUMN path INTEGER',
  ],
  3: [
    // hops: for an incoming message that was passed on, the bytes of the path it took when the
    // radio reported them (the first bytes of each repeater's key, in order). Null when not known.
    'ALTER TABLE messages ADD COLUMN hops BLOB',
  ],
};

/// The statements, in order, that take a database from version [from] to [to]. Throws [StateError]
/// when a step is missing, or [to] is older than [from]: an older app does not open a newer
/// database, and nothing is deleted to make it fit.
List<String> migration(int from, int to) {
  if (to < from) throw StateError('the database is version $from, newer than this app ($to)');
  final statements = <String>[];
  for (var version = from; version < to; version++) {
    final step = schemaSteps[version];
    if (step == null) throw StateError('no migration from schema version $version');
    statements.addAll(step);
  }
  return statements;
}

// Conversations.

/// Args: id, title. Makes the conversation, or gives it its new title.
const String sqlUpsertConversation =
    'INSERT INTO conversations (id, title) VALUES (?, ?) '
    'ON CONFLICT (id) DO UPDATE SET title = excluded.title';

/// Latest message first; conversations with no message last; the id settles a tie.
const String sqlConversations =
    'SELECT id, title, last_message_at, unread, muted FROM conversations '
    'ORDER BY last_message_at IS NULL, last_message_at DESC, id';

/// Args: id.
const String sqlConversation = 'SELECT id, title, last_message_at, unread, muted FROM conversations WHERE id = ?';

/// Args: local time, id.
const String sqlTouchConversation = 'UPDATE conversations SET last_message_at = ? WHERE id = ?';

/// Args: id.
const String sqlAddUnread = 'UPDATE conversations SET unread = unread + 1 WHERE id = ?';

/// Args: id.
const String sqlClearUnread = 'UPDATE conversations SET unread = 0 WHERE id = ? AND unread <> 0';

/// Args: unread, last message time, muted, id.
const String sqlSetCounts = 'UPDATE conversations SET unread = ?, last_message_at = ?, muted = ? WHERE id = ?';

/// Args: muted, id, muted. Changes a row only when it is not that way already.
const String sqlSetMuted = 'UPDATE conversations SET muted = ? WHERE id = ? AND muted <> ?';

/// Args: id. Its messages have to be gone first.
const String sqlDeleteConversation = 'DELETE FROM conversations WHERE id = ?';

// Messages.

const String _messageColumns = 'id, conversation, outgoing, text, sender_name, sender_time, local_time, state, attempts, path, hops';

/// Args: conversation, sender name, sender time, text. A row when the incoming message is already kept.
const String sqlFindIncoming =
    'SELECT id FROM messages '
    'WHERE outgoing = 0 AND conversation = ? AND sender_name = ? AND sender_time = ? AND text = ?';

/// Args: conversation, text, sender name, sender time, local time, path length, hops.
const String sqlInsertIncoming =
    'INSERT INTO messages (conversation, outgoing, text, sender_name, sender_time, local_time, path, hops) '
    'VALUES (?, 0, ?, ?, ?, ?, ?, ?)';

/// Args: outbox id.
const String sqlFindOutgoing = 'SELECT id FROM messages WHERE outbox_id = ?';

/// Args: conversation, text, sender time, local time, state, attempts, outbox id.
const String sqlInsertOutgoing =
    'INSERT INTO messages (conversation, outgoing, text, sender_time, local_time, state, attempts, outbox_id) '
    'VALUES (?, 1, ?, ?, ?, ?, ?, ?)';

/// Args: state, attempts, outbox id.
const String sqlUpdateOutgoing = 'UPDATE messages SET state = ?, attempts = ? WHERE outbox_id = ?';

/// Args: the state to give, the first open state, the second open state. For the messages an outbox
/// that is gone left unfinished.
const String sqlSettleOutgoing = 'UPDATE messages SET state = ? WHERE outbox_id IS NOT NULL AND state IN (?, ?)';

/// Lets go of every outbox id: the next outbox counts from 1 again.
const String sqlForgetOutboxIds = 'UPDATE messages SET outbox_id = NULL WHERE outbox_id IS NOT NULL';

/// Args: conversation, the id to stay below, the most rows. Newest first.
const String sqlMessages =
    'SELECT $_messageColumns FROM messages WHERE conversation = ? AND id < ? ORDER BY id DESC LIMIT ?';

/// Args: the conversation to move to, the one to move from. A message that would be a second copy
/// of an incoming one stays where it is.
const String sqlMoveMessages = 'UPDATE OR IGNORE messages SET conversation = ? WHERE conversation = ?';

/// Args: conversation.
const String sqlDeleteMessages = 'DELETE FROM messages WHERE conversation = ?';

// Settings.

/// Args: key.
const String sqlSetting = 'SELECT value FROM settings WHERE key = ?';

/// Args: key, value.
const String sqlPutSetting =
    'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value';

/// Args: key.
const String sqlDeleteSetting = 'DELETE FROM settings WHERE key = ?';
