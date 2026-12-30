part of 'app_database.dart';

// Encrypted references, never a second copy of file metadata. Stale IDs
// are harmless: every lookup rechecks the original row and its conversation.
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

  Stream<List<HistoryRow>> _filePages(String peer, bool Function() current) async* {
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
    final refs = <String>{};
    if (indexed is List && indexed.every((v) => v is String)) {
      for (var start = 0; start < indexed.length; start += 24) {
        if (!current()) return;
        final ids = indexed.skip(start).take(24).cast<String>().toList();
        final rows = await Future.wait(ids.map((id) => get('messages', id)));
        final valid = <HistoryRow>[
          for (var i = 0; i < rows.length; i++)
            if (rows[i] case HistoryRow row when row['id'] == ids[i] &&
                row['chatId'] == peer && row['att'] is Map) row,
        ];
        refs.addAll(valid.map((row) => row['id'] as String));
        yield valid;
      }
      if (refs.length == indexed.length) return;
    } else {
      await for (final page in _pages(peer)) {
        if (!current()) return;
        final files = page.where((r) => r['att'] is Map).toList();
        refs.addAll(files.map((r) => r['id'] as String));
        if (files.isNotEmpty) yield files;
      }
    }
    // Never publish a partial index after cancellation or a racing insert.
    await _record('catalog', key, () async {
      if (current() && revision == _catalogRevision && _writes.isEmpty) {
        await put('kv', key, refs.toList());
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
