import 'dart:collection' show SplayTreeSet;
import 'dart:convert';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:crypto/crypto.dart' show sha256;
import 'dart:io';
import 'dart:math' show min, max;
import 'dart:typed_data';

import '../mesh/native_mesh_bridge.dart';
import '../util/byte_encoding.dart';
import '../util/document_name.dart';
import '../crypto/database_vault.dart';

part 'file_catalog.dart';
part 'catalog_pages.dart';
part 'gallery_index.dart';
part 'file_transactions.dart';
part 'history_cursor.dart';
part 'attachment_inventory.dart';
part 'attachment_cleanup.dart';
part 'attachment_recovery.dart';

abstract interface class RawStore {
  Future<void> put(String store, String key, Uint8List value, {String? idx});
  Future<Uint8List?> get(String store, String key);
  Future<void> del(String store, String key);
  Future<bool> has(String store, String key);
  Future<List<String>> keys(String store, {String? prefix});
  Future<List<(String, Uint8List)>> all(String store);
  Future<List<(String, Uint8List)>> byIdx(String idx);
  Future<void> close();
}

class NativeRawStore implements RawStore {
  NativeRawStore(this._mesh);

  final Mesh _mesh;

  PagedHistory? get pages =>
      _mesh is PagedHistory ? _mesh as PagedHistory : null;

  @override
  Future<void> put(String store, String key, Uint8List value, {String? idx}) =>
      _mesh.dbPut(store, key, idx, value);

  @override
  Future<Uint8List?> get(String store, String key) => _mesh.dbGet(store, key);

  @override
  Future<void> del(String store, String key) => _mesh.dbDel(store, key);

  @override
  Future<bool> has(String store, String key) => _mesh.dbHas(store, key);

  @override
  Future<List<String>> keys(String store, {String? prefix}) =>
      _mesh.dbKeys(store, prefix: prefix);

  @override
  Future<List<(String, Uint8List)>> all(String store) => _mesh.dbAll(store);

  @override
  Future<List<(String, Uint8List)>> byIdx(String idx) =>
      _mesh.dbByIdx('messages', idx);

  @override
  Future<void> close() async {}
}

class MemoryRawStore implements RawStore {
  final _rows = <String, Map<String, ({Uint8List value, String? idx})>>{};

  Map<String, ({Uint8List value, String? idx})> _s(String store) =>
      _rows.putIfAbsent(store, () => {});

  int get length => _rows.values.fold(0, (n, m) => n + m.length);

  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    _s(store)[key] = (value: Uint8List.fromList(value), idx: idx);
    await changed();
  }

  @override
  Future<Uint8List?> get(String store, String key) async {
    final v = _s(store)[key]?.value;
    return v == null ? null : Uint8List.fromList(v);
  }

  @override
  Future<void> del(String store, String key) async {
    _s(store).remove(key);
    await changed();
  }

  @override
  Future<bool> has(String store, String key) async =>
      _s(store).containsKey(key);

  @override
  Future<List<String>> keys(String store, {String? prefix}) async {
    final p = prefix == null || prefix.isEmpty ? null : '$prefix/';
    return (_s(store).keys.where((k) => p == null || k.startsWith(p)).toList())
      ..sort();
  }

  @override
  Future<List<(String, Uint8List)>> all(String store) async => [
    for (final k in await keys(store))
      (k, Uint8List.fromList(_s(store)[k]!.value)),
  ];

  @override
  Future<List<(String, Uint8List)>> byIdx(String idx) async => [
    for (final e in _s('messages').entries)
      if (e.value.idx == idx) (e.key, Uint8List.fromList(e.value.value)),
  ];

  @override
  Future<void> close() async {}

  Future<void> changed() async {}
}

class FileRawStore extends MemoryRawStore {
  FileRawStore._(this._file);

  final File _file;
  Future<void> _queue = Future.value();

  static Future<FileRawStore> open(File file) async {
    final s = FileRawStore._(file);
    if (await file.exists()) {
      final j = jsonDecode(await file.readAsString()) as Map;
      for (final se in j.entries) {
        for (final re in (se.value as Map).entries) {
          final r = re.value as Map;
          s._s(se.key as String)[re.key as String] = (
            value: unb64(r['v'] as String),
            idx: r['i'] as String?,
          );
        }
      }
    }
    return s;
  }

  @override
  Future<void> changed() {
    final snap = jsonEncode({
      for (final se in _rows.entries)
        if (se.value.isNotEmpty)
          se.key: {
            for (final re in se.value.entries)
              re.key: {'v': b64(re.value.value), 'i': ?re.value.idx},
          },
    });
    Future<void> save() async {
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(snap, flush: true);
      await tmp.rename(_file.path);
    }

    // Each caller observes its own error. The next complete snapshot may
    // succeed once space or permissions have been restored.
    return _queue = _queue.then((_) => save(), onError: (Object _) => save());
  }
}

class Db {
  Db(this._raw, this._vault);

  // Slot zero must still open maps saved before multi-area support.
  Uint8List _atlasContext(int slot) =>
      utf8(slot == 0 ? 'messenger:atlas:v1' : 'messenger:atlas:v1:$slot');
  Future<Uint8List> sealAtlas(Uint8List data, {int slot = 0}) =>
      _vault.seal(data, _atlasContext(slot));
  Future<Uint8List> openAtlas(Uint8List data, {int slot = 0}) =>
      _vault.open(data, _atlasContext(slot));

  final RawStore _raw;
  final Vault _vault;
  late final _RecoveryWrites _recovery = _RecoveryWrites.forStore(_raw);

  Uint8List _aad(String store, String key) => utf8('$store/$key');

  Future<void> putBin(
    String store,
    String key,
    Uint8List bytes, {
    String? idx,
  }) => _putBin(store, key, bytes, idx: idx);

  Future<void> _putBin(String store, String key, Uint8List bytes, {
    String? idx, bool orderedMessage = false,
  }) => _record(store, key, () async {
    await _raw.put(
      store,
      key,
      await _vault.seal(bytes, _aad(store, key)),
      idx: idx,
    );
  }, orderedMessage: orderedMessage);

  // Preserve the order of mutations before encryption starts. Distinct
  // records can still progress independently, including outbox markers.
  // Invalidate a pending cleanup if a blob, reference or transfer changes.
  int _cleanupEpoch = 0;
  final _records = <(String, String), Future<void>>{};
  Future<void> _record(String store, String key, Future<void> Function() task,
      {bool orderedMessage = false}) {
    final affects = _affectsCleanup(store, key);
    if (affects) _cleanupEpoch++;
    // putMsg has already registered the exact attachment reference. Treat any
    // raw message write conservatively because its contents may be opaque.
    final change = affects && !orderedMessage
        ? _recovery.start(store, key, opaque: store == 'messages') : null;
    final id = (store, key);
    final previous = _records[id];
    final next = previous == null
        ? Future<void>.sync(task)
        : previous.then((_) => task(), onError: (Object _) => task());
    _records[id] = next;
    return next.whenComplete(() {
      if (change != null) _recovery.finish(change);
      if (identical(_records[id], next)) _records.remove(id);
    });
  }

  Future<Uint8List?> getBin(String store, String key) async {
    final v = await _raw.get(store, key);
    return v == null ? null : _vault.open(v, _aad(store, key));
  }

  Future<void> put(String store, String key, Object? obj) =>
      putBin(store, key, utf8(jsonEncode(obj)));

  Future<Object?> get(String store, String key) async {
    if (store == 'messages' && deleting.contains(key)) return null;
    final b = await getBin(store, key);
    return b == null ? null : jsonDecode(unutf8(b));
  }

  Future<void> del(String store, String key) =>
      _record(store, key, () => _raw.del(store, key));

  Future<bool> has(String store, String key) => _raw.has(store, key);

  Future<bool> hasMsg(String id) => _raw.has('messages', id);

  Future<List<(String, Object?)>> all(String store) async => Future.wait([
    for (final (k, v) in await _raw.all(store))
      if (store != 'messages' || !deleting.contains(k))
        _vault.open(v, _aad(store, k)).then((b) => (k, jsonDecode(unutf8(b)))),
  ]);

  Future<List<String>> keysByPrefix(String store, String prefix) =>
      _raw.keys(store, prefix: prefix);

  // Keep the write order for each message even when vault operations finish
  // out of order. An index never contains the message or its recipient.
  int _catalogRevision = 0;
  final _refReaders = <String, int>{};
  final _retiredRefs = <String, int>{};
  int get catalogRevision => _catalogRevision;
  final _writes = <String, Future<void>>{};
  static const _prefix = 'outbox';
  Future<void> _ordered(String id, Future<void> Function() task, {String? reference}) {
    final change = _recovery.start('messages', id, reference: reference);
    final previous = _writes[id] ?? Future<void>.value();
    final next = previous.then((_) => task(), onError: (Object _) => task());
    _writes[id] = next;
    return next.whenComplete(() {
      _recovery.finish(change);
      if (identical(_writes[id], next)) _writes.remove(id);
    });
  }

  static bool retiredCopy(Map m) =>
      m['from'] == 'me' &&
      (const {'sms', 'mms'}.contains(m['deliveryRoute']) ||
          const {'smsSubmitted', 'smsUnknown'}.contains(m['status']));

  static bool tracksFile(Map m) =>
      !retiredCopy(m) && m['unsent'] != true &&
      m['deliveryRoute'] == 'xftp' && m['xfDetached'] != true &&
      (m['status'] == 'xftpSending' || m['status'] == 'xftpUnknown' ||
          m['xfDownloading'] == true || m['xfReceiptPending'] == true);

  // Only resume status checks for this installation. A restored native
  // item or lane number belongs to another device.
  Future<List<HistoryRow>> fileChecks({required bool reset}) async {
    await Future.wait(_writes.values.toList());
    final rows = <HistoryRow>[];
    for (final key in await keysByPrefix('transfers', 'xf219')) {
      final id = key.substring('xf219/'.length);
      final row = await get('messages', id);
      if (row is HistoryRow && row['id'] == id &&
          (tracksFile(row) || (reset && row['deliveryRoute'] == 'xftp'))) {
        if (reset) {
          // A later history load must not revive an old native item.
          row['xfDetached'] = true;
          for (final field in const [
            'xfLane', 'xfItem', 'xfFile', 'xfIntent', 'xfBefore', 'xfDownloading', 'xfReceiptPending',
          ]) {
            row.remove(field);
          }
          if (row['status'] == 'xftpSending') row['status'] = 'xftpUnknown';
          if (row['xfSaved'] != true && row['localFile'] == null) {
            row['attachmentMissing'] = true;
          }
          await putMsg(row);
        } else {
          rows.add(row);
        }
      } else {
        await del('transfers', key);
      }
    }
    return rows;
  }

  static bool isPendingMessage(Map m) =>
      m['from'] == 'me' &&
      m['unsent'] != true &&
      !retiredCopy(m) &&
      m['manualRetryOnly'] != true &&
      const {
        'encrypting',
        'sending',
        'out_of_range',
        'failed',
      }.contains(m['status']) &&
      m['undelivered'] is List &&
      (m['undelivered'] as List).isNotEmpty;

  // Encrypted references only. The original system message remains the
  // source of truth, so removing a conversation also removes its call rows.
  static const _callIndex = 'recentCallsV1';
  final _shownCalls = <String>{};
  final callRevision = ValueNotifier<int>(0);

  bool _fullCallIndex = false;
  bool get fullCallIndex => _fullCallIndex;

  Future<List<String>> _callIds() async {
    final ids = await get('kv', _callIndex);
    if (ids == null) return [];
    if (ids is! List) throw const FormatException('invalid call index');
    return ids.cast<String>().take(200).toList();
  }

  Future<void> _indexCall(String id) => _record('index', _callIndex, () async {
    final ids = await _callIds();
    if (!ids.contains(id)) {
      await put('kv', _callIndex, [id, ...ids.take(199)]);
    }
    callRevision.value++;
  });

  // The bounded index is the fast path. Older calls still live in the
  // encrypted conversation history, including after a legacy restore.
  Future<List<HistoryRow>> recentCalls({
    bool Function()? current,
    Iterable<String>? historyPeers,
    int limit = 200,
  }) async {
    final rows = <HistoryRow>[];
    void collect(Object? row, String id) {
      if (row is! HistoryRow ||
          row['id'] != id ||
          row['from'] != 'system' ||
          row['chatId'] is! String ||
          row['ts'] is! int ||
          (row['ts'] as int).abs() > 8640000000000000 ||
          deleting.contains(id)) {
        return;
      }
      final call = row['callRecord'];
      if (call is! Map ||
          !const {'in', 'out'}.contains(call['dir']) ||
          call['reason'] is! String ||
          call['ms'] is! int ||
          call['video'] is! bool) {
        return;
      }
      rows.add(row);
    }
    void trim() {
      rows.sort((a, b) {
        final time = (b['ts'] as int).compareTo(a['ts'] as int);
        return time != 0 ? time : (b['id'] as String).compareTo(a['id'] as String);
      });
      if (rows.length > limit) rows.length = limit;
    }
    final ids = await _callIds();
    if (current?.call() == false) return [];
    _fullCallIndex = ids.length == 200;
    _shownCalls
      ..clear()
      ..addAll(ids);
    for (var start = 0; start < ids.length; start += 12) {
      if (current?.call() == false) return [];
      final batch = ids.skip(start).take(12).toList();
      final values = await Future.wait(batch.map((id) => get('messages', id)));
      for (var i = 0; i < batch.length; i++) {
        collect(values[i], batch[i]);
      }
    }
    if (historyPeers != null) {
      final indexed = ids.toSet();
      for (final peer in historyPeers.toSet()) {
        if (current?.call() == false) return [];
        await for (final page in _pages(peer)) {
          if (current?.call() == false) return [];
          for (final row in page) {
            final id = row['id'];
            if (id is String && !indexed.contains(id)) collect(row, id);
          }
          if (rows.length > limit + 128) trim();
        }
      }
    }
    if (current?.call() == false) return [];
    trim();
    _shownCalls.addAll(rows.map((r) => r['id'] as String));
    return rows;
  }

  Future<void> putMsg(Map<String, Object?> m) {
    final id = m['id'] as String;
    final bytes = utf8(jsonEncode(m));
    final pending = isPendingMessage(m);
    final att = m['att'];
    final reference = att is Map ? att['attId'] : null;
    final catalogPeer = att is Map ? m['chatId'] as String? : null;
    final file = m['deliveryRoute'] == 'xftp';
    final tracking = file && tracksFile(m);
    return _ordered(id, () async {
      if (pending) await put('kv', '$_prefix/$id', true);
      if (catalogPeer != null || m['unsent'] == true || m.containsKey('att')) {
        _catalogRevision++;
      }
      if (catalogPeer != null) await _addReference(catalogPeer, id);
      if (tracking) await put('transfers', 'xf219/$id', true);
      await _putBin('messages', id, bytes, idx: m['chatId'] as String?, orderedMessage: true);
      if (m['from'] == 'system' && m['callRecord'] is Map) {
        await _indexCall(id);
      }
      if (_readers.isNotEmpty) {
        final saved = jsonDecode(unutf8(bytes)) as HistoryRow;
        for (final notify in _readers) {
          notify(id, saved);
        }
      }
      if (file && !tracking) await del('transfers', 'xf219/$id');
      if (!pending && m['from'] == 'me') await del('kv', '$_prefix/$id');
    }, reference: reference is String ? reference : null);
  }

  Future<void> waitForMessage(String id) async {
    await _writes[id];
  }

  Future<bool> isQueued(String id) async {
    await waitForMessage(id);
    return has('kv', '$_prefix/$id');
  }

  Future<List<Map<String, dynamic>>> pendingMessages({
    bool reset = false,
  }) async {
    await Future.wait(_writes.values.toList());
    final rows = <Map<String, dynamic>>[];
    for (final key in await keysByPrefix('kv', _prefix)) {
      final id = key.substring(_prefix.length + 1);
      final row = await get('messages', id);
      if (row is Map<String, dynamic> &&
          row['id'] == id &&
          isPendingMessage(row)) {
        if (reset) {
          // A restored history may be opened later, after the index was cleared.
          // Restored native queues and connection ids belong to another
          // device. Preserve recipient receipts but not transport leases.
          for (final field in const [
            'smpAt',
            'smpItems',
            'smpVia',
            'smpRejected',
            'privateSubmission',
            'nostrRetryAt',
            'nostrGroupAt',
            'nrFiles',
          ]) {
            row.remove(field);
          }
          row['status'] = 'failed';
          row['manualRetryOnly'] = true;
          await putMsg(row);
        } else {
          rows.add(row);
        }
      } else {
        await del('kv', key);
      }
    }
    rows.sort((a, b) => (a['ts'] as int).compareTo(b['ts'] as int));
    return rows;
  }

  final _readers = <void Function(String, HistoryRow?)>{};
  PagedHistory? get _nativePages => _raw is NativeRawStore ? _raw.pages : null;

  Future<HistoryCursor> history(
    String chatId, {
    bool Function()? current,
  }) async {
    final cursor = HistoryCursor._(this, chatId);
    await cursor._start(current);
    return cursor;
  }

  HistoryRow _checked(Object? value, String chatId, String id) {
    if (value is! HistoryRow ||
        value['chatId'] != chatId ||
        value['id'] != id) {
      throw const FormatException('invalid history record');
    }
    return value;
  }

  Stream<List<HistoryRow>> _pages(String chatId, {Map<String, String>? fileVersions}) async* {
    await Future.wait(_writes.values.toList());
    final source =
        _nativePages?.messagePages(chatId) ??
        Stream.fromFuture(_raw.byIdx(chatId));
    await for (final encrypted in source) {
      // Bound the bytes being decoded simultaneously, even with long
      // messages. One oversized authenticated row still makes progress.
      for (var start = 0; start < encrypted.length;) {
        if (start != 0) await Future<void>.delayed(Duration.zero);
        var end = start, bytes = 0;
        while (end < encrypted.length && end - start < 64) {
          final next = encrypted[end].$2.length;
          if (end > start && bytes + next > 524288) break;
          bytes += next;
          end++;
        }
        final batch = encrypted.getRange(start, end);
        start = end;
        final rows = await Future.wait([
          for (final (id, v) in batch)
            _vault
                .open(v, _aad('messages', id))
                .then((b) => _checked(jsonDecode(unutf8(b)), chatId, id)),
        ]);
        if (fileVersions != null) {
          fileVersions.clear();
          var i = 0;
          for (final (id, v) in batch) {
            if (rows[i++]['att'] is Map) fileVersions[id] = _fileVersion(v);
          }
        }
        yield rows;
      }
    }
  }

  // Full reads are still needed by operations such as reply redaction.
  // Reconcile local commits that raced the opaque native page cursor.
  // Hide only the exact rows of an interrupted deletion while cleanup retries.
  final deleting = <String>{};
  void hideDeleting(Set<String> ids) {
    for (final id in ids) {
      if (!deleting.add(id)) continue;
      _catalogRevision++;
      for (final notify in _readers) {
        notify(id, null);
      }
    }
  }

  Future<List<HistoryRow>> msgs(
    String chatId, {
    bool includeDeleting = false,
  }) async {
    final rows = <String, HistoryRow>{};
    final changes = <String, HistoryRow?>{};
    void update(String id, HistoryRow? row) {
      changes[id] = row?['chatId'] == chatId ? row : null;
    }

    _readers.add(update);
    try {
      await for (final page in _pages(chatId)) {
        for (final row in page) {
          final id = row['id'] as String;
          rows[id] = row;
        }
      }
    } finally {
      _readers.remove(update);
    }
    for (final entry in changes.entries) {
      final row = entry.value;
      if (row == null) {
        rows.remove(entry.key);
      } else {
        rows[entry.key] = row;
      }
    }
    if (!includeDeleting) rows.removeWhere((id, _) => deleting.contains(id));
    final list = rows.values.toList();
    num ts(HistoryRow m) => m['ts'] is num ? m['ts'] as num : 0;
    final native = _nativePages != null;
    if (native) {
      // The native tie-breaker is independent of insertion order.
      list.sort((a, b) {
        final c = ts(a).compareTo(ts(b));
        return c != 0 ? c : (a['id'] as String).compareTo(b['id'] as String);
      });
      return list;
    }
    final order = [for (var i = 0; i < list.length; i++) i]
      ..sort((a, b) {
        final c = ts(list[a]).compareTo(ts(list[b]));
        if (c != 0) return c;
        return a.compareTo(b);
      });
    return [for (final i in order) list[i]];
  }

  Future<void> delMsg(String id) => _ordered(id, () async {
    _catalogRevision++;
    await del('messages', id);
    if (_shownCalls.remove(id)) callRevision.value++;
    for (final notify in _readers) {
      notify(id, null);
    }
    await del('transfers', 'send/$id');
    await del('transfers', 'xf219/$id');
    await del('kv', '$_prefix/$id');
  });

  Future<void> close() async {
    await Future.wait(_writes.values.toList());
    await Future.wait(_records.values.toList());
    await _raw.close();
  }
}

Future<Db> openDb(String name, Vault vault, Mesh mesh, {RawStore? raw}) async =>
    Db(raw ?? NativeRawStore(mesh), vault);
