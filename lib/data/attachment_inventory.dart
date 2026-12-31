part of 'app_database.dart';

/// No captions, message text, transfer credentials, thumbnails or paths.
typedef AttachmentInfo = ({
  String peer, String id, String kind, String name, int size, int ts,
  bool incoming, bool repeated, String? blob, String transfer,
});

// Use one total order for local trimming, merged results and page cursors.
// Message IDs are unique across the store, including equal timestamps.
int compareFilePosition(int ts, String id, int otherTs, String otherId,
    {required bool oldestFirst}) {
  final time = oldestFirst ? ts.compareTo(otherTs) : otherTs.compareTo(ts);
  return time == 0 ? id.compareTo(otherId) : time;
}

typedef _Position = ({String peer, String id, int value});

/// Retain the next segment of opaque IDs, even when the gallery is larger
/// than memory allows. The last visible ID is the next segment's cursor.
/// No file names, thumbnails or decrypted rows live in this index.
class AttachmentOrder {
  AttachmentOrder({this.largestFirst = false, this.oldestFirst = false, this.base = 0});
  final bool largestFirst, oldestFirst;
  final int base;
  static const capacity = 32768;
  static const segment = capacity ~/ 96 * 96;
  final _keys = <_Position>[];
  int _seen = 0;

  int _compare(_Position a, _Position b) =>
      compareFilePosition(a.value, a.id, b.value, b.id,
          oldestFirst: !largestFirst && oldestFirst);

  // A bounded max-heap retains the best positions even when a late chat
  // contains all of the largest files. Small galleries skip heap creation.
  void _down(int index) {
    final key = _keys[index];
    while (index * 2 + 1 < _keys.length) {
      var child = index * 2 + 1;
      if (child + 1 < _keys.length && _compare(_keys[child + 1], _keys[child]) > 0) {
        child++;
      }
      if (_compare(key, _keys[child]) >= 0) break;
      _keys[index] = _keys[child];
      index = child;
    }
    _keys[index] = key;
  }

  void add(AttachmentInfo item) {
    _seen++;
    final key = (peer: item.peer, id: item.id, value: largestFirst ? item.size : item.ts);
    if (_keys.length < segment) {
      _keys.add(key);
      return;
    }
    if (_seen == segment + 1) {
      for (var n = _keys.length ~/ 2 - 1; n >= 0; n--) {
        _down(n);
      }
    }
    if (_compare(key, _keys.first) < 0) {
      _keys[0] = key;
      _down(0);
    }
  }

  bool finish(int matches) {
    if (_seen != matches) return false;
    _keys.sort(_compare);
    return true;
  }

  bool covers(int start) => start >= base && start < base + _keys.length;

  Map<String, List<String>> page(int start, int count) {
    final byPeer = <String, List<String>>{};
    if (!covers(start)) return byPeer;
    for (final item in _keys.skip(start - base).take(count)) {
      (byPeer[item.peer] ??= []).add(item.id);
    }
    return byPeer;
  }
}

/// Bounded, ordered results for a single conversation or a merged gallery.
/// Keep the same total order as the page cursor, including size ties.
class AttachmentWindow {
  AttachmentWindow(this.limit, {bool largestFirst = false, bool oldestFirst = false})
      : _items = SplayTreeSet<AttachmentInfo>((a, b) => compareFilePosition(
          largestFirst ? a.size : a.ts, a.id, largestFirst ? b.size : b.ts, b.id,
          oldestFirst: !largestFirst && oldestFirst));

  final int limit;
  final SplayTreeSet<AttachmentInfo> _items;

  void add(AttachmentInfo item) {
    if (limit <= 0) return;
    _items.add(item);
    if (_items.length > limit) _items.remove(_items.last);
  }

  List<AttachmentInfo> get ordered => _items.toList(growable: false);
}

class FileSummary {
  int count = 0, bytes = 0, sent = 0, received = 0, repeated = 0;
  int matches = 0;
  final recent = <AttachmentInfo>[];
}

// Small galleries need no scratch file. Beyond this limit Android indexes
// exact membership in bounded batches. Never use a probabilistic filter for
// duplicate accounting, and never keep a scan alive across cancellation.
class _GallerySeen {
  factory _GallerySeen(RawStore raw) {
    final mesh = raw is NativeRawStore ? raw._mesh : null;
    return _GallerySeen._(mesh is MeshBridge ? mesh : null);
  }

  _GallerySeen._(this._bridge);
  final MeshBridge? _bridge;
  final _local = <String>{};
  String? _token;
  bool _fallback = false;
  static const capacity = 1152;

  Future<List<bool>> mark(List<String> ids) async {
    final bridge = _bridge;
    if (bridge == null || _fallback || (_token == null && _local.length + ids.length <= capacity)) {
      return [for (final id in ids) !_local.add(id)];
    }
    if (_token == null) {
      final token = _token = hex(random(16));
      try {
        final batch = <String>[];
        var start = true;
        for (final id in _local) {
          batch.add(id);
          if (batch.length == _refBatch) {
            await bridge.dbGallerySeen(token, batch, start: start);
            batch.clear();
            start = false;
          }
        }
        if (batch.isNotEmpty) await bridge.dbGallerySeen(token, batch, start: start);
        final result = await bridge.dbGallerySeen(token, ids);
        _local.clear();
        return result;
      } catch (_) {
        // If Android cannot allocate scratch space, the exact in-memory
        // set still contains every ID. Preserve the existing gallery path.
        await close();
        _token = null;
        _fallback = true;
        return [for (final id in ids) !_local.add(id)];
      }
    }
    return bridge.dbGallerySeen(_token!, ids);
  }

  Future<void> close() async {
    final token = _token;
    if (token == null) return;
    try {
      await _bridge!.dbGalleryClose(token);
    } catch (_) {
      // Engine teardown also releases session-local temporary databases.
    }
  }
}

extension AttachmentInventory on Db {
  // Availability and transfer markers can change without rewriting the
  // message. Never reuse positions from the missing filter across that change.
  int galleryRevision(String? transfer) =>
      transfer == 'missing' ? _catalogRevision + _cleanupEpoch : _catalogRevision;

  Stream<List<_GalleryFile>> _indexedPage(
      String peer, List<String> ids, bool Function() current) async* {
    for (var start = 0; start < ids.length; start += _galleryBatch) {
      if (!current()) return;
      final batch = ids.skip(start).take(_galleryBatch).toList();
      final rows = await Future.wait(batch.map((id) => get('messages', id)));
      if (!current()) return;
      final files = <_GalleryFile>[];
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        if (row is! HistoryRow || row['id'] != batch[i] || row['chatId'] != peer) continue;
        final file = _GalleryFile.project(row);
        if (file != null) files.add(file);
      }
      yield files;
    }
  }

  /// One explicit scan. No persistent plaintext index. Keep only the newest
  /// matching items and skip recalled or locally hidden records.
  Future<FileSummary?> fileSummary(
    String peer, {
    required bool Function() current,
    required bool Function(String id) hidden,
    String query = '',
    String? kind,
    int limit = 60,
    AttachmentWindow? merged,
    AttachmentOrder? order,
    List<String>? pageIds,
    Future<void> Function(AttachmentInfo)? visit,
    (int, String)? after,
    int minBytes = 0,
    int since = 0,
    String? transfer,
    bool oldestFirst = false,
    bool largestFirst = false,
  }) async {
    final result = FileSummary();
    final missingOnly = transfer == 'missing';
    final blobs = _GallerySeen(_raw);
    final terms = query.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final window = AttachmentWindow(limit, largestFirst: largestFirst, oldestFirst: oldestFirst);
    if (!current()) return null;
    final pages = pageIds == null ? _filePages(peer, current)
        : _indexedPage(peer, pageIds, current);
    try {
      await for (final page in pages) {
        if (!current()) return null;
        final visible = <_GalleryFile>[];
        for (final file in page) {
          final id = file.id;
          if ((!missingOnly && file.missing) || deleting.contains(id) || hidden(id)) continue;
          final stored = file.blob;
          if (missingOnly) {
            // A blob may have been restored without a message rewrite.
            if (!file.recoverable || stored == null || await has('blobs', stored) ||
                await has('transfers', 'send/$id') || await has('transfers', 'xf219/$id') ||
                await has('kv', 'outbox/$id')) {
              continue;
            }
            if (!current()) return null;
            if (deleting.contains(id) || hidden(id)) continue;
          }
          visible.add(file);
        }
        final refs = [for (final file in visible) ?file.blob];
        final flags = refs.isEmpty ? const <bool>[] : await blobs.mark(refs);
        if (!current()) return null;
        var index = 0;
        for (final file in visible) {
          final id = file.id;
          final stored = file.blob;
          final size = file.size;
          final duplicate = stored != null && flags[index++];
          if (deleting.contains(id) || hidden(id)) continue;
          final incoming = file.incoming;
          result.count++;
          if (duplicate) {
            result.repeated++;
          } else {
            result.bytes += size;
          }
          if (incoming) {
            result.received += size;
          } else {
            result.sent += size;
          }
          final timestamp = file.ts;
          final type = file.kind;
          final phase = missingOnly ? 'missing' : file.phase;
          if (timestamp < since || size < minBytes ||
              (transfer != null && phase != transfer) ||
              (kind != null && kind != type)) {
            continue;
          }
          if (after != null && compareFilePosition(largestFirst ? size : timestamp, id,
              after.$1, after.$2, oldestFirst: !largestFirst && oldestFirst) <= 0) {
            continue;
          }
          final name = file.name;
          if (terms.isNotEmpty && !terms.every(name.toLowerCase().contains)) continue;
          result.matches++;
          final AttachmentInfo item = (peer: peer, id: id, kind: type, name: name,
              size: size, ts: timestamp, transfer: phase,
              incoming: incoming, repeated: duplicate, blob: stored);
          if (visit != null) {
            if (!current()) return null;
            await visit(item);
          }
          // Merge directly into a single bounded catalog across conversations.
          // A late chat can contribute the whole top page, even if prior
          // conversations have already filled the window.
          order?.add(item);
          merged?.add(item);
          window.add(item);
        }
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      await blobs.close();
    }
    if (!current()) return null;
    result.recent.addAll(window.ordered);
    return result;
  }
}
