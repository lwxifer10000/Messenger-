part of 'app_database.dart';

typedef LocalAttachment = ({String peer, String id, String blob, int size});
typedef DuplicateChoice = ({LocalAttachment copy, LocalAttachment keep});

bool _affectsCleanup(String store, String key) =>
    const {'messages', 'blobs', 'transfers', 'chunks'}.contains(store) ||
    (store == 'kv' && (key == 'pending' || key.startsWith('outbox/')));

/// A review is bound to the exact database and media snapshot shown to the
/// user. It never contains the message text or decrypted file contents.
class DuplicateReview {
  DuplicateReview._(this._db, this._epoch, List<DuplicateChoice> choices)
      : entries = List.unmodifiable(choices);
  final Db _db;
  final int _epoch;
  final List<DuplicateChoice> entries;
  int get bytes => entries.fold<int>(0, (n, item) => n + item.copy.size);
  bool get current => _db._cleanupEpoch == _epoch;
}

extension AttachmentCleanup on Db {
  bool get _settled => _writes.isEmpty &&
      !_records.keys.any((key) => _affectsCleanup(key.$1, key.$2));

  // Read every original record, including hidden conversations, revoked
  // messages and interrupted deletes. A search result or fileRefs cache
  // alone cannot establish that the selected blob is private to one row.
  Future<Set<String>?> _exclusive(Set<String> candidates, bool Function() current) async {
    final seen = <String>{};
    final repeated = <String>{};
    void visit(String id, Uint8List bytes) {
      try {
        final row = jsonDecode(unutf8(bytes));
        if (row is! HistoryRow || row['id'] != id) {
          throw const FormatException('invalid history');
        }
        final att = row['att'];
        final blob = att is Map ? att['attId'] : null;
        if (blob is String && candidates.contains(blob) && !seen.add(blob)) {
          repeated.add(blob);
        }
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    }

    final raw = _raw;
    final bridge = raw is NativeRawStore ? raw._mesh : null;
    if (bridge is MeshBridge) {
      // Avoid copying the entire history key list over the Android bridge.
      await for (final page in bridge.recoveryPages()) {
        for (var start = 0; start < page.length; start += 24) {
          if (!current()) return null;
          await Future.wait(page.skip(start).take(24).map((entry) async {
            final (id, encrypted) = entry;
            visit(id, await _vault.open(encrypted, _aad('messages', id)));
          }));
        }
        if (!current()) return null;
      }
    } else {
      final keys = await raw.keys('messages');
      for (var start = 0; start < keys.length; start += 24) {
        if (!current()) return null;
        await Future.wait(keys.skip(start).take(24).map((id) async {
          final bytes = await getBin('messages', id);
          if (bytes == null) throw const FormatException('missing history');
          visit(id, bytes);
        }));
        await Future<void>.delayed(Duration.zero);
      }
    }
    return current() ? seen.difference(repeated) : null;
  }

  Future<HistoryRow?> _completed(LocalAttachment file,
      {bool allowMissing = false, Uint8List? revision}) async {
    final row = revision == null
        ? await get('messages', file.id)
        : jsonDecode(unutf8(await _vault.open(revision, _aad('messages', file.id))));
    if (row is! HistoryRow || row['id'] != file.id || row['chatId'] != file.peer ||
        row['from'] is! String || row['from'] == 'system' || row['unsent'] == true ||
        (!allowMissing && row['attachmentMissing'] == true) || row['reaction'] != null ||
        row['localFile'] != null || row['localKey'] != null ||
        row.keys.any((key) => key.startsWith('xf')) ||
        const {'xftp', 'sms', 'mms'}.contains(row['deliveryRoute']) ||
        row['manualRetryOnly'] == true || row['retryPaused'] == true ||
        (row['from'] == 'me' ? !const {'delivered', 'read'}.contains(row['status'])
            : row['status'] != 'received')) {
      return null;
    }
    final att = row['att'], pending = row['undelivered'];
    if (att is! Map || att['attId'] != file.blob || att['size'] != file.size ||
        att['path'] != null || att['bytes'] != null ||
        (pending != null && (pending is! List || pending.isNotEmpty)) ||
        await has('kv', 'outbox/${file.id}') ||
        await has('transfers', 'send/${file.id}') ||
        await has('transfers', 'xf219/${file.id}') ||
        (await keysByPrefix('chunks', file.blob)).isNotEmpty) {
      return null;
    }
    return row;
  }

  Future<HistoryRow?> _verify(DuplicateChoice pair, bool Function() current) async {
    if (!current()) return null;
    final row = await _completed(pair.copy);
    if (row == null || !current() || await _completed(pair.keep) == null ||
        !current()) {
      return null;
    }
    final first = await getBin('blobs', pair.keep.blob);
    if (!current() || first == null || first.length != pair.keep.size) return null;
    final second = await getBin('blobs', pair.copy.blob);
    return current() && second != null && equal(first, second) ? row : null;
  }

  Future<DuplicateReview?> reviewDuplicates(
    List<DuplicateChoice> proposed, {
    required bool Function() current,
    required bool Function(LocalAttachment) available,
  }) async {
    final epoch = _cleanupEpoch;
    bool valid() => current() && _cleanupEpoch == epoch && _settled;
    if (!valid()) return null;
    final protected = proposed.map((item) => item.keep.blob).toSet();
    final selected = <String>{};
    final pairs = proposed.where((item) =>
        item.copy.id != item.keep.id && item.copy.blob.isNotEmpty &&
        item.keep.blob.isNotEmpty && item.copy.size == item.keep.size &&
        item.copy.size > 0 && item.copy.size <= 20971520 &&
        !protected.contains(item.copy.blob) && selected.add(item.copy.blob) &&
        available(item.copy) && available(item.keep)).toList();
    final safe = <DuplicateChoice>[];
    if (pairs.isNotEmpty) {
      final exclusive = await _exclusive(selected, valid);
      if (exclusive == null) return null;
      for (final item in pairs) {
        if (!valid()) return null;
        if (!exclusive.contains(item.copy.blob)) continue;
        bool usable() => valid() && available(item.copy) && available(item.keep);
        if (await _verify(item, usable) != null && usable()) safe.add(item);
      }
    }
    return valid() ? DuplicateReview._(this, epoch, safe) : null;
  }

  /// Only the entries from the explicit review are eligible. Reauthenticate
  /// both files now. Any intervening write invalidates the reference count.
  Future<void> removeReviewedCopies(
    DuplicateReview review, {
    required bool Function() current,
    required bool Function(LocalAttachment) available,
    required void Function(LocalAttachment) removed,
  }) async {
    if (!identical(review._db, this)) return;
    var epoch = review._epoch;
    for (final pair in review.entries) {
      final copy = pair.copy;
      bool valid() => current() && _cleanupEpoch == epoch &&
          available(copy) && available(pair.keep);
      if (!valid() || !_settled) return;
      final row = await _verify(pair, valid);
      if (row == null || !valid() || !_settled) return;
      // Preserve text, captions, receipts and the rest of the history.
      // Write the unavailable marker first. A failed delete must leave the
      // original message readable, and must not overwrite a queued edit.
      final previous = await _raw.get('messages', copy.id);
      if (previous == null || !valid()) return;
      row['attachmentMissing'] = true;
      row['duplicateRemoved'] = true;
      final sealed = await _vault.seal(utf8(jsonEncode(row)), _aad('messages', copy.id));
      if (!valid() || !_settled) return;
      var committed = false;
      await _ordered(copy.id, () async {
        if (!valid() || _writes.length != 1) return;
        final own = _writes[copy.id];
        await _raw.put('messages', copy.id, sealed, idx: copy.peer);
        try {
          if (!valid() || _writes.length != 1 || _writes[copy.id] != own) return;
          await _raw.del('blobs', copy.blob);
          committed = true;
        } finally {
          if (!committed) {
            await _raw.put('messages', copy.id, previous, idx: copy.peer);
          }
        }
        _catalogRevision++;
        _cleanupEpoch++;
        for (final notify in _readers) {
          notify(copy.id, row);
        }
        removed(copy);
      });
      if (!committed) return;
      epoch++;
    }
  }
}
