part of 'app_database.dart';

// The encrypted page is bound to the conversation, ordered message IDs and
// every byte of the corresponding sealed records. Edits outside putMsg (e.g.
// an atomic XFTP rollback or recovery) invalidate it too. Fingerprints are
// recomputed from storage, never trusted from the cache or persisted in it.
const _galleryStore = 'gallery231';
const _galleryBatch = 24;
String _fileVersion(Uint8List bytes) => b64(sha256.convert(bytes).bytes);

typedef _FileRecord = ({String id, String version, _GalleryFile? file});

// An allow-list rather than copying the attachment or the message. Paths,
// captions, previews, local keys, native IDs and sender details never enter
// this projection. Revoked / system records get a null projection.
class _GalleryFile {
  const _GalleryFile(this.id, this.size, this.ts, this.name, this.kind,
      this.incoming, this.blob, this.phase, this.missing, this.recoverable);

  final String id, name, kind, phase;
  final int size, ts;
  final bool incoming, missing, recoverable;
  final String? blob;

  static final _separators = RegExp(r'[/\\]');
  static final _unsafe = RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]');

  static _GalleryFile? project(HistoryRow row) {
    final att = row['att'];
    if (att is! Map || row['unsent'] == true || row['from'] == 'system' ||
        row['reaction'] != null) {
      return null;
    }
    final size = att['size'];
    if (size is! int || size <= 0) return null;
    final type = switch (att['kind']) {
      'image' => 'image', 'video' => 'video', 'audio' || 'voice' => 'audio',
      _ => 'file',
    };
    final name = att['name'] is String
        ? (att['name'] as String).split(_separators).last.replaceAll(_unsafe, '')
        : '';
    final blob = att['attId'];
    final stored = blob is String && blob.isNotEmpty ? blob : null;
    final incoming = row['from'] != 'me';
    final status = row['status'];
    final phase = row['xfFailed'] == true || status == 'failed' ||
        status == 'xftpFailed' ? 'failed' :
        row['xfSaved'] == true || status == 'xftpSent' ||
        status == 'delivered' || status == 'read' ||
        (incoming && stored != null && status == 'received')
            ? 'done' : 'other';
    final pending = row['undelivered'];
    final recoverable = stored != null && att['path'] == null && att['bytes'] == null &&
        row['localFile'] == null && row['localKey'] == null &&
        row['manualRetryOnly'] != true && row['retryPaused'] != true &&
        (pending == null || pending is List && pending.isEmpty) &&
        !row.keys.any((key) => key.startsWith('xf')) &&
        !const {'sms', 'mms', 'xftp'}.contains(row['deliveryRoute']) &&
        const {'received', 'delivered', 'read'}.contains(status);
    return _GalleryFile(row['id'] as String, size, (row['ts'] as num?)?.toInt() ?? 0,
        name, type, incoming, stored, phase, row['attachmentMissing'] == true, recoverable);
  }

  List<Object?> encode() => [size, ts, name, kind, incoming, blob, phase, missing, recoverable];

  static _GalleryFile? decode(String id, Object? item) => switch (item) {
    null => null,
    [int size, int ts, String name, String kind, bool incoming, final blob,
      String phase, bool missing, bool recoverable] when size > 0 =>
        _GalleryFile(id, size, ts, name, kind, incoming, blob as String?, phase,
            missing, recoverable),
    _ => throw const FormatException('invalid gallery entry'),
  };
}

extension _GalleryIndex on Db {
  String _galleryKey(String peer, int offset) =>
      '${b64url(sha256.convert(utf8(peer)).bytes)}/$offset';

  Uint8List _galleryAad(String peer, int offset, Iterable<_FileRecord> records) =>
      utf8(jsonEncode([_galleryStore, peer, offset,
        for (final r in records) [r.id, r.version],
      ]));

  Future<List<_FileRecord>?> _readGalleryPage(
      String peer, int offset, List<String> ids, bool Function() current) async {
    try {
      final raw = _raw;
      final bridge = raw is NativeRawStore ? raw._mesh : null;
      final sealed = await raw.get(_galleryStore, _galleryKey(peer, offset));
      if (sealed == null || !current()) return null;
      final List<String> versions;
      if (bridge is MeshBridge) {
        versions = await bridge.dbFileVersions(peer, ids);
      } else if (raw is MemoryRawStore) {
        final messages = raw._s('messages');
        versions = [
          for (final id in ids)
            if (messages[id]?.idx == peer) _fileVersion(messages[id]!.value) else '',
        ];
      } else {
        return null;
      }
      if (!current() || versions.contains('')) return null;
      final aad = _galleryAad(peer, offset, [
        for (var i = 0; i < ids.length; i++) (id: ids[i], version: versions[i], file: null),
      ]);
      final data = jsonDecode(unutf8(await _vault.open(sealed, aad)));
      if (data is! List || data.length != ids.length) return null;
      return [
        for (var i = 0; i < ids.length; i++)
          (id: ids[i], version: versions[i], file: _GalleryFile.decode(ids[i], data[i])),
      ];
    } catch (_) {
      // Changed, unsupported or damaged pages are always disposable. Errors
      // reading the authoritative messages below are deliberately propagated.
      return null;
    }
  }

  Future<void> _writeGalleryPage(
      String peer, int offset, List<_FileRecord> page, bool Function() current) async {
    if (!current() || page.isEmpty) return;
    try {
      final key = _galleryKey(peer, offset);
      final data = utf8(jsonEncode([for (final item in page) item.file?.encode()]));
      if (data.length > 131072) return;
      final sealed = await _vault.seal(data, _galleryAad(peer, offset, page));
      if (current()) {
        await _record(_galleryStore, key, () => _raw.put(_galleryStore, key, sealed));
      }
    } catch (_) {
      // A full disk or a missing optional backend must not hide an attachment.
    }
  }

  Future<List<_FileRecord>> _resolveGalleryPage(
      String peer, List<String> ids, bool Function() current) async {
    final rows = <_FileRecord>[];
    for (var start = 0; start < ids.length; start += 8) {
      if (!current()) return [];
      final batch = await Future.wait(ids.skip(start).take(8).map((id) async {
        final sealed = await _raw.get('messages', id);
        if (sealed == null || !current()) return null;
        final row = jsonDecode(unutf8(await _vault.open(sealed, _aad('messages', id))));
        if (row is! HistoryRow || row['id'] != id || row['chatId'] != peer ||
            row['att'] is! Map) {
          return null;
        }
        return (id: id, version: _fileVersion(sealed), file: _GalleryFile.project(row));
      }));
      rows.addAll(batch.whereType<_FileRecord>());
    }
    return rows;
  }
}
