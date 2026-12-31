part of 'app_database.dart';

// All conditions refer to the exact encrypted revision. A null value means
// the key must be absent. Android performs these checks under the SQLite
// writer lock. The in-memory and file-backed stores publish one snapshot.
typedef _FileMutation = ({
  String store, String key, String? idx, Uint8List? before, Uint8List? after,
});

extension _MemoryFileTransaction on MemoryRawStore {
  Future<bool> _apply(List<_FileMutation> changes) async {
    for (final change in changes) {
      final current = _s(change.store)[change.key];
      final expected = change.before;
      if (expected == null ? current != null :
          current == null || current.idx != change.idx || !equal(current.value, expected)) {
        return false;
      }
    }
    void apply(_FileMutation item, Uint8List? bytes) {
      final entries = _s(item.store);
      if (bytes == null) {
        entries.remove(item.key);
      } else {
        entries[item.key] = (idx: item.idx, value: Uint8List.fromList(bytes));
      }
    }
    final applied = <(_FileMutation, Uint8List?)>[];
    for (final item in changes) {
      // Read-only preconditions (including absent transfer markers) are
      // checked above, but must never become writes or rollback targets.
      if (identical(item.before, item.after)) continue;
      apply(item, item.after);
      applied.add((item, _s(item.store)[item.key]?.value));
    }
    try {
      await changed();
      return true;
    } catch (_) {
      for (final (item, value) in applied) {
        // A later client may have saved a new value while changed() waited.
        if (identical(_s(item.store)[item.key]?.value, value)) {
          apply(item, item.before);
        }
      }
      rethrow;
    }
  }
}

/// A short-lived record used only to undo a cancelled, unsubmitted command.
/// An accepted or ambiguous SDK submission must never be rolled back.
class XftpReservation {
  XftpReservation._(this._db, this._id, this._peer, this._key,
      this._message, this._marker, this._previous, this._next);
  final Db _db;
  final String _id, _peer, _key;
  final Uint8List _message, _marker, _next;
  final Uint8List? _previous;

  Future<bool> _write({required bool undo}) {
    final raw = _db._raw;
    final bridge = raw is NativeRawStore ? raw._mesh : null;
    if (bridge is MeshBridge) {
      return bridge.dbXftpIntent(
        _id, _peer, _message, _marker, _key, _previous, _next, undo: undo,
      );
    }
    if (raw is! MemoryRawStore) throw UnsupportedError('atomic XFTP storage');
    return raw._apply([
      (store: 'messages', key: _id, idx: _peer,
          before: undo ? _message : null, after: undo ? null : _message),
      (store: 'transfers', key: 'xf219/$_id', idx: null,
          before: undo ? _marker : null, after: undo ? null : _marker),
      (store: 'kv', key: _key, idx: null,
          before: undo ? _next : _previous, after: undo ? _previous : _next),
    ]);
  }
}

extension DurableXftpIntent on Db {
  /// One decision for the outgoing message, pending SDK lookup and resume
  /// point. The derived file catalog may only contain extra, rechecked IDs.
  Future<XftpReservation?> stageXftpIntent(Map<String, Object?> row, String key,
      Map<String, Object?>? previous, Map<String, Object?> next,
      {required bool Function() current}) async {
    final id = row['id'] as String, peer = row['chatId'] as String;
    if (!current() || deleting.contains(id) || !key.startsWith('xftp229/') ||
        row['from'] != 'me' || row['status'] != 'xftpSending' ||
        row['xfPlan229'] != true || row['xfIntent'] is! String ||
        row['xfItem'] != null || row['xfFile'] != null || !Db.tracksFile(row)) {
      return null;
    }
    final body = utf8(jsonEncode(row));
    final att = row['att'];
    final reference = att is Map ? att['attId'] : null;
    XftpReservation? result;
    await _ordered(id, () => _record('kv', key, () async {
      final old = await _raw.get('kv', key);
      if ((old == null) != (previous == null)) return;
      if (old != null && previous != null) {
        final saved = jsonDecode(unutf8(await _vault.open(old, _aad('kv', key))));
        if (saved is! Map || previous.length != saved.length ||
            !previous.entries.every((e) => saved[e.key] == e.value)) {
          return;
        }
      }
      final entry = XftpReservation._(this, id, peer, key,
          await _vault.seal(body, _aad('messages', id)),
          await _vault.seal(utf8('true'), _aad('transfers', 'xf219/$id')), old,
          await _vault.seal(utf8(jsonEncode(next)), _aad('kv', key)));
      if (!current() || deleting.contains(id)) return;
      _catalogRevision++;
      await _addReference(peer, id);
      if (!current() || deleting.contains(id)) return;
      _cleanupEpoch++;
      if (!await entry._write(undo: false)) return;
      result = entry;
      if (_readers.isNotEmpty) {
        final stored = jsonDecode(unutf8(body)) as HistoryRow;
        for (final notify in _readers) {
          notify(id, stored);
        }
      }
    }), reference: reference is String ? reference : null);
    return result;
  }

  Future<bool> cancelXftpIntent(XftpReservation reservation) async {
    if (!identical(reservation._db, this)) return false;
    final id = reservation._id;
    var cancelled = false;
    await _ordered(id, () => _record('kv', reservation._key, () async {
      if (deleting.contains(id)) return;
      _cleanupEpoch++;
      if (!await reservation._write(undo: true)) return;
      cancelled = true;
      _catalogRevision++;
      for (final notify in _readers) {
        notify(id, null);
      }
    }));
    return cancelled;
  }
}
