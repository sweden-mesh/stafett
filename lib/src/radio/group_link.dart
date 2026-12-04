import 'dart:convert';
import 'dart:typed_data';

/// A private group as it is handed from one person to another: its name and its key. MeshCore's
/// apps write it as a link, which is also what their QR codes hold:
///
///     meshcore://channel/add?name=<name>&secret=<32 hex digits>
///
/// The key is a secret: whoever has it reads the group. It is never written to a log or a report,
/// and [toString] leaves it out.
class GroupLink {
  GroupLink._(this.name, Uint8List secret) : secret = Uint8List.fromList(secret).asUnmodifiableView();

  static const String scheme = 'meshcore';

  /// The radio keeps a group's name in 32 bytes, one of them the end mark.
  static const int nameBytes = 31;
  static const int secretLength = 16;

  final String name;

  /// 16 bytes.
  final Uint8List secret;

  /// From a name and a key as a person types them: the key as 32 hex digits (spaces, colons and
  /// dashes between them are let through) or as base64 of 16 bytes. Null when either is not usable.
  static GroupLink? fromParts(String name, String key) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || utf8.encode(trimmed).length > nameBytes) return null;
    final secret = _secret(key);
    return secret == null ? null : GroupLink._(trimmed, secret);
  }

  /// From a link, as pasted or as the phone hands it over. Null for anything else.
  static GroupLink? tryParse(String text) {
    final Uri uri;
    try {
      uri = Uri.parse(text.trim());
    } on FormatException {
      return null;
    }
    if (uri.scheme.toLowerCase() != scheme || uri.host.toLowerCase() != 'channel') return null;
    if (uri.path != '/add') return null;
    final name = uri.queryParameters['name'], secret = uri.queryParameters['secret'];
    if (name == null || secret == null) return null;
    return fromParts(name, secret);
  }

  /// The link another phone can open, and the text of the group's QR code.
  String get link => Uri(scheme: scheme, host: 'channel', path: '/add', queryParameters: {'name': name, 'secret': _hex(secret)}).toString();

  static Uint8List? _secret(String typed) {
    final compact = typed.replaceAll(RegExp(r'[\s:\-]'), '');
    if (RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(compact)) {
      return Uint8List.fromList([for (var i = 0; i < 32; i += 2) int.parse(compact.substring(i, i + 2), radix: 16)]);
    }
    try {
      final bytes = base64.decode(base64.normalize(typed.trim()));
      return bytes.length == secretLength ? bytes : null;
    } on FormatException {
      return null;
    }
  }

  static String _hex(List<int> bytes) => [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

  @override
  String toString() => 'GroupLink($name)';
}
