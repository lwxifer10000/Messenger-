import 'dart:convert';
import 'package:crypto/crypto.dart';

// Only used inside authenticated, peer-specific Signal messages. SHA-256
// binds each serialized invitation or file chunk. Signal authenticates the peer.
class GroupFrames {
  static const _size = 4200, _max = 32;
  final _waiting =
      <
        (String, String, String, int),
        ({int started, Map<int, String> parts})
      >{};
  void clear() => _waiting.clear();

  static bool _allowed(Map m) =>
      m['t'] == 'nrFile1' ||
      m['t'] == 'group' && m['savedV1'] == true ||
      m['t'] == 'groupMod1' &&
          m['event'] is Map &&
          (m['event'] as Map)['op'] == 'welcome';

  static List<Map<String, Object?>> split(Map<String, Object?> m) {
    if (!_allowed(m)) return [m];
    final bytes = utf8.encode(jsonEncode(m));
    // Preserve the original single-frame format for small initial rosters.
    if (bytes.length <= (m['t'] == 'group' ? 7000 : _size)) return [m];
    final encoded = base64Encode(bytes);
    final n = (encoded.length + _size - 1) ~/ _size;
    if (n > _max) throw const FormatException('Group roster too large');
    final key = sha256.convert(bytes).toString();
    return [
      for (int i = 0; i < n; i++)
        {
          't': m['t'] == 'nrFile1' ? 'filePart1' : 'groupPart1',
          'g': m['g'] ?? 'direct',
          'digest': key,
          'i': i,
          'n': n,
          'data': encoded.substring(
            i * _size,
            i == n - 1 ? null : (i + 1) * _size,
          ),
        },
    ];
  }

  Map<String, dynamic>? accept(String peer, Map m, int now) {
    final g = m['g'], key = m['digest'], i = m['i'], n = m['n'], s = m['data'];
    final file = m['t'] == 'filePart1';
    if ((!file && m['t'] != 'groupPart1') ||
        g is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{6,32}$').hasMatch(g) ||
        key is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(key) ||
        n is! int ||
        n < 2 ||
        n > _max ||
        i is! int ||
        i < 0 ||
        i >= n ||
        s is! String ||
        s.isEmpty ||
        s.length > _size ||
        i < n - 1 && s.length != _size) {
      return null;
    }
    _waiting.removeWhere((_, v) => now < v.started || now - v.started > 120000);
    final id = (peer, file ? 'file/$g' : g, key, n);
    if (!_waiting.containsKey(id) && _waiting.length >= 16) {
      _waiting.remove(_waiting.keys.first);
    }
    final entry = _waiting.putIfAbsent(
      id,
      () => (started: now, parts: <int, String>{}),
    );
    entry.parts[i] = s;
    if (entry.parts.length != n) return null;
    _waiting.remove(id);
    try {
      final bytes = base64Decode(
        [for (int j = 0; j < n; j++) entry.parts[j]!].join(),
      );
      if (sha256.convert(bytes).toString() != key) return null;
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, dynamic> &&
          (decoded['g'] ?? 'direct') == g &&
          (decoded['t'] == 'nrFile1') == file &&
          _allowed(decoded)) {
        return decoded;
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}
