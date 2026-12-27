import 'dart:async';
import 'dart:convert' show jsonEncode, jsonDecode;
import 'dart:io';
import 'dart:typed_data';

import '../crypto/database_vault.dart';
import '../util/byte_encoding.dart';

typedef RecordingInfo = ({String id, String group, int created, int expires, int size});
typedef RecordedFrame = ({int ms, int source, bool video, Uint8List bytes});

/// Private, encrypted segments. Only a complete, authenticated stream is
/// published. No original media or participant names are used as filenames.
class CallArchive {
  CallArchive(this.root, this.master, {int Function()? clock})
    : now = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    if (master.insecure) throw StateError('secure storage required');
  }
  final Directory root;
  final Vault master;
  final int Function() now;
  static const days = [1, 7, 14, 30];
  static final _id = RegExp(r'^[0-9a-f]{32}$');
  File _file(String id) {
    if (!_id.hasMatch(id)) throw const FormatException('invalid recording');
    return File('${root.path}/$id.rec');
  }

  Future<RecordingWriter> begin(String group, int keep) async {
    if (!days.contains(keep)) throw ArgumentError.value(keep);
    await root.create(recursive: true);
    final id = hex(random(16)), key = random(32), start = now();
    final header = await master.seal(
      utf8(
        jsonEncode({
          'v': 1,
          'group': group,
          'key': b64(key),
          'start': start,
          'days': keep,
        }),
      ),
      utf8('group-call/$id'),
    );
    final dest = _file(id);
    final tmp = File('${dest.path}.part');
    final out = await tmp.open(mode: FileMode.write);
    try {
      await out.writeFrom(u32(header.length));
      await out.writeFrom(header);
      return RecordingWriter._(Vault(key), out, tmp, dest, id);
    } catch (_) {
      await out.close();
      rethrow;
    }
  }

  Future<Uint8List> _block(RandomAccessFile f) async {
    final prefix = await f.read(4);
    if (prefix.length != 4) throw const FormatException('missing segment');
    final length = readU32(prefix, 0);
    if (length < 28 || length > 65536) {
      throw const FormatException('invalid segment');
    }
    final bytes = await f.read(length);
    if (bytes.length != length) throw const FormatException('short segment');
    return bytes;
  }

  Future<(RecordingInfo, Vault)> _read(RandomAccessFile f, String id) async {
    final h =
        jsonDecode(
              unutf8(
                await master.open(await _block(f), utf8('group-call/$id')),
              ),
            )
            as Map;
    if (h['v'] != 1 || !days.contains(h['days'])) {
      throw const FormatException('version');
    }
    final start = h['start'] as int;
    return (
      (
        id: id,
        group: h['group'] as String,
        created: start,
        size: await f.length(),
        expires: start + Duration(days: h['days'] as int).inMilliseconds,
      ),
      Vault(unb64(h['key'])),
    );
  }

  Future<List<RecordingInfo>> list({
    bool startup = false,
    void Function(Object)? onUnreadable,
  }) async {
    final result = <RecordingInfo>[];
    if (!await root.exists()) return result;
    await for (final file in root.list(followLinks: false)) {
      if (file is! File) continue;
      final name = file.uri.pathSegments.last;
      if (startup && RegExp(r'^[0-9a-f]{32}\.rec\.part$').hasMatch(name)) {
        await file.delete();
        continue;
      }
      if (!name.endsWith('.rec')) continue;
      final id = name.split('.').first;
      if (!_id.hasMatch(id) || name != '$id.rec') continue;
      late RecordingInfo info;
      try {
        final f = await file.open();
        try {
          info = (await _read(f, id)).$1;
        } finally {
          await f.close();
        }
      } catch (e) {
        if (onUnreadable == null) rethrow;
        onUnreadable(e);
        continue;
      }
      if (info.expires <= now()) {
        await file.delete();
      } else {
        result.add(info);
      }
    }
    return result..sort((a, b) => b.created.compareTo(a.created));
  }

  Future<void> delete(String id) async {
    await _file(id).delete();
  }

  Stream<RecordedFrame> play(String id) async* {
    final f = await _file(id).open();
    try {
      final (info, vault) = await _read(f, id);
      for (int i = 0; ; i++) {
        if (now() >= info.expires) throw StateError('expired');
        final data = await vault.open(await _block(f), utf8('$id/$i'));
        if (data.isEmpty) {
          if (await f.position() != await f.length()) {
            throw const FormatException('extra data');
          }
          break;
        }
        if (data.length < 7 || data[4] > 3 || data[5] > 1) {
          throw const FormatException('invalid frame');
        }
        yield (
          ms: readU32(data, 0),
          source: data[4],
          video: data[5] == 1,
          bytes: Uint8List.sublistView(data, 6),
        );
      }
    } finally {
      await f.close();
    }
  }
}

class RecordingWriter {
  RecordingWriter._(this._vault, this._out, this._tmp, this._file, this.id);
  final Vault _vault;
  final RandomAccessFile _out;
  final File _tmp, _file;
  final String id;
  final _clock = Stopwatch()..start();
  Future<void> _tail = Future.value();
  int _index = 0, _queued = 0, _size = 0;
  bool _closed = false;
  Object? _error;
  Future<void> _write(Uint8List data) async {
    final sealed = await _vault.seal(data, utf8('$id/${_index++}'));
    await _out.writeFrom(u32(sealed.length));
    await _out.writeFrom(sealed);
  }

  void add(int source, bool video, Uint8List bytes) {
    if (_closed ||
        _error != null ||
        _queued >= 64 ||
        bytes.isEmpty ||
        bytes.length > 60000 ||
        _size > 512 * 1024 * 1024 ||
        _clock.elapsed.inHours >= 4) {
      throw StateError('recording unavailable');
    }
    _queued++;
    _size += bytes.length;
    final data = concat([
      u32(_clock.elapsedMilliseconds),
      Uint8List.fromList([source, video ? 1 : 0]),
      bytes,
    ]);
    _tail = _tail.then((_) async {
      try {
        if (_error == null) await _write(data);
      } catch (e) {
        _error = e;
      } finally {
        _queued--;
      }
    });
  }

  Future<void> finish() async {
    if (_closed) return;
    _closed = true;
    try {
      try {
        await _tail;
        if (_error != null) throw _error!;
        await _write(Uint8List(0));
        await _out.flush();
      } finally {
        await _out.close();
      }
      if (_index > 1) {
        await _tmp.rename(_file.path);
      } else {
        await _tmp.delete();
      }
    } catch (_) {
      if (await _tmp.exists()) await _tmp.delete();
      rethrow;
    }
  }
}
