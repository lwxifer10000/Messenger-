part of 'app_database.dart';

/// No password, archive path or attachment plaintext is kept while the user
/// decides whether to add these authenticated attachments.
class AttachmentRecovery {
  AttachmentRecovery._(this._db, this._epoch, this.file, this.ts, this._sealed, this._revision);
  final Db _db;
  final int _epoch, ts;
  final LocalAttachment file;
  final Uint8List _sealed, _revision;
  bool _closed = false;
  bool get current => !_closed && _epoch == _db._cleanupEpoch;
  void discard() {
    _closed = true;
    _sealed.fillRange(0, _sealed.length, 0);
  }

  // The JSON bridge copies ciphertext. Keep each batch within one inline
  // payload's budget and cap the number of accompanying message revisions.
  static const maxFiles = 32, maxBytes = 20 * 1024 * 1024;
  static bool selectable(List<LocalAttachment> files) {
    if (files.isEmpty || files.length > maxFiles) return false;
    final ids = <String>{}, blobs = <String>{};
    var remaining = maxBytes;
    for (final file in files) {
      if (file.id.isEmpty || file.peer.isEmpty || file.blob.isEmpty ||
          !ids.add(file.id) || !blobs.add(file.blob) ||
          file.size <= 0 || file.size > remaining) {
        return false;
      }
      remaining -= file.size;
    }
    return true;
  }
}

extension RecoverLocalAttachment on Db {
  /// Only completed local attachments with a missing payload may be added.
  /// The message and the current account must already exist.
  Future<HistoryRow?> recoveryRequest(LocalAttachment file,
      {required bool Function() current}) => _recoveryRequest(file, null, current);

  Future<HistoryRow?> _recoveryRequest(LocalAttachment file, Uint8List? revision,
      bool Function() current) async {
    if (!current() || !AttachmentRecovery.selectable([file]) ||
        deleting.contains(file.id) || !_settled) {
      return null;
    }
    final row = await _completed(file, allowMissing: true, revision: revision);
    if (row == null || !current() || row['ts'] is! int ||
        await has('blobs', file.blob) || !current()) {
      return null;
    }
    final att = row['att'] as Map;
    if (att['kind'] is! String) return null;
    return {
      'id': file.id, 'peer': file.peer, 'blob': file.blob, 'size': file.size,
      'from': row['from'], 'kind': att['kind'], 'ts': row['ts'],
    };
  }

  /// Android has checked the archive and matched its identity and original
  /// message. Require the exact active vault key and blob ID as well.
  Future<AttachmentRecovery?> reviewRecovery(LocalAttachment file,
      HistoryRow request, Uint8List sealed, {required bool Function() current}) async {
    final epoch = _cleanupEpoch;
    bool valid() => current() && epoch == _cleanupEpoch && _settled;
    if (!valid() || sealed.length != file.size + 28) return null;
    final revision = await _raw.get('messages', file.id);
    if (!valid() || revision == null) return null;
    final match = await _recoveryRequest(file, revision, valid);
    if (match == null || !match.keys.every((key) => match[key] == request[key]) || !valid()) {
      return null;
    }
    final candidate = Uint8List.fromList(sealed);
    final bytes = await _vault.open(candidate, _aad('blobs', file.blob));
    try {
      if (!valid() || bytes.length != file.size) return null;
      return AttachmentRecovery._(this, epoch, file, match['ts'] as int, candidate, revision);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// One archive verification for the whole selection. Missing archive entries
  /// may be omitted from the review, but a malformed response or a failed
  /// authentication of any returned file invalidates the entire review.
  Future<List<AttachmentRecovery>> reviewSelection(List<LocalAttachment> selection, {
    required bool Function() current,
    required Future<HistoryRow> Function(HistoryRow request) inspect,
  }) async {
    if (!current() || !AttachmentRecovery.selectable(selection)) return const [];
    final files = List<LocalAttachment>.of(selection);
    final requests = <String, HistoryRow>{};
    for (final file in files) {
      final match = await recoveryRequest(file, current: current);
      if (match == null || !current()) return const [];
      requests[file.id] = match;
    }
    final single = files.length == 1;
    final report = await inspect(single ? requests.values.single : {'files': requests.values.toList()});
    if (!current() || report['verified'] != true || report.containsKey('trial')) return const [];
    final payloads = single ? {files.single.id: report['sealedBlob']} : report['sealedBlobs'];
    if (payloads is! Map || payloads.isEmpty || !payloads.keys.every(requests.containsKey)) {
      return const [];
    }
    final plans = <AttachmentRecovery>[];
    var reviewed = false;
    try {
      // Authenticate sequentially so there is at most one plaintext in flight.
      for (final file in files) {
        if (!payloads.containsKey(file.id)) continue;
        final encoded = payloads[file.id];
        if (!current() || encoded is! String || encoded.length > ((file.size + 30) ~/ 3) * 4) {
          return const [];
        }
        final sealed = unb64(encoded);
        try {
          final plan = await reviewRecovery(file, requests[file.id]!, sealed, current: current);
          if (plan == null) return const [];
          plans.add(plan);
        } finally {
          sealed.fillRange(0, sealed.length, 0);
        }
      }
      if (!current() || !plans.every((p) => p.current)) return const [];
      reviewed = true;
      return List.unmodifiable(plans);
    } finally {
      if (!reviewed) {
        for (final plan in plans) {
          plan.discard();
        }
      }
    }
  }

  Future<bool> restoreMissing(AttachmentRecovery plan,
      {required bool Function() current}) => restoreSelection([plan], current: current);

  /// Recheck privacy, reference ownership, pending transfers and availability
  /// immediately before committing. Never replace a racing download.
  Future<bool> restoreSelection(List<AttachmentRecovery> selection,
      {required bool Function() current}) async {
    final plans = List<AttachmentRecovery>.of(selection);
    if (!AttachmentRecovery.selectable([for (final p in plans) p.file])) return false;
    bool valid() => current() && plans.every((p) => p.current && identical(p._db, this) &&
        !deleting.contains(p.file.id));
    bool checking() => valid() && _settled;
    if (!checking()) return false;
    final blobs = {for (final p in plans) p.file.blob};
    final exclusive = await _exclusive(blobs, checking);
    if (exclusive == null || !exclusive.containsAll(blobs) || !checking()) return false;

    final writes = <RecoveryWrite>[];
    final updates = <String, HistoryRow>{};
    for (final plan in plans) {
      final file = plan.file;
      // Build the replacement only from the reviewed ciphertext.
      final row = await _completed(file, allowMissing: true, revision: plan._revision);
      if (row == null || !checking() || await has('blobs', file.blob) || !checking()) return false;
      Uint8List? message;
      if (row['attachmentMissing'] == true || row['duplicateRemoved'] == true) {
        row.remove('attachmentMissing');
        row.remove('duplicateRemoved');
        message = await _vault.seal(utf8(jsonEncode(row)), _aad('messages', file.id));
        updates[file.id] = row;
      }
      if (!checking()) return false;
      writes.add((id: file.id, peer: file.peer, key: file.blob, sealed: plan._sealed,
          expected: plan._revision, updated: message));
    }

    // _settled was checked synchronously. Reserve every message queue together
    // before yielding, so a later edit waits for this transaction as a unit.
    var inserted = false;
    late final Future<void> commit;
    commit = Future<void>.microtask(() async {
      if (!valid() || _writes.length != writes.length ||
          writes.any((row) => !identical(_writes[row.id], commit))) {
        return;
      }
      final raw = _raw;
      final bridge = raw is NativeRawStore ? raw._mesh : null;
      if (bridge is MeshBridge) {
        inserted = await bridge.dbRestoreBlobs(writes);
      } else if (raw is MemoryRawStore) {
        inserted = await raw._apply([
          for (final row in writes) ...[
            (store: 'messages', key: row.id, idx: row.peer,
                before: row.expected, after: row.updated ?? row.expected),
            (store: 'blobs', key: row.key, idx: null, before: null, after: row.sealed),
            (store: 'transfers', key: 'send/${row.id}', idx: null, before: null, after: null),
            (store: 'transfers', key: 'xf219/${row.id}', idx: null, before: null, after: null),
            (store: 'kv', key: 'outbox/${row.id}', idx: null, before: null, after: null),
          ],
        ]);
      }
      if (!inserted) return;
      _cleanupEpoch++;
      _catalogRevision++;
      for (final entry in updates.entries) {
        for (final notify in _readers) {
          notify(entry.key, entry.value);
        }
      }
    });
    for (final row in writes) {
      _writes[row.id] = commit;
    }
    try {
      await commit;
      return inserted;
    } finally {
      for (final row in writes) {
        if (identical(_writes[row.id], commit)) _writes.remove(row.id);
      }
    }
  }
}
