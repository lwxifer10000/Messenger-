part of 'app_database.dart';

typedef HistoryRow = Map<String, Object?>;

/// Most rows have no reply, reaction or active transfer. Keep those three
/// ordering fields only, including for edits that race the initial scan.
class _Ref {
  _Ref._(this.id, this.ts, this.sequence);
  factory _Ref(HistoryRow row, int sequence) {
    final id = row['id'] as String;
    final ts = row['ts'] is int ? row['ts'] as int : 0;
    final reaction = row['reaction'] is int ? row['reaction'] as int : null;
    final target = row['re'] is Map ? (row['re'] as Map)['mid'] as String? : null;
    final transfer = row['status'] == 'xftpSending' || row['status'] == 'xftpUnknown' ||
        row['xfReceiptPending'] == true || row['xfDownloading'] == true;
    if (reaction == null && target == null && !transfer) return _Ref._(id, ts, sequence);
    return _RelatedRef(id, ts, sequence, reaction, target,
        reaction == null ? null : row['from'] as String?, transfer);
  }
  final String id;
  final int ts;
  int sequence;
  String? get target => null;
  String? get sender => null;
  int? get reaction => null;
  bool get transfer => false;
}

class _RelatedRef extends _Ref {
  _RelatedRef(super.id, super.ts, super.sequence, this.reaction, this.target,
      this.sender, this.transfer) : super._();
  @override
  final int? reaction;
  @override
  final String? target;
  @override
  final String? sender;
  @override
  final bool transfer;
}

class HistorySlice {
  HistorySlice(this.rows, this.ids, this.earlier, this.later, this.through);
  final int through;
  final List<HistoryRow> rows;
  // Auxiliary rows (reactions, transfers and pins) never shift the boundaries.
  final Set<String> ids;
  final bool earlier, later;
}

/// One open conversation. Only the sort index lives for the lifetime of the
/// view. Timestamps never become plaintext SQLite columns. The initial scan
/// authenticates one native page at a time, then navigation uses point reads.
class HistoryCursor {
  HistoryCursor._(this._db, this.chatId);
  final Db _db;
  final String chatId;
  static const size = 80;
  final _refs = <String, _Ref>{};
  final _changed = <String, _Ref?>{};
  int _seq = 0;
  bool _scanning = true, _closed = false;
  List<_Ref>? _sorted;
  // Sparse indexes hold only IDs already in the encrypted history cursor.
  // Paging no longer walks unrelated messages for each 80-row window.
  final _transfers = <String>{};
  final _byTarget = <String, Set<String>>{};

  void _replace(String id, _Ref? next) {
    final old = _refs.remove(id);
    if (old == null && next == null) return;
    _sorted = null;
    if (old?.transfer == true) _transfers.remove(id);
    if (old != null && old.reaction != null && old.target != null) {
      final set = _byTarget[old.target];
      set?.remove(id);
      if (set?.isEmpty == true) _byTarget.remove(old.target);
    }
    if (next == null) return;
    _refs[id] = next;
    if (next.transfer) _transfers.add(id);
    if (next.reaction != null && next.target != null) {
      (_byTarget[next.target!] ??= <String>{}).add(id);
    }
  }

  int _position(List<_Ref> sorted, String? anchor) {
    final ref = _refs[anchor];
    if (ref == null) return -1;
    var lo = 0, hi = sorted.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_compare(sorted[mid], ref) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < sorted.length && sorted[lo].id == anchor ? lo : -1;
  }
  bool contains(String id) => _refs.containsKey(id);
  // A bulk read may populate the live list with old messages. Count only
  // inserts since the snapshot, including those still awaiting persistence.
  bool arrivedSince(String id, int through) =>
      (_refs[id]?.sequence ?? through) >= through;
  int get length => _refs.length;
  bool get closed => _closed;

  void _update(String id, HistoryRow? row) {
    if (_closed) return;
    if (_scanning) {
      _changed[id] = row != null && row['chatId'] == chatId ? _Ref(row, -1) : null;
      return;
    }
    if (row == null || _db.deleting.contains(id) || row['chatId'] != chatId) {
      _replace(id, null);
    } else {
      _replace(id, _Ref(row, _refs[id]?.sequence ?? _seq++));
    }
  }

  Future<void> _start(bool Function()? current) async {
    _db._readers.add(_update);
    try {
      await for (final page in _db._pages(chatId)) {
        if (_closed || current?.call() == false) {
          close();
          break;
        }
        for (final row in page) {
          final id = row['id'] as String;
          if (!_db.deleting.contains(id)) _replace(id, _Ref(row, _seq++));
        }
      }
    } catch (_) {
      close();
      rethrow;
    } finally {
      _scanning = false;
      // Preserve source order on equal timestamps even when the replacement
      // finishes after a concurrent insert, before the first page returns.
      if (!_closed) {
        _changed.forEach((id, ref) {
          if (ref != null) ref.sequence = _refs[id]?.sequence ?? _seq++;
          _replace(id, _db.deleting.contains(id) ? null : ref);
        });
      }
      _changed.clear();
    }
  }

  void close() {
    _closed = true;
    _db._readers.remove(_update);
    _changed.clear();
    _refs.clear();
    _byTarget.clear();
    _transfers.clear();
    _sorted = null;
  }

  int _compare(_Ref a, _Ref b) {
    final t = a.ts.compareTo(b.ts);
    if (t != 0) return t;
    return _db._nativePages == null
        ? a.sequence.compareTo(b.sequence)
        : a.id.compareTo(b.id);
  }

  Future<HistorySlice> read({
    String? before,
    String? after,
    String? around,
    Set<String> include = const {},
  }) async {
    if (_closed) throw StateError('closed');
    final through = _seq;
    final sorted = _sorted ??=
        (_refs.values
            .where((r) => r.reaction == null || r.target == null)
            .toList(growable: false)
          ..sort(_compare));
    final anchor = before ?? after ?? around;
    final pos = _position(sorted, anchor);
    final start =
        (pos < 0
                ? sorted.length - size
                : before != null
                ? pos - size + 12
                : after != null
                ? pos - 11
                : pos - size ~/ 2)
            .clamp(0, max(0, sorted.length - size))
            .toInt();
    final end = min(start + size, sorted.length);
    final ids = sorted.getRange(start, end).map((r) => r.id).toSet();
    final selected = {...ids, ...include};
    // A reply must display the local original, not an excerpt from its
    // sender. Load one level only and collapse old reaction revisions.
    final related = <String>{for (final id in selected) ?_refs[id]?.target};
    final reactions = <(String?, String?), _Ref>{};
    final refs = <_Ref>[];
    final candidates = {...selected, ...related, ..._transfers,
      for (final id in selected) ...?_byTarget[id]};
    for (final id in candidates) {
      final r = _refs[id];
      if (r == null) continue;
      if (r.transfer || selected.contains(r.id) || related.contains(r.id)) {
        refs.add(r);
      } else if (r.reaction != null && selected.contains(r.target)) {
        final key = (r.target, r.sender);
        final old = reactions[key];
        if (old == null ||
            r.reaction! > old.reaction! ||
            (r.reaction == old.reaction && _compare(r, old) < 0)) {
          reactions[key] = r;
        }
      }
    }
    refs
      ..addAll(reactions.values)
      ..sort(_compare);
    final rows = <HistoryRow>[];
    for (var i = 0; i < refs.length && !_closed; i += 12) {
      final batch = await Future.wait(
        refs.skip(i).take(12).map((r) async {
          final row = await _db.get('messages', r.id);
          if (row == null || !_refs.containsKey(r.id)) return null;
          return _db._checked(row, chatId, r.id);
        }),
      );
      rows.addAll(batch.whereType<HistoryRow>());
    }
    rows.removeWhere(
      (r) => !_refs.containsKey(r['id']) || _db.deleting.contains(r['id']),
    );
    ids.removeWhere((id) => !_refs.containsKey(id));
    return HistorySlice(rows, ids, start > 0, end < sorted.length, through);
  }

  /// Bound search results too, including for a match in every row.
  Future<List<HistoryRow>> matches(
    bool Function(HistoryRow) accept,
    int limit, {
    required bool Function() current,
  }) async {
    final hits = <HistoryRow>[];
    await for (final page in _db._pages(chatId)) {
      if (_closed || !current()) return [];
      hits.addAll(
        page.where((row) => !_db.deleting.contains(row['id']) && accept(row)),
      );
      if (hits.length > limit) {
        hits.removeWhere(
          (r) => !_refs.containsKey(r['id']) || _db.deleting.contains(r['id']),
        );
        hits.sort((a, b) => _compare(_refs[b['id']]!, _refs[a['id']]!));
        if (hits.length > limit) hits.length = limit;
      }
    }
    hits.removeWhere(
      (r) => !_refs.containsKey(r['id']) || _db.deleting.contains(r['id']),
    );
    hits.sort((a, b) => _compare(_refs[b['id']]!, _refs[a['id']]!));
    return hits;
  }
}
