part of 'app_database.dart';

// A conversation has either a small legacy list, or a bounded header with a
// journal of recent inserts and immutable pages. Publish the header last.
// Rebuild large 220 lists from the authenticated history cursor, without
// moving a giant JSON array through the Android bridge.
const _refBatch = 192;
const _refBytes = 131072;

class _ReferenceList {
  _ReferenceList(this.db, this.peer, this.generation, this.count, this.journal);

  final Db db;
  final String peer;
  final String? generation;
  final int count;
  final List<String> journal;

  static List<String> _ids(Object? raw) {
    if (raw is! List || raw.length > _refBatch || raw.any((v) => v is! String) ||
        raw.toSet().length != raw.length) {
      throw const FormatException('invalid file references');
    }
    return raw.cast<String>();
  }

  static Future<_ReferenceList?> read(Db db, String peer) async {
    final key = db._catalogKey(peer);
    final raw = db._raw;
    final bridge = raw is NativeRawStore ? raw._mesh : null;
    final sealed = bridge is MeshBridge ? await bridge.dbGalleryHeader(key) : await raw.get('kv', key);
    if (sealed == null) return null;
    if (sealed.length > _refBytes) throw const FormatException('oversized file references');
    final value = jsonDecode(unutf8(await db._vault.open(sealed, db._aad('kv', key))));
    if (value is List) return _ReferenceList(db, peer, null, 0, _ids(value));
    if (value case {'v': 232, 'generation': final String id, 'count': final int n,
        'journal': final List pending} when n > _refBatch && RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) {
      return _ReferenceList(db, peer, id, n, _ids(pending));
    }
    throw const FormatException('unknown file references');
  }

  Object header(List<String> pending) => generation == null ? pending : {
    'v': 232, 'count': count, 'generation': generation, 'journal': pending,
  };

  String _key(String group, int n) => 'refs232/${db._galleryKey(peer, n)}/$group';

  Future<List<String>> _page(int start) async {
    final ids = _ids(await db.get(_galleryStore, _key(generation!, start)));
    if (ids.length != min(_refBatch, count - start)) {
      throw const FormatException('incomplete file references');
    }
    return ids;
  }

  // Check all page authentication tags before yielding any results. A damaged
  // index falls back to history without duplicating already emitted items.
  Future<void> check(bool Function() current) async {
    for (var n = 0; n < count && current(); n += _refBatch) {
      await _page(n);
    }
  }

  Stream<List<String>> pages(bool Function() current) async* {
    final additions = journal.toSet();
    for (var start = 0; start < count && current(); start += _refBatch) {
      final ids = await _page(start);
      additions.removeAll(ids);
      // Fill the last page before exposing any more IDs. This preserves
      // alignment of the 24-entry projection blocks across journal appends.
      if (ids.length < _refBatch && additions.isNotEmpty) {
        final tail = additions.take(_refBatch - ids.length).toList();
        additions.removeAll(tail);
        yield [...ids, ...tail];
      } else {
        yield ids;
      }
    }
    if (additions.isNotEmpty && current()) yield additions.toList();
  }

  void retain() {
    final gen = generation;
    if (gen != null) db._refReaders[gen] = (db._refReaders[gen] ?? 0) + 1;
  }

  Future<void> release() async {
    final gen = generation;
    if (gen == null) return;
    final readers = db._refReaders[gen]! - 1;
    if (readers > 0) {
      db._refReaders[gen] = readers;
      return;
    }
    db._refReaders.remove(gen);
    if (db._retiredRefs.remove(gen) != null) await retire();
  }

  Future<void> retire() async {
    final gen = generation;
    if (gen == null) return;
    if (db._refReaders.containsKey(gen)) {
      db._retiredRefs[gen] = count;
      return;
    }
    for (var start = 0; start < count; start += _refBatch) {
      try {
        await db.del(_galleryStore, _key(gen, start));
      } catch (_) {
        // Cleanup is optional. Generation names are never reused.
      }
    }
  }
}

class _ReferenceWriter {
  _ReferenceWriter(this.db, this.peer);
  final Db db;
  final String peer;
  final _pending = <String>[];
  late final _id = hex(random(16));
  int _saved = 0;
  bool _failed = false;
  bool _published = false;

  Future<void> _flush() async {
    final target = _ReferenceList(db, peer, _id, _saved, const []);
    final data = utf8(jsonEncode(_pending));
    if (data.length + 28 > _refBytes) throw const FormatException('reference page too large');
    await db.putBin(_galleryStore, target._key(_id, _saved), data);
    _saved += _pending.length;
    _pending.clear();
  }

  Future<void> append(Iterable<String> ids) async {
    if (_failed) return;
    try {
      for (final id in ids) {
        if (_pending.length == _refBatch) await _flush();
        _pending.add(id);
      }
    } catch (_) {
      _failed = true;
    }
  }

  Future<void> publish(_ReferenceList? previous, bool Function() current) async {
    if (_failed) throw StateError('incomplete file index');
    if (_saved > 0 && _pending.isNotEmpty) await _flush();
    if (!current()) return;
    final next = _ReferenceList(db, peer, _saved > 0 ? _id : null, _saved, _pending);
    await db.put('kv', db._catalogKey(peer), next.header(_pending));
    _published = true;
    await previous?.retire();
  }

  Future<void> discard() async {
    if (!_published && _saved > 0) {
      await _ReferenceList(db, peer, _id, _saved, const []).retire();
    }
  }
}
