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
    Future<void> Function(AttachmentInfo)? visit,
    (int, String)? after,
    int minBytes = 0,
    int since = 0,
    String? transfer,
    bool oldestFirst = false,
    bool largestFirst = false,
  }) async {
    final result = FileSummary();
    final blobs = <String>{};
    final terms = query.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final window = AttachmentWindow(limit, largestFirst: largestFirst, oldestFirst: oldestFirst);
    final separators = RegExp(r'[/\\]');
    final unsafe = RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]');
    if (!current()) return null;
    await for (final page in _filePages(peer, current)) {
      if (!current()) return null;
      for (final row in page) {
        final id = row['id'] as String;
        final att = row['att'];
        if (row['unsent'] == true || row['from'] == 'system' ||
            row['attachmentMissing'] == true || att is! Map ||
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
        final phase = row['xfFailed'] == true || status == 'failed' ||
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
