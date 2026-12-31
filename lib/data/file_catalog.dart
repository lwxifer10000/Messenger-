part of 'app_database.dart';

// This encrypted reference list remains compatible with older profiles.
// The disposable projection pages are separate and do not enter backups.
extension FileCatalog on Db {
  String _catalogKey(String peer) => 'fileRefs220/$peer';

  Future<void> _addReference(String peer, String id) {
    final key = _catalogKey(peer);
    return _record('catalog', key, () async {
      try {
        final refs = await _ReferenceList.read(this, peer);
        if (refs == null || refs.journal.contains(id)) return;
        final pending = [...refs.journal, id];
        if (pending.length <= _refBatch) {
          await put('kv', key, refs.header(pending));
          return;
        }
        // Merge small batches of new/updated IDs. Reading one header instead
        // of a chat-sized list keeps the delivery path independent of history.
        final writer = _ReferenceWriter(this, peer);
        try {
          final additions = pending.toSet();
          await for (final ids in refs.pages(() => true)) {
            additions.removeAll(ids);
            await writer.append(ids);
          }
          await writer.append(additions);
          await writer.publish(refs, () => true);
        } finally {
          await writer.discard();
        }
      } catch (_) {
        // If a write to this optional index fails, never leave a header
        // published that could conceal a newly committed attachment.
        await del('kv', key);
      }
    });
  }

  Stream<List<_GalleryFile>> _filePages(String peer, bool Function() current) async* {
    await Future.wait(_writes.values.toList());
    final revision = _catalogRevision;
    final key = _catalogKey(peer);
    _ReferenceList? loaded;
    await _record('catalog', key, () async {
      try {
        loaded = await _ReferenceList.read(this, peer);
        loaded?.retain();
      } catch (_) {
        // Only a complete scan of authenticated history can replace this cache.
      }
    });
    final previous = loaded;
    final pending = <_FileRecord>[];
    var offset = 0;
    bool writable() => current() && revision == _catalogRevision && _writes.isEmpty;

    Future<void> append(List<_FileRecord> rows) async {
      for (final row in rows) {
        pending.add(row);
        if (pending.length == _galleryBatch) {
          await _writeGalleryPage(peer, offset, pending, writable);
          offset += _galleryBatch;
          pending.clear();
        }
      }
    }

    _ReferenceWriter? writer;
    try {
      if (!current()) return;
      var indexed = previous;
      try {
        await indexed?.check(current);
      } catch (_) {
        indexed = null;
      }
      if (!current()) return;
      var oldCount = 0;
      if (indexed != null) {
        await for (final ids in indexed.pages(current)) {
          for (var n = 0; n < ids.length; n += _galleryBatch) {
            if (!current()) return;
            final batch = ids.skip(n).take(_galleryBatch).toList();
            final cached = await _readGalleryPage(peer, oldCount, batch, current);
            if (!current()) return;
            final rows = cached ?? await _resolveGalleryPage(peer, batch, current);
            if (!current()) return;
            // Do not rewrite references on a cache hit or an ordinary edit.
            // If an item was deleted, copy just the prefix seen so far, then
            // stream the compacted suffix into a new generation of pages.
            if (writer == null && rows.length != batch.length) {
              writer = _ReferenceWriter(this, peer);
              var prefix = oldCount;
              if (prefix > 0) {
                await for (final page in indexed.pages(current)) {
                  await writer.append(page.take(prefix));
                  prefix -= page.length;
                  if (prefix <= 0) break;
                }
              }
            }
            await writer?.append(rows.map((r) => r.id));
            if (cached != null && offset == oldCount && pending.isEmpty) {
              offset += rows.length;
            } else {
              await append(rows);
            }
            oldCount += batch.length;
            yield rows.map((r) => r.file).whereType<_GalleryFile>().toList();
          }
        }
      } else {
        writer = _ReferenceWriter(this, peer);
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
          await writer.append(rows.map((r) => r.id));
          await append(rows);
          yield rows.map((r) => r.file).whereType<_GalleryFile>().toList();
        }
      }
      if (pending.isNotEmpty) await _writeGalleryPage(peer, offset, pending, writable);
      final replacement = writer;
      if (replacement == null || !writable()) return;
      await _record('catalog', key, () async {
        if (!writable()) return;
        // A simultaneous scan may already have published a new generation.
        // Leave that header intact and discard only our own staged pages.
        try {
          final active = await _ReferenceList.read(this, peer);
          if (active?.generation != previous?.generation) return;
        } catch (_) {
          if (previous != null) return;
        }
        if (!writable()) return;
        try {
          await replacement.publish(previous, writable);
          final count = offset + pending.length;
          final last = (count + _galleryBatch - 1) ~/ _galleryBatch;
          for (var i = last * _galleryBatch; i < oldCount && writable(); i += _galleryBatch) {
            await del(_galleryStore, _galleryKey(peer, i));
          }
        } catch (_) {
          // A full disk must not prevent reading the original history.
        }
      });
    } finally {
      await writer?.discard();
      await previous?.release();
    }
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
