import 'package:sqflite/sqflite.dart';

typedef Pile = ({String run, List<({int n, String body})> readings});

/// What the phone keeps until the server has it: readings, answers, the number of the last command
/// and the commands the radio was given since the last reading. In the app's own storage, which no
/// other app reads and no backup takes.
class Shelf {
  Shelf._(this._db, this._most);

  static const int defaultMost = 200000;

  /// [most]: how many readings are kept, about two days of one a second. After that the oldest go.
  static Future<Shelf> open(DatabaseFactory factory, String path, {int most = defaultMost}) async => Shelf._(
    await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE readings (at INTEGER PRIMARY KEY AUTOINCREMENT, run TEXT NOT NULL, n INTEGER NOT NULL, '
            'body TEXT NOT NULL, refused INTEGER NOT NULL DEFAULT 0, UNIQUE (run, n))',
          );
          await db.execute('CREATE TABLE answers (id INTEGER PRIMARY KEY, answer TEXT NOT NULL, refused INTEGER NOT NULL DEFAULT 0)');
          await db.execute('CREATE TABLE settings (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
        },
      ),
    ),
    most,
  );

  final Database _db;
  final int _most;

  Future<void> close() => _db.close();

  static Future<String?> _read(DatabaseExecutor db, String name) async =>
      (await db.query('settings', where: 'name = ?', whereArgs: [name])).firstOrNull?['value'] as String?;

  static Future<void> _write(DatabaseExecutor db, String name, String value) =>
      db.insert('settings', {'name': name, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<String?> setting(String name) => _read(_db, name);

  Future<void> set(String name, String value) => _write(_db, name, value);

  /// The commands given since the last reading that was kept, `; ` between them.
  Future<String> ran() async => await setting('ran') ?? '';

  /// Keeps a reading, which told of [ran]: a command given meanwhile is left for the next one.
  Future<void> keep(String run, int n, String body, {String ran = ''}) => _db.transaction((db) async {
    final at = await db.insert('readings', {'run': run, 'n': n, 'body': body});
    await db.delete('readings', where: 'at <= ?', whereArgs: [at - _most]);
    final since = await _read(db, 'ran') ?? '';
    if (ran.isNotEmpty && since.startsWith(ran)) await _write(db, 'ran', since.substring(ran.length).replaceFirst('; ', ''));
  });

  /// The oldest readings of one run, at most [most].
  Future<Pile?> oldest(int most) async {
    final first = (await _db.query('readings', where: 'refused = 0', orderBy: 'at', limit: 1)).firstOrNull;
    if (first == null) return null;
    final run = first['run'] as String;
    final rows = await _db.query('readings', where: 'refused = 0 AND run = ?', whereArgs: [run], orderBy: 'at', limit: most);
    return (run: run, readings: [for (final row in rows) (n: row['n'] as int, body: row['body'] as String)]);
  }

  /// The server has them on its disk.
  Future<void> forget(Pile sent) => _db.transaction((db) async {
    for (final reading in sent.readings) {
      await db.delete('readings', where: 'run = ? AND n = ?', whereArgs: [sent.run, reading.n]);
    }
  });

  /// The server will never take this one. It stays here until
  /// [tryAgain], and is not in the way of the others.
  Future<void> setAside(String run, int n) =>
      _db.update('readings', {'refused': 1}, where: 'run = ? AND n = ?', whereArgs: [run, n]);

  /// Puts back what was set aside: what was wrong may have been the address or the device's name.
  Future<void> tryAgain() => _db.transaction((db) async {
    await db.update('readings', {'refused': 0});
    await db.update('answers', {'refused': 0});
  });

  /// (waiting to be sent, refused by the server)
  Future<(int, int)> count() async {
    final row = (await _db.rawQuery('SELECT COUNT(*) AS all_, COALESCE(SUM(refused), 0) AS refused FROM readings')).first;
    final refused = row['refused'] as int;
    return ((row['all_'] as int) - refused, refused);
  }

  Future<int> lastCommand() async => int.parse(await setting('command') ?? '0');

  /// Notes that command [id] is taken, before it is run: it is never run twice. [given] is what the
  /// radio is about to be given.
  Future<void> take(int id, {String? given}) => _db.transaction((db) async {
    await _write(db, 'command', '$id');
    if (given == null) return;
    final since = await _read(db, 'ran') ?? '';
    await _write(db, 'ran', since.isEmpty ? given : '$since; $given');
  });

  /// The last command never left the phone.
  Future<void> notGiven(String text) => _db.transaction((db) async {
    final since = await _read(db, 'ran') ?? '';
    if (since == text) await _write(db, 'ran', '');
    if (since.endsWith('; $text')) await _write(db, 'ran', since.substring(0, since.length - text.length - 2));
  });

  Future<void> keepAnswer(int id, String answer) =>
      _db.insert('answers', {'id': id, 'answer': answer}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<({int id, String answer})?> oldestAnswer() async {
    final row = (await _db.query('answers', where: 'refused = 0', orderBy: 'id', limit: 1)).firstOrNull;
    return row == null ? null : (id: row['id'] as int, answer: row['answer'] as String);
  }

  Future<void> forgetAnswer(int id) => _db.delete('answers', where: 'id = ?', whereArgs: [id]);

  Future<void> setAnswerAside(int id) => _db.update('answers', {'refused': 1}, where: 'id = ?', whereArgs: [id]);
}
