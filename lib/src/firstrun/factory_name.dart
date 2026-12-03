import 'dart:convert';

/// The names a companion radio has before its owner gave it one (MeshCore, examples/companion_radio):
/// - the first 4 bytes of its public key as 8 hex digits, capitals (MyMesh.cpp, `MyMesh::begin`);
/// - `NONAME`, what the settings hold before that (MyMesh.cpp, the constructor);
/// - a build's `ADVERT_NAME`: `@@MAC` on the T1000-E, the Wio Tracker L1 and the MeshTracker X1, which
///   the Bluetooth code turns into the 6 bytes of the board's address as 12 hex digits, capitals
///   (SerialBLEInterface.cpp); and `ME25LS01 Chat` on that one board.
const Set<String> factoryNames = {'NONAME', 'ME25LS01 Chat'};

final RegExp _boardAddress = RegExp(r'^[0-9A-F]{12}$');

/// True when [name] is one the firmware gave the radio, so the first run asks for a real one.
/// [publicKey] is the radio's own key.
bool looksLikeFactoryName(String name, List<int> publicKey) {
  final given = name.trim();
  if (given.isEmpty || factoryNames.contains(given)) return true;
  if (_boardAddress.hasMatch(given)) return true;
  if (publicKey.length < 4) return false;
  final fromKey = publicKey.take(4).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return given.toLowerCase() == fromKey;
}

/// How many bytes [name] takes on the radio: its UTF-8 length without the spaces around it.
int nameBytes(String name) => utf8.encode(name.trim()).length;

/// What is wrong with [name] as a radio's name, for a limit of [limit] bytes.
enum NameProblem { empty, tooLong }

NameProblem? nameProblem(String name, {required int limit}) {
  final bytes = nameBytes(name);
  if (bytes == 0) return NameProblem.empty;
  if (bytes > limit) return NameProblem.tooLong;
  return null;
}
