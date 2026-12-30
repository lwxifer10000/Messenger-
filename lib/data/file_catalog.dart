part of 'app_database.dart';

// This encrypted reference list remains compatible with older profiles.
// The disposable projection pages are separate and do not enter backups.
extension FileCatalog on Db {
  String _catalogKey(String peer) => 'fileRefs220/$peer';

  Future<void> _addReference(String peer, String id) {
    final key = _catalogKey(peer);
    return _record('catalog', key, () async {
      try {
        final ids = await get('kv', key);
        if (ids is List && !ids.contains(id)) await put('kv', key, [...ids, id]);
      } catch (_) {
        // The derived catalog must not become a prerequisite for delivery.
        // Invalidate it before committing a message it could otherwise miss.
        await del('kv', key);
      }
    });
  }

  Stream<List<_GalleryFile>> _filePages(String peer, bool Function() current) async* {
    await Future.wait(_writes.values.toList());
    final revision = _catalogRevision;
    final key = _catalogKey(peer);
    Object? indexed;
    try {
      indexed = await get('kv', key);
    } catch (_) {
      // Only a complete scan of authenticated history can replace this cache.
      indexed = null;
    }
    if (!current()) return;
    final refs = <String>[];
    final pending = <_FileRecord>[];
    var offset = 0;
    bool writable() => current() && revision == _catalogRevision && _writes.isEmpty;

    // If a reference disappeared, compact the affected suffix from its
    // already verified projections. Keep at most one incomplete block.
    Future<void> append(List<_FileRecord> rows) async {
      for (final row in rows) {
        refs.add(row.id);
        pending.add(row);
        if (pending.length == _galleryBatch) {
          await _writeGalleryPage(peer, offset, pending, writable);
          offset += _galleryBatch;
          pending.clear();
        }
      }
    }

    if (indexed is List && indexed.every((v) => v is String) &&
        indexed.toSet().length == indexed.length) {
      for (var start = 0; start < indexed.length; start += _galleryBatch) {
        if (!current()) return;
        final ids = indexed.skip(start).take(_galleryBatch).cast<String>().toList();
        final cached = await _readGalleryPage(peer, start, ids, current);
        if (!current()) return;
        final rows = cached ?? await _resolveGalleryPage(peer, ids, current);
        if (!current()) return;
        if (cached != null && offset == start && pending.isEmpty) {
          refs.addAll(ids);
          offset += ids.length;
        } else {
          await append(rows);
        }
        yield rows.map((r) => r.file).whereType<_GalleryFile>().toList();
      }
    } else {
      final versions = <String, String>{};
      await for (final page in _pages(peer, fileVersions: versions)) {
        if (!current()) return;
        final rows = <_FileRecord>[
          for (final row in page)
            if (row['att'] is Map)
              (id: row['id'] as String, version: versions[row['id']]!,
                file: _GalleryFile.project(row)),
        ];
        if (rows.isEmpty) continue;
        await append(rows);
        yield rows.map((r) => r.file).whereType<_GalleryFile>().toList();
      }
      indexed = null;
    }
    if (pending.isNotEmpty) await _writeGalleryPage(peer, offset, pending, writable);
    final previous = indexed is List ? indexed.length : -1;
    if (previous == refs.length) return;
    // Never publish a partial index after cancellation or a racing insert.
    await _record('catalog', key, () async {
      if (!writable()) return;
      try {
        await put('kv', key, refs);
        // Release encrypted tail pages when the collection shrinks.
        final last = (refs.length + _galleryBatch - 1) ~/ _galleryBatch;
        for (var i = last * _galleryBatch; i < previous && writable(); i += _galleryBatch) {
          await del(_galleryStore, _galleryKey(peer, i));
        }
      } catch (_) {
        // Full history remains authoritative if cache storage is unavailable.
      }
    });
  }

  // Pre-219 transfers have no recovery marker. Build it before networking
  // starts. A restored profile must never address the old native file IDs.
  Future<void> migrateFileChecks(Iterable<String> peers, {required bool restored, bool Function()? stopped}) async {
    const marker = 'xfMigration220';
    if (!restored && await get('kv', marker) == true) return;
    for (final peer in peers.toSet()) {
      if (stopped?.call() == true) return;
      if (restored) await del('kv', _catalogKey(peer));
      await for (final page in _pages(peer)) {
        if (stopped?.call() == true) return;
        for (final row in page) {
          if (row['deliveryRoute'] != 'xftp' || row['xfDetached'] == true ||
              row['unsent'] == true || (!restored && !Db.tracksFile(row))) {
            continue;
          }
          final id = row['id'] as String;
          if (!deleting.contains(id)) await put('transfers', 'xf219/$id', true);
        }
      }
    }
    if (stopped?.call() == true) return;
    if (restored) await fileChecks(reset: true);
    await put('kv', marker, true);
  }
}
