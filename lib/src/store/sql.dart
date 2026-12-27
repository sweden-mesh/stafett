/// Every SQL statement of the store, and the schema's versions. Nothing else in the app writes SQL.
///
/// What is kept: conversations, messages and a few settings. What is never kept: a channel's secret (`GroupKeys` has those, in the phone's keystore),
/// a private key, or any key but the public key of a contact or of one of the owner's radios. A channel is known by `ChannelSlot.id`, a
/// digest the secret cannot be worked out from.
library;

/// The schema this code reads and writes.
const int schemaVersion = 8;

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
  4: [
    // Every name the radio has given a contact's key (NEWCOMER-APP-24). contact_key: the 64 hex
    //   digits of the contact's public key, as in its conversation's id. first_seen: when this phone first saw the key with the name; last_seen: when
    //   it last became the key's name, or gave way to another. The phone's clock, milliseconds.
    '''
CREATE TABLE names (
  contact_key TEXT NOT NULL,
  name TEXT NOT NULL,
  first_seen INTEGER NOT NULL,
  last_seen INTEGER NOT NULL,
  PRIMARY KEY (contact_key, name)
)''',
  ],
  5: [
    // snr, rssi: for an incoming message, how this radio heard the packet that carried it, as the
    //   radio reported it beside the path (push 0x88): dB above the noise, and dBm. The SNR falls
    //   back to the message frame's own (protocol 3), which has no RSSI. Null when not known, for an
    //   outgoing message and for one kept before this version.
    'ALTER TABLE messages ADD COLUMN snr REAL',
    'ALTER TABLE messages ADD COLUMN rssi INTEGER',
  ],
  6: [
    // muted_until: while muted, when the mute ends by itself, the phone's clock in milliseconds; null
    //   for a mute that lasts until the owner lifts it (NEWCOMER-APP-52).
    'ALTER TABLE conversations ADD COLUMN muted_until INTEGER',
    // archived: 1 while the owner has put the conversation out of the list. A new incoming message
    //   brings it back.
    'ALTER TABLE conversations ADD COLUMN archived INTEGER NOT NULL DEFAULT 0',
  ],
  7: [
    // Several radios (NEWCOMER-APP-9).
    // radio: the 64 hex digits of the public key of the owner's radio that an outgoing message was
    //   given to, or that handed an incoming one over first. Null when not known, and for a message kept
    //   before this version.
    'ALTER TABLE messages ADD COLUMN radio TEXT',
    // sent_from: for an outgoing message, the name of the owner's radio it went through when that was not
    //   the first of them. Null otherwise.
    'ALTER TABLE messages ADD COLUMN sent_from TEXT',
    // outbox: which running outbox outbox_id counts in, since every radio has one and each counts
    //   from 1. '' for the only one, and once that outbox is gone (NULLs would not count as equal in
    //   the index below).
    "ALTER TABLE messages ADD COLUMN outbox TEXT NOT NULL DEFAULT ''",
    'DROP INDEX messages_by_outbox_id',
    'CREATE UNIQUE INDEX messages_by_outbox_id ON messages (outbox, outbox_id) WHERE outbox_id IS NOT NULL',
    // The contacts of the owner's radios, so that each is there while another radio is in use. Only what
    //   the contact says of itself in its adverts. contact_key: its public key, 64 hex digits. type: as in the
    //   radio's frame. last_advert: seconds, the contact's clock; last_modified: seconds, the radio's.
    '''
CREATE TABLE contacts (
  contact_key TEXT PRIMARY KEY NOT NULL,
  name TEXT NOT NULL,
  type INTEGER NOT NULL,
  latitude REAL NOT NULL,
  longitude REAL NOT NULL,
  last_advert INTEGER NOT NULL,
  last_modified INTEGER NOT NULL
)''',
    // Which of the owner's radios (its public key) holds which contact.
    '''
CREATE TABLE contact_radios (
  contact_key TEXT NOT NULL REFERENCES contacts (contact_key) ON DELETE CASCADE,
  radio TEXT NOT NULL,
  PRIMARY KEY (contact_key, radio)
)''',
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
    'SELECT id, title, last_message_at, unread, muted, muted_until, archived FROM conversations '
    'ORDER BY last_message_at IS NULL, last_message_at DESC, id';

/// Args: id.
const String sqlConversation =
    'SELECT id, title, last_message_at, unread, muted, muted_until, archived FROM conversations WHERE id = ?';

/// Args: local time, id.
const String sqlTouchConversation = 'UPDATE conversations SET last_message_at = ? WHERE id = ?';

/// Args: id. An archived conversation comes back with it.
const String sqlAddUnread = 'UPDATE conversations SET unread = unread + 1, archived = 0 WHERE id = ?';

/// Args: id.
const String sqlClearUnread = 'UPDATE conversations SET unread = 0 WHERE id = ? AND unread <> 0';

/// Args: unread, last message time, muted, muted until, id.
const String sqlSetCounts = 'UPDATE conversations SET unread = ?, last_message_at = ?, muted = ?, muted_until = ? WHERE id = ?';

/// Args: muted, muted until, id, muted, muted until. Changes a row only when it is not that way already.
const String sqlSetMuted = 'UPDATE conversations SET muted = ?, muted_until = ? WHERE id = ? AND (muted <> ? OR muted_until IS NOT ?)';

/// Args: archived, id, archived. Changes a row only when it is not that way already.
const String sqlSetArchived = 'UPDATE conversations SET archived = ? WHERE id = ? AND archived <> ?';

/// Args: id. Its messages have to be gone first.
const String sqlDeleteConversation = 'DELETE FROM conversations WHERE id = ?';

// Messages.

const String _messageColumns = 'id, conversation, outgoing, text, sender_name, sender_time, local_time, state, attempts, path, hops, snr, rssi, radio, sent_from';

/// Args: conversation, sender name, sender time, text. A row when the incoming message is already kept.
const String sqlFindIncoming =
    'SELECT id FROM messages '
    'WHERE outgoing = 0 AND conversation = ? AND sender_name = ? AND sender_time = ? AND text = ?';

/// Args: conversation, text, sender name, sender time, local time, path length, hops, SNR, RSSI, radio.
const String sqlInsertIncoming =
    'INSERT INTO messages (conversation, outgoing, text, sender_name, sender_time, local_time, path, hops, snr, rssi, radio) '
    'VALUES (?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?)';

/// Args: outbox, outbox id.
const String sqlFindOutgoing = 'SELECT id FROM messages WHERE outbox = ? AND outbox_id = ?';

/// Args: conversation, text, sender time, local time, state, attempts, outbox, outbox id, radio, sent from.
const String sqlInsertOutgoing =
    'INSERT INTO messages (conversation, outgoing, text, sender_time, local_time, state, attempts, outbox, outbox_id, radio, sent_from) '
    'VALUES (?, 1, ?, ?, ?, ?, ?, ?, ?, ?, ?)';

/// Args: state, attempts, radio, outbox, outbox id. A radio that is known already stays.
const String sqlUpdateOutgoing =
    'UPDATE messages SET state = ?, attempts = ?, radio = COALESCE(radio, ?) WHERE outbox = ? AND outbox_id = ?';

/// Args: the state to give, the outbox (null for every one), the first open state, the second open
/// state. For the messages an outbox that is gone left unfinished.
const String sqlSettleOutgoing =
    'UPDATE messages SET state = ? WHERE outbox_id IS NOT NULL AND outbox = COALESCE(?, outbox) AND state IN (?, ?)';

/// Args: the outbox (null for every one). Lets go of its ids: the next one counts from 1 again.
const String sqlForgetOutboxIds =
    "UPDATE messages SET outbox_id = NULL, outbox = '' WHERE outbox_id IS NOT NULL AND outbox = COALESCE(?, outbox)";

/// Args: conversation, the id to stay below, the most rows. Newest first.
const String sqlMessages =
    'SELECT $_messageColumns FROM messages WHERE conversation = ? AND id < ? ORDER BY id DESC LIMIT ?';

/// Args: conversation, sender time.
const String sqlSentAt =
    'SELECT $_messageColumns FROM messages WHERE outgoing = 1 AND conversation = ? AND sender_time = ? ORDER BY id';

/// Args: the conversation to move to, the one to move from. A message that would be a second copy
/// of an incoming one stays where it is.
const String sqlMoveMessages = 'UPDATE OR IGNORE messages SET conversation = ? WHERE conversation = ?';

/// Args: conversation.
const String sqlDeleteMessages = 'DELETE FROM messages WHERE conversation = ?';

// Names.

/// By key, then the first seen first.
const String sqlNames = 'SELECT contact_key, name, first_seen, last_seen FROM names ORDER BY contact_key, first_seen, name';

/// Args: key, name. A row when the key has the name already.
const String sqlFindName = 'SELECT 1 FROM names WHERE contact_key = ? AND name = ?';

/// Args: key, name, first seen, last seen.
const String sqlInsertName = 'INSERT INTO names (contact_key, name, first_seen, last_seen) VALUES (?, ?, ?, ?)';

/// Args: last seen, key, name.
const String sqlTouchName = 'UPDATE names SET last_seen = ? WHERE contact_key = ? AND name = ?';

// Contacts.

/// One row for each radio that holds the contact, or one with a null radio when none does. By key.
const String sqlContacts =
    'SELECT c.contact_key, name, type, latitude, longitude, last_advert, last_modified, radio FROM contacts c '
    'LEFT JOIN contact_radios r ON r.contact_key = c.contact_key ORDER BY c.contact_key, radio';

/// Args: key, name, type, latitude, longitude, last advert, last modified.
const String sqlUpsertContact =
    'INSERT INTO contacts (contact_key, name, type, latitude, longitude, last_advert, last_modified) '
    'VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT (contact_key) DO UPDATE SET name = excluded.name, type = excluded.type, '
    'latitude = excluded.latitude, longitude = excluded.longitude, last_advert = excluded.last_advert, '
    'last_modified = excluded.last_modified';

/// Args: key, radio.
const String sqlHoldContact = 'INSERT OR IGNORE INTO contact_radios (contact_key, radio) VALUES (?, ?)';

/// Args: key, radio.
const String sqlLetContactGo = 'DELETE FROM contact_radios WHERE contact_key = ? AND radio = ?';

/// The contacts no radio holds and nobody has a conversation with.
const String sqlSweepContacts =
    'DELETE FROM contacts WHERE NOT EXISTS (SELECT 1 FROM contact_radios r WHERE r.contact_key = contacts.contact_key) '
    "AND NOT EXISTS (SELECT 1 FROM conversations WHERE id = 'd:' || contacts.contact_key)";

// Settings.

/// Args: key.
const String sqlSetting = 'SELECT value FROM settings WHERE key = ?';

/// Args: key, value.
const String sqlPutSetting =
    'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value';

/// Args: key.
const String sqlDeleteSetting = 'DELETE FROM settings WHERE key = ?';
