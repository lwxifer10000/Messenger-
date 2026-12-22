import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

/// Messenger-only Bramble client, negotiated separately from Briar messaging.
/// Header: random transfer ID, SHA-256, total bytes and chunk index (big endian).
abstract final class BriarChunks {
  static const limit = 1024 * 1024;
  static const size = 30720;
  static const header = 54;
  static int count(int n) => (n + size - 1) ~/ size;

  static Map outgoing(Uint8List bytes, int stamp) {
    if (bytes.length <= 32668 || bytes.length > limit) {
      throw const FormatException();
    }
    final random = Random.secure();
    return {
      'file': base64Encode(List.generate(16, (_) => random.nextInt(256))),
      'hash': base64Encode(sha256.convert(bytes).bytes),
      'size': bytes.length,
      'stamp': stamp,
      'out': true,
      'text': '',
      'pieces': [
        for (int i = 0; i < bytes.length; i += size)
          base64Encode(
            Uint8List.sublistView(bytes, i, min(i + size, bytes.length)),
          ),
      ],
      'ids': <String, String>{},
      'done': <int>[],
    };
  }

  static Uint8List frame(Map row, int index) {
    final bytes = base64Decode(row['pieces'][index] as String);
    final raw = Uint8List(header + bytes.length);
    raw.setAll(0, base64Decode(row['file'] as String));
    raw.setAll(16, base64Decode(row['hash'] as String));
    ByteData.sublistView(raw)
      ..setUint32(48, row['size'] as int)
      ..setUint16(52, index);
    raw.setAll(header, bytes);
    return raw;
  }

  static Uint8List assemble(Map row) {
    final bytes = BytesBuilder(copy: false);
    for (final piece in row['pieces'] as List) {
      if (piece is! String) throw const FormatException('incomplete');
      bytes.add(base64Decode(piece));
    }
    final result = bytes.takeBytes();
    if (result.length != row['size'] ||
        base64Encode(sha256.convert(result).bytes) != row['hash']) {
      throw const FormatException('digest');
    }
    return result;
  }

  static Map receive(List<Map> history, Uint8List raw, String mid) {
    if (raw.length <= header || raw.length > header + size) {
      throw const FormatException('frame');
    }
    final view = ByteData.sublistView(raw);
    final total = view.getUint32(48), i = view.getUint16(52);
    if (total <= 32668 ||
        total > limit ||
        i >= count(total) ||
        raw.length - header != min(size, total - i * size)) {
      throw const FormatException('bounds');
    }
    final id = base64Encode(raw.sublist(0, 16)),
        hash = base64Encode(raw.sublist(16, 48));
    final old = history
        .where((e) => e['file'] == id && e['out'] == false)
        .firstOrNull;
    if (old != null && (old['size'] != total || old['hash'] != hash)) {
      throw const FormatException('conflict');
    }
    final pieces = old == null
        ? List<String?>.filled(count(total), null)
        : List<String?>.from(old['pieces'] as List);
    final value = base64Encode(Uint8List.sublistView(raw, header));
    if (pieces[i] != null && pieces[i] != value) {
      throw const FormatException('conflict');
    }
    pieces[i] = value;
    final row = {
      'file': id,
      'hash': hash,
      'size': total,
      'out': false,
      'text': '',
      'pieces': pieces,
      'ids': {...?old?['ids'] as Map?, i.toString(): mid},
      'done': [
        for (int j = 0; j < pieces.length; j++)
          if (pieces[j] != null) j,
      ],
    };
    if (!pieces.contains(null)) assemble(row);
    return row;
  }
}
