import '../util/document_name.dart';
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

  static Map outgoing(Uint8List bytes, int stamp, {bool group = false}) {
    if (bytes.length <= (group ? 0 : 32668) || bytes.length > limit) {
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

  static Map receive(
    List<Map> history,
    Uint8List raw,
    String mid, {
    bool group = false,
  }) {
    if (raw.length <= header || raw.length > header + size) {
      throw const FormatException('frame');
    }
    final view = ByteData.sublistView(raw);
    final total = view.getUint32(48), i = view.getUint16(52);
    if (total <= (group ? 0 : 32668) ||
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

/// Keep pieces separated by author, room and random transfer id.
/// Reassemble only on demand and check the digest before exporting bytes.
class BriarGroupFile {
  BriarGroupFile(this.size, this.author, this.hash, this.filename);
  final String filename;
  final int size;
  final String author, hash;
  final frames = <int, String>{};
  int confirmed = 0;
  bool cancelled = false;
  bool get complete => frames.length == BriarChunks.count(size);
  Uint8List bytes() {
    if (!complete) throw const FormatException('incomplete');
    return BriarChunks.assemble({
      'size': size,
      'hash': hash,
      'pieces': [
        for (var i = 0; i < frames.length; i++)
          base64Encode(base64Decode(frames[i]!).sublist(BriarChunks.header)),
      ],
    });
  }

  static Iterable<BriarGroupFile> collect(List<Map> entries, String room) {
    final files = <String, BriarGroupFile>{};
    for (final row in entries) {
      if (row['room'] != room || row['kind'] != 'piece') continue;
      final e = row['event'];
      final encoded = (row['frame'] ?? e['frame']) as String;
      final header = base64Decode(encoded.substring(0, 72));
      final view = ByteData.sublistView(header);
      final size = view.getUint32(48), i = view.getUint16(52);
      final own =
          row['out'] == true &&
          (row['forward'] != true || row['creatorPost'] == true);
      final member = own ? 'self' : e['member'] as String;
      final filename = documentName(row['filename'] ?? e?['filename']);
      final key = '$member/${encoded.substring(0, 64)}/$size/$filename';
      final file = files.putIfAbsent(
        key,
        () => BriarGroupFile(
          size,
          own ? '' : e['name'] as String,
          base64Encode(header.sublist(16, 48)),
          filename,
        ),
      );
      if (file.frames.containsKey(i)) continue;
      file.frames[i] = encoded;
      if (row['cancelled'] == true) {
        file.cancelled = true;
      } else if (row['pending'] != true) {
        file.confirmed++;
      }
    }
    return files.values;
  }
}
