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
    void trim() {
      result.recent.sort((a, b) => compareFilePosition(
          largestFirst ? a.size : a.ts, a.id, largestFirst ? b.size : b.ts, b.id,
          oldestFirst: !largestFirst && oldestFirst));
      if (result.recent.length > limit) result.recent.length = limit;
    }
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
        final name = att['name'] is String
            ? (att['name'] as String).split(RegExp(r'[/\\]')).last
                .replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'), '')
            : '';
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
        final label = name.toLowerCase();
        if (!terms.every(label.contains)) continue;
        if (after != null && compareFilePosition(largestFirst ? size : timestamp, id,
            after.$1, after.$2, oldestFirst: !largestFirst && oldestFirst) <= 0) {
          continue;
        }
        result.matches++;
        final AttachmentInfo item = (peer: peer, id: id, kind: type, name: name,
            size: size, ts: timestamp, transfer: phase,
            incoming: incoming, repeated: duplicate, blob: stored);
        if (visit != null) {
          if (!current()) return null;
          await visit(item);
        }
        if (limit > 0) result.recent.add(item);
      }
      if (result.recent.length > limit) trim();
      await Future<void>.delayed(Duration.zero);
    }
    if (!current()) return null;
    trim();
    return result;
  }
}
