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

extension AttachmentInventory on Db {
  Stream<List<HistoryRow>> _indexedPage(
      String peer, List<String> ids, bool Function() current) async* {
    for (var start = 0; start < ids.length; start += 24) {
      if (!current()) return;
      final batch = ids.skip(start).take(24).toList();
      final rows = await Future.wait(batch.map((id) => get('messages', id)));
      if (!current()) return;
      yield [
        for (var i = 0; i < rows.length; i++)
          if (rows[i] case HistoryRow row when row['id'] == batch[i] &&
              row['chatId'] == peer) row,
      ];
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
    final blobs = <String>{};
    final terms = query.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final window = AttachmentWindow(limit, largestFirst: largestFirst, oldestFirst: oldestFirst);
    final separators = RegExp(r'[/\\]');
    final unsafe = RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]');
    if (!current()) return null;
    final pages = pageIds == null ? _filePages(peer, current)
        : _indexedPage(peer, pageIds, current);
    await for (final page in pages) {
      if (!current()) return null;
      for (final row in page) {
        final id = row['id'] as String;
        final att = row['att'];
        if (row['unsent'] == true || row['from'] == 'system' ||
            (!missingOnly && row['attachmentMissing'] == true) || att is! Map ||
            row['reaction'] != null || deleting.contains(id) || hidden(id)) {
          continue;
        }
        final size = att['size'];
        if (size is! int || size <= 0) continue;
        final type = switch (att['kind']) {
          'image' => 'image', 'video' => 'video', 'audio' || 'voice' => 'audio',
          _ => 'file',
        };
        final blob = att['attId'];
        final stored = blob is String && blob.isNotEmpty ? blob : null;
        if (missingOnly) {
          if (stored == null || att['path'] != null || row['localFile'] != null ||
              row['localKey'] != null || row.keys.any((key) => key.startsWith('xf')) ||
              const {'sms', 'mms', 'xftp'}.contains(row['deliveryRoute']) ||
              !const {'received', 'delivered', 'read'}.contains(row['status']) ||
              await has('blobs', stored)) {
            continue;
          }
          if (!current()) return null;
          if (deleting.contains(id) || hidden(id)) continue;
        }
        final duplicate = stored != null && !blobs.add(stored);
        final incoming = row['from'] != 'me';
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
        final timestamp = (row['ts'] as num?)?.toInt() ?? 0;
        final status = row['status'];
        final phase = missingOnly ? 'missing' : row['xfFailed'] == true || status == 'failed' ||
            status == 'xftpFailed' ? 'failed' :
            row['xfSaved'] == true || status == 'xftpSent' ||
            status == 'delivered' || status == 'read' ||
            (incoming && stored != null && status == 'received')
                ? 'done' : 'other';
        if (timestamp < since || size < minBytes ||
            (transfer != null && phase != transfer) ||
            (kind != null && kind != type)) {
          continue;
        }
        if (after != null && compareFilePosition(largestFirst ? size : timestamp, id,
            after.$1, after.$2, oldestFirst: !largestFirst && oldestFirst) <= 0) {
          continue;
        }
        final name = att['name'] is String
            ? (att['name'] as String).split(separators).last.replaceAll(unsafe, '')
            : '';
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
    if (!current()) return null;
    result.recent.addAll(window.ordered);
    return result;
  }
}
