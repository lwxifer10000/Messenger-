part of 'app_database.dart';

/// No password, archive path or attachment plaintext is kept while the user
/// decides whether to add this individual, authenticated attachment.
class AttachmentRecovery {
  AttachmentRecovery._(this._db, this._epoch, this.file, this._sealed, this._revision);
  final Db _db;
  final int _epoch;
  final LocalAttachment file;
  final Uint8List _sealed, _revision;
  bool _closed = false;
  bool get current => !_closed && _epoch == _db._cleanupEpoch;
  void discard() {
    _closed = true;
    _sealed.fillRange(0, _sealed.length, 0);
  }
}

extension RecoverLocalAttachment on Db {
  /// Only completed local attachments with a missing payload may be added.
  /// The message and the current account must already exist.
  Future<HistoryRow?> recoveryRequest(LocalAttachment file,
      {required bool Function() current}) async {
    if (!current() || file.size <= 0 || file.size > 20971520 ||
        file.blob.isEmpty || deleting.contains(file.id) || !_settled) {
      return null;
    }
    final row = await _completed(file, allowMissing: true);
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
    final match = await recoveryRequest(file, current: valid);
    if (match == null || !match.keys.every((key) => match[key] == request[key]) || !valid()) {
      return null;
    }
    final candidate = Uint8List.fromList(sealed);
    final bytes = await _vault.open(candidate, _aad('blobs', file.blob));
    try {
      if (!valid() || bytes.length != file.size) return null;
      return AttachmentRecovery._(this, epoch, file, candidate, revision);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// Recheck privacy, reference ownership, pending transfers and availability
  /// immediately before committing. Never replace a racing download.
  Future<bool> restoreMissing(AttachmentRecovery plan,
      {required bool Function() current}) async {
    final file = plan.file;
    bool valid() => current() && plan.current && identical(plan._db, this) &&
        !deleting.contains(file.id);
    bool checking() => valid() && _settled;
    if (!checking()) return false;
    final exclusive = await _exclusive({file.blob}, checking);
    if (exclusive == null || !exclusive.contains(file.blob) || !checking()) return false;
    // Build the replacement from the reviewed ciphertext, never from a
    // different version read between validation and the atomic write.
    final row = await _completed(file, allowMissing: true, revision: plan._revision);
    if (row == null || !checking() || await has('blobs', file.blob)) return false;
    final marked = row['attachmentMissing'] == true || row['duplicateRemoved'] == true;
    Uint8List? message;
    if (marked) {
      row.remove('attachmentMissing');
      row.remove('duplicateRemoved');
      message = await _vault.seal(utf8(jsonEncode(row)), _aad('messages', file.id));
    }
    if (!checking()) return false;
    var inserted = false;
    await _ordered(file.id, () async {
      if (!valid() || _writes.length != 1) return;
      final own = _writes[file.id];
      if (await _raw.has('blobs', file.blob) || !valid() ||
          _writes.length != 1 || _writes[file.id] != own) {
        return;
      }
      final raw = _raw;
      final bridge = raw is NativeRawStore ? raw._mesh : null;
      if (bridge is MeshBridge) {
        inserted = await bridge.dbRestoreBlob(file.blob, plan._sealed,
            file.id, file.peer, plan._revision, message);
      } else if (raw is MemoryRawStore) {
        inserted = await raw._apply([
          (store: 'messages', key: file.id, idx: file.peer,
              before: plan._revision, after: message ?? plan._revision),
          (store: 'blobs', key: file.blob, idx: null, before: null, after: plan._sealed),
        ]);
      }
      if (!inserted) return;
      _cleanupEpoch++;
      _catalogRevision++;
      if (message != null) {
        for (final notify in _readers) {
          notify(file.id, row);
        }
      }
    });
    return inserted;
  }
}
