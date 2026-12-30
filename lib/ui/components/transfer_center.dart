import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import '../ui_request_state.dart' as requests;

import '../../core/app_state.dart';
import '../../core/direct_document.dart' show documentChannel;
import '../../core/messenger_core.dart' show Core;
import '../../data/app_database.dart';
import '../../mesh/native_mesh_bridge.dart' show MeshBridge;
import 'attachment_recovery_sheet.dart';
import '../../data/attachment_file_cache.dart' show playbackEpoch, stalePlaybackBytes;
import '../../translations.dart';
import '../shared_widgets.dart';
import 'chat_document.dart' show fileSizeLabel, transferTime;
import 'outbox_sheet.dart';

String _digest(List<int> data) => sha256.convert(data).toString();

String _tr(String ro, String en) => locale.value == 'ro' ? ro : en;

class TransferCenter extends StatefulWidget {
  const TransferCenter(this.core, {super.key});
  final Core core;

  @override
  State<TransferCenter> createState() => _TransferCenterState();
}

class _TransferCenterState extends State<TransferCenter> with WidgetsBindingObserver {
  List<AttachmentInfo> ordered = const [];
  bool comparing = false;

  @override
  void didHaveMemoryPressure() => _clear();

  Core get core => widget.core;
  RipploState get state => core.state;
  final summaries = <String, FileSummary>{};
  final search = TextEditingController();
  int generation = 0;
  final thumbs = <String, ui.Image>{};

  void releaseImages() {
    for (final image in thumbs.values) {
      image.dispose();
    }
    thumbs.clear();
  }

  Future<void> preview(List<AttachmentInfo> items, bool Function() current) async {
    // Decode serially at thumbnail size, outside the global image cache.
    for (final item in items) {
      if (!current()) return;
      final chat = core.chatOf(item.peer);
      if (chat == null || !visible(chat) || hidden(chat, item.id)) continue;
      ui.ImmutableBuffer? buffer;
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      try {
        final bytes = await core.db.getBin('blobs', item.blob!);
        if (!current()) return;
        if (bytes == null || bytes.length != item.size) continue;
        buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final w = descriptor.width, h = descriptor.height;
        if (!current() || w < 1 || h < 1 || w * h > 32000000) continue;
        final scale = 160 / (w > h ? w : h);
        codec = await descriptor.instantiateCodec(
          targetWidth: scale >= 1 ? w : (w * scale).round().clamp(1, 160),
          targetHeight: scale >= 1 ? h : (h * scale).round().clamp(1, 160),
        );
        final frame = await codec.getNextFrame();
        if (!current() || !visible(chat) || hidden(chat, item.id)) {
          frame.image.dispose();
        } else {
          setState(() => thumbs[item.id] = frame.image);
        }
      } catch (_) {
        // An unavailable preview must not prevent other files from opening.
      } finally {
        codec?.dispose();
        descriptor?.dispose();
        buffer?.dispose();
      }
    }
  }
  (int, int)? traffic;
  (int, int, int)? storage;
  int stale = 0;
  bool confirmClean = false, selecting = false, large = false, month = false;
  bool oldest = false, largest = false;
  int candidates = 0;
  (int, String) cursor(AttachmentInfo item) => (largest ? item.size : item.ts, item.id);
  String? phase;
  // Persist only opaque references and lengths between pages. Names and
  // thumbnails are always resolved in the current visible window.
  final picked = <String, ({String peer, int size, String? blob})>{};
  void pick(AttachmentInfo item) {
    discardReview();
    picked[item.id] = (peer: item.peer, size: item.size, blob: item.blob);
  }

  final hashes = <String, String>{};
  final pages = <({(int, String) after, int skipped})>[];
  int get skipped => pages.lastOrNull?.skipped ?? 0;
  static const pageSize = 24;
  static const cacheLimit = 2048;
  AttachmentOrder? order;
  List<AttachmentInfo> firstBatch = const [];
  int offset = 0, shown = pageSize, revision = -1;
  bool completeIndex = false;
  String? scannedQuery;
  int checked = 0, unavailable = 0;
  bool compared = false;

  final owners = <String, String>{};
  int sinceFilter = 0;
  bool get reusable => !failed && sameSearch;
  bool get sameSearch => allowed && !running &&
      scannedQuery == search.text.trim() && revision == core.db.galleryRevision(phase);

  Future<void> moveWindow(List<AttachmentInfo> recent, int next) async {
    if (!reusable || next < 0 || next >= recent.length) return;
    final ticket = ++generation;
    releaseImages();
    setState(() {
      offset = next;
      shown = pageSize;
    });
    revealResults(ticket);
    if (kind == 'image' && state.settings['hidePreviews'] != true) {
      await preview(recent.skip(offset).take(pageSize)
          .where((f) => f.blob != null && f.size <= 4194304).toList(),
          () => ticket == generation && reusable);
    }
  }

  final resultsAnchor = GlobalKey();
  void revealResults(int ticket) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ticket != generation || !allowed) return;
      final anchor = resultsAnchor.currentContext;
      if (anchor != null) unawaited(Scrollable.ensureVisible(anchor));
    });
  }

  bool pendingScroll = false;
  Future<void> extend(List<AttachmentInfo> recent) async {
    if (!reusable || offset + shown >= recent.length || shown >= 96) return;
    final ticket = generation;
    final start = offset + shown;
    setState(() => shown += pageSize);
    if (kind == 'image' && state.settings['hidePreviews'] != true) {
      await preview(recent.skip(start).take(pageSize)
          .where((f) => f.blob != null && f.size <= 4194304).toList(),
          () => ticket == generation && reusable);
    }
  }

  final verifiedLocal = <String, LocalAttachment>{};
  DuplicateReview? review;
  String? cleanupNote;
  final reviewLabels = <String, String>{};

  void discardReview() {
    review = null;
    cleanupNote = null;
    reviewLabels.clear();
  }

  bool available(LocalAttachment file) {
    if (!allowed) return false;
    final chat = core.chatOf(file.peer);
    if (chat == null || !visible(chat) || hidden(chat, file.id) ||
        !core.localCopyIdle(file.id, file.blob)) {
      return false;
    }
    final live = state.msgs(file.peer)?.where((m) => m.id == file.id).firstOrNull;
    return live == null || (!live.unsent && !live.attachmentMissing &&
        !live.externalCopy && live.att?.attId == file.blob &&
        live.att?.size == file.size && live.att?.path == null &&
        (live.undelivered?.isEmpty ?? true) &&
        const {'received', 'delivered', 'read'}.contains(live.status));
  }

  bool stillEligible(DuplicateReview plan) => plan.current &&
      plan.entries.every((e) => picked.containsKey(e.copy.id) &&
          available(e.copy) && available(e.keep));

  Future<void> checkCopies(Map<String, String> keepers) async {
    if (!sameSearch || !compared || !selecting) return;
    final db = core.db;
    final ticket = ++generation;
    bool current() => ticket == generation && allowed && identical(core.dbOrNull, db) &&
        revision == db.galleryRevision(phase) && scannedQuery == search.text.trim();
    final proposed = <DuplicateChoice>[];
    for (final id in picked.keys) {
      final copy = verifiedLocal[id], keep = verifiedLocal[keepers[hashes[id]]];
      if (copy == null || keep == null || copy == keep) continue;
      proposed.add((copy: copy, keep: keep));
      if (proposed.length == 96) break;
    }
    setState(() {
      discardReview();
      running = true;
    });
    try {
      final plan = await db.reviewDuplicates(proposed, current: current, available: available);
      if (plan == null || !current() || !stillEligible(plan)) return;
      final labels = <String, String>{};
      for (final pair in plan.entries) {
        if (!current() || !available(pair.copy)) return;
        final row = await db.get('messages', pair.copy.id);
        if (row is! HistoryRow || row['att'] is! Map) return;
        final att = row['att'] as Map;
        final name = att['name'] is String
            ? (att['name'] as String).split(RegExp(r'[/\\]')).last
                .replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'), '')
            : '';
        final ts = row['ts'];
        labels[pair.copy.id] = [
          name.isNotEmpty ? name : _tr('Atașament', 'Attachment'),
          if (ts is int && ts > 0 && ts < 8640000000000000)
            DateTime.fromMillisecondsSinceEpoch(ts).toString().split('.').first,
          fileSizeLabel(pair.copy.size),
        ].join(' · ');
      }
      if (!current() || !stillEligible(plan)) return;
      reviewLabels.addAll(labels);
      review = plan;
    } catch (_) {
      // An unreadable history or file invalidates the entire review.
    } finally {
      if (mounted && ticket == generation) {
        setState(() {
          running = false;
          if (review == null) {
            cleanupNote = _tr('Verificare întreruptă. Reia analiza.',
                'Verification interrupted. Scan again.');
          }
        });
      }
    }
  }

  Future<void> confirmCopies(DuplicateReview plan) async {
    if (!sameSearch || !identical(plan, review) || !stillEligible(plan)) return;
    final db = core.db;
    final ticket = ++generation;
    bool current() => ticket == generation && allowed && identical(core.dbOrNull, db);
    var removed = 0, bytes = 0;
    setState(() {
      discardReview();
      running = true;
    });
    try {
      await db.removeReviewedCopies(plan, current: current, available: available,
          removed: (file) {
            removed++;
            bytes += file.size;
            if (!identical(core.dbOrNull, db)) return;
            final msg = state.msgs(file.peer)?.where((m) => m.id == file.id).firstOrNull;
            if (msg != null && msg.att?.attId == file.blob) {
              msg['attachmentMissing'] = true;
              msg['duplicateRemoved'] = true;
              msg.att?.bytes = null;
            }
          });
    } catch (_) {
      // Report only committed removals, including on a partial storage error.
    } finally {
      if (mounted && ticket == generation) {
        setState(() => running = false);
        if (current()) {
          final refresh = generation + 1;
          await scan();
          if (mounted && refresh == generation && allowed) {
            setState(() => cleanupNote = [
              '${_tr("Copii eliminate", "Copies removed")} · $removed/${plan.entries.length} · $bytes B',
              if (removed < plan.entries.length) _tr('Curățare întreruptă. Verifică din nou.',
                  'Cleanup interrupted. Verify again.'),
            ].join(' '));
          }
        }
      }
    }
  }

  Future<void> compareFiles(List<AttachmentInfo> items) async {
    if (!sameSearch) return;
    final ticket = ++generation;
    final db = core.db;
    bool valid() => ticket == generation && allowed && identical(core.dbOrNull, db) &&
        revision == db.galleryRevision(phase);
    final sizes = <int, int>{};
    Future<void> walk(Future<void> Function(AttachmentInfo) visit) async {
      if (completeIndex) {
        for (final item in items) {
          if (!valid()) return;
          await visit(item);
        }
        return;
      }
      // Scan encrypted pages twice, keeping only size counts, IDs and hashes.
      for (final peer in summaries.keys.toList()) {
        if (!valid()) return;
        final chat = core.chatOf(peer);
        if (chat == null || !visible(chat)) continue;
        await db.fileSummary(peer, current: () => valid() && visible(chat),
            hidden: (id) => hidden(chat, id), query: scannedQuery ?? '',
            kind: kind, transfer: phase, minBytes: large ? 10485760 : 0,
            since: sinceFilter, limit: 0, visit: visit);
      }
    }
    var finished = false;
    setState(() {
      discardReview();
      verifiedLocal.clear();
      comparing = running = true;
      checked = unavailable = candidates = 0;
      owners.clear();
      hashes.clear();
      compared = false;
    });
    try {
      await walk((item) async {
        sizes[item.size] = (sizes[item.size] ?? 0) + 1;
      });
      if (!valid()) return;
      candidates = sizes.values.where((n) => n > 1).fold<int>(0, (a, b) => a + b);
      if (candidates == 0) {
        finished = true;
        return;
      }
      setState(() {});
      await walk((item) async {
        if (!valid()) return;
        final chat = core.chatOf(item.peer);
        if ((sizes[item.size] ?? 0) < 2 || chat == null) return;
        bool current() => valid() && visible(chat) && !hidden(chat, item.id);
        if (!current()) return;
        String? hash = hashes[item.id];
        try {
          if (hash == null && item.blob != null && item.size <= 20971520) {
            final bytes = await db.getBin('blobs', item.blob!);
            if (current() && bytes != null && bytes.length == item.size) {
              hash = bytes.length <= 4096 ? _digest(bytes) : await compute(_digest, bytes);
              if (current()) {
                verifiedLocal[item.id] = (peer: item.peer, id: item.id,
                    blob: item.blob!, size: item.size);
              }
            }
          }
          if (hash == null && current()) {
            hash = await core.xftp.localDigest(item.peer, item.id, item.size, current);
          }
        } catch (_) {
          // Missing or unauthenticated files are never marked as identical.
        }
        if (!current()) return;
        if (hash != null) {
          hashes[item.id] = hash;
          owners[item.id] = item.peer;
          checked++;
        } else {
          unavailable++;
        }
        if ((checked + unavailable) % 8 == 0) setState(() {});
      });
      if (!valid()) return;
      // Retain only verified matches after the explicit comparison.
      final seen = <String>{}, duplicate = <String>{};
      for (final hash in hashes.values) {
        if (!seen.add(hash)) duplicate.add(hash);
      }
      hashes.removeWhere((_, hash) => !duplicate.contains(hash));
      owners.removeWhere((id, _) => !hashes.containsKey(id));
      verifiedLocal.removeWhere((id, _) => !hashes.containsKey(id));
      finished = true;
    } catch (_) {
      if (ticket == generation) failed = true;
    } finally {
      if (mounted && ticket == generation) {
        final ok = finished && valid();
        setState(() {
          comparing = running = false;
          compared = ok;
          if (!ok) {
            hashes.clear();
            verifiedLocal.clear();
            owners.clear();
          }
        });
      }
    }
  }
  List<LocalAttachment> get recoveryFiles => [
    for (final entry in picked.entries)
      (peer: entry.value.peer, id: entry.key, blob: entry.value.blob ?? '', size: entry.value.size),
  ];

  Future<void> recover(List<LocalAttachment> files) async {
    final platform = core.mesh;
    if (!sameSearch || phase != 'missing' || platform is! MeshBridge ||
        !AttachmentRecovery.selectable(files)) {
      return;
    }
    final added = await showGeneralDialog<int>(
      context: context,
      barrierDismissible: false,
      pageBuilder: (ctx, _, _) => AttachmentRecoverySheet(core, files, platform),
    );
    if (!allowed || added == null) return;
    requests.toast(added == 1 ? t('backupAdded229') : t('backupAdded231', {'count': added}));
    await scan();
  }

  void selectOrOpen(AttachmentInfo item) {
    final chat = core.chatOf(item.peer);
    if (chat == null || !visible(chat) || hidden(chat, item.id)) return;
    if (selecting) {
      if (phase == 'missing' && !picked.containsKey(item.id) &&
          !AttachmentRecovery.selectable([
            ...recoveryFiles,
            (peer: item.peer, id: item.id, blob: item.blob ?? '', size: item.size),
          ])) {
        requests.toast(t('backupLimit231'));
        return;
      }
      setState(() {
        discardReview();
        if (picked.remove(item.id) == null) pick(item);
      });
      return;
    }
    requests.ui.searchTarget = (chat: item.peer, message: item.id);
    open(item.peer);
  }

  void filter(void Function() change) {
    setState(change);
    if (scanned) unawaited(scan());
  }

  Future<void> clean() async {
    if (!allowed || running) return;
    if (!confirmClean) {
      setState(() => confirmClean = true);
      return;
    }
    final ticket = generation;
    setState(() => running = true);
    try {
      await stalePlaybackBytes(purge: true);
      final left = await stalePlaybackBytes();
      if (mounted && ticket == generation) setState(() => stale = left);
    } catch (_) {
      if (mounted && ticket == generation) setState(() => failed = true);
    } finally {
      if (mounted && ticket == generation) {
        setState(() {
          confirmClean = false;
          running = false;
        });
      }
    }
  }
  bool running = false, failed = false, scanned = false;
  String? selected, kind;
  late final AppLifecycleListener life;
  bool foreground = true;
  bool get allowed => mounted && foreground && state.ready && !state.lockedCall &&
      !state.insecureStorage && !state.devCrypto && core.dbOrNull != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    playbackEpoch.addListener(_clear);
    life = AppLifecycleListener(onStateChange: (value) {
      foreground = value == AppLifecycleState.resumed;
      if (!foreground) {
        _clear();
      } else if (mounted) {
        setState(() {});
      }
    });
  }

  void _clear() {
    if (!mounted) return;
    generation++;
    releaseImages();
    search.clear();
    setState(() {
      traffic = null;
      storage = null;
      stale = 0;
      pickingReset();
      ordered = const [];
      summaries.clear();
      comparing = running = scanned = failed = false;
      selected = kind = phase = null;
      month = large = oldest = largest = false;
      pages.clear();
      order = null;
      firstBatch = const [];
    });
  }

  @override
  void dispose() {
    generation++;
    WidgetsBinding.instance.removeObserver(this);
    life.dispose();
    releaseImages();
    playbackEpoch.removeListener(_clear);
    search.dispose();
    summaries.clear();
    super.dispose();
  }

  bool visible(Chat chat) => allowed && !chat.vaultHidden && !chat.excluded &&
      identical(core.chatOf(chat.id), chat);
  bool hidden(Chat chat, String id) => core.unsent.contains(id) ||
      chat.change(id)?['op'] == 'hide' || core.db.deleting.contains(id);

  void open(String id) {
    final chat = core.chatOf(id);
    if (chat != null && visible(chat)) Navigator.pop(context, id);
  }

  void pickingReset({bool keepComparison = false, bool paging = false}) {
    confirmClean = false;
    if (!paging) {
      selecting = false;
      picked.clear();
    }
    discardReview();
    if (!keepComparison) {
      verifiedLocal.clear();
      hashes.clear();
      owners.clear();
      compared = false;
    }
    completeIndex = false;
    offset = 0;
    shown = pageSize;
  }

  Future<void> scan({bool paging = false, bool back = false}) async {
    if (!allowed || running) return;
    if (!sameSearch) paging = back = false;
    final db = core.db;
    final ticket = ++generation;
    releaseImages();
    if (!paging) {
      pages.clear();
      order = null;
      firstBatch = const [];
    }
    // Cross a segment boundary with one bounded rescan. Backward traversal
    // starts from the previous segment's saved cursor, not the current page.
    final crossing = order != null && !order!.covers(skipped);
    if (crossing) {
      order = null;
      firstBatch = const [];
    }
    final restore = back && order != null && pages.isEmpty && firstBatch.isNotEmpty;
    final indexed = order?.page(skipped, restore ? 0 : 96);
    final anchor = back && crossing
        ? pages.reversed.where((p) => p.skipped <= skipped - skipped % AttachmentOrder.segment).firstOrNull
        : pages.lastOrNull;
    final building = paging && !crossing ? null :
        AttachmentOrder(largestFirst: largest, oldestFirst: oldest, base: anchor?.skipped ?? 0);
    final query = search.text.trim();
    final keep = paging && compared && sameSearch;
    scannedQuery = query;
    revision = db.galleryRevision(phase);
    if (!paging) sinceFilter = month ? DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch : 0;
    final since = sinceFilter;
    bool current() => ticket == generation && allowed && identical(core.dbOrNull, db);
    setState(() {
      if (!paging) {
        traffic = null;
        storage = null;
        stale = 0;
      }
      pickingReset(keepComparison: keep, paging: paging);
      ordered = const [];
      if (indexed == null) summaries.clear();
      running = true;
      scanned = failed = false;
    });
    try {
      if (!paging) {
        try {
          final data = await documentChannel.invokeMethod<Object?>('appTraffic')
              .timeout(const Duration(seconds: 1));
          if (!current()) return;
          if (data case [int rx, int tx] when rx >= 0 && tx >= 0) {
            setState(() => traffic = (rx, tx));
          }
        } catch (_) {
          // Traffic counters are optional and independent of file history.
        }
        if (!current()) return;
        try {
          final data = await documentChannel.invokeMethod<Object?>('appStorage')
              .timeout(const Duration(seconds: 2));
          if (!current()) return;
          if (data case [int used, int cache, int free]) storage = (used, cache, free);
        } catch (_) {
          // Storage accounting is optional.
        }
        try {
          if (!current()) return;
          final bytes = Platform.isAndroid ? await stalePlaybackBytes().timeout(const Duration(seconds: 1)) : 0;
          if (!current()) return;
          stale = bytes;
        } catch (_) {
          // Some platforms have no player cache.
        }
        if (!current()) return;
      }
      final chats = state.chats.toList();
      final merged = AttachmentWindow(cacheLimit,
          largestFirst: largest, oldestFirst: oldest);
      var matches = 0;
      for (final chat in chats) {
        if (!current()) return;
        if (!visible(chat) || (selected != null && chat.id != selected)) continue;
        if (indexed != null && !indexed.containsKey(chat.id)) continue;
        final data = await db.fileSummary(chat.id,
            order: building, pageIds: indexed?[chat.id],
            current: () => current() && visible(chat),
            hidden: (id) => hidden(chat, id),
            query: query, kind: kind, oldestFirst: oldest, largestFirst: largest, transfer: phase,
            since: since, minBytes: large ? 10485760 : 0,
            limit: 0, merged: merged, after: anchor?.after);
        if (!current()) return;
        if (data != null && data.count > 0 && visible(chat)) {
          if (indexed == null) summaries[chat.id] = data;
          matches += data.matches;
        }
      }
      if (!current()) return;
      if (building != null && (matches > cacheLimit || crossing) &&
          revision == db.galleryRevision(phase) && building.finish(matches) && building.covers(skipped)) {
        order = building;
        // Keep the first screens instant. Reserve room for one later screen
        // while keeping the total number of cached filenames below 2,048.
        if (building.base == 0) firstBatch = merged.ordered.take(20 * 96).toList();
        if (skipped != building.base) {
          running = false;
          await scan(paging: true, back: back);
          return;
        }
      } else if (crossing && back) {
        running = false;
        await scan(paging: true, back: true);
        return;
      }
      completeIndex = order == null && pages.isEmpty && matches <= cacheLimit &&
          revision == db.galleryRevision(phase);
      ordered = order == null ? merged.ordered :
          pages.isEmpty ? firstBatch : merged.ordered.take(96).toList();
      // A privacy change can invalidate the saved positions without a write.
      // Rebuild using the last visible cursor instead of skipping a result.
      if (indexed != null && (matches != indexed.values.fold<int>(0, (n, ids) => n + ids.length) ||
          revision != db.galleryRevision(phase))) {
        order = null;
        firstBatch = const [];
        running = false;
        await scan(paging: true, back: back);
        return;
      }
      if (back && ordered.isNotEmpty) offset = ((ordered.length - 1) ~/ 96) * 96;
      final window = ordered.skip(offset).take(pageSize).toList();
      final sizes = <int, int>{};
      for (final item in window) {
        sizes[item.size] = (sizes[item.size] ?? 0) + 1;
      }
      for (final item in window) {
        if (!current()) return;
        if (keep || sizes[item.size] == 1 || item.blob == null || item.size > 20971520) continue;
        final chat = core.chatOf(item.peer);
        if (chat == null || !visible(chat) || hidden(chat, item.id)) continue;
        try {
          final bytes = await db.getBin('blobs', item.blob!);
          if (!current()) return;
          if (bytes == null || bytes.length != item.size) continue;
          final hash = bytes.length <= 4096 ? _digest(bytes) : await compute(_digest, bytes);
          if (!current()) return;
          if (visible(chat) && !hidden(chat, item.id)) hashes[item.id] = hash;
        } catch (_) {
          // A missing blob cannot be counted as verified duplicate content.
        }
      }
      if (current() && kind == 'image' && state.settings['hidePreviews'] != true) {
        await preview(window.where((f) => f.blob != null && f.size <= 4194304).toList(), current);
      }
    } catch (_) {
      if (current()) failed = true;
    } finally {
      if (mounted && ticket == generation) {
        setState(() {
          running = false;
          scanned = true;
        });
        if (paging) revealResults(ticket);
      }
    }
  }

  Future<void> queue() async {
    final peer = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: false,
      pageBuilder: (ctx, _, _) => OutboxSheet(
        state: state,
        waitingForTor: () => core.mobile.enabled && !core.mobile.torReady,
        time: (ms) => TimeOfDay.fromDateTime(
            DateTime.fromMillisecondsSinceEpoch(ms)).format(ctx),
        openChat: (id) => open(id),
      ),
    );
    if (mounted && peer != null) open(peer);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state, core.documents]),
    builder: (context, _) {
      final title = _tr('Transferuri și fișiere', 'Transfers and files');
      if (!allowed) {
        return RSheet(onDismiss: () => Navigator.pop(context), children: [
          RBtn(text: t('close'), onTap: () => Navigator.pop(context)),
        ]);
      }
      final chats = {for (final c in state.chats) if (!c.vaultHidden && !c.excluded) c.id: c};
      final active = core.documents.current;
      final queued = state.visibleOutbox.length;
      final files = core.xftp.pending.where((m) => chats.containsKey(m.chatId) &&
          !hidden(chats[m.chatId]!, m.id)).toList();
      final totals = summaries.entries.where((e) => chats.containsKey(e.key)).toList()
        ..sort((a, b) => b.value.bytes.compareTo(a.value.bytes));
      final recent = [
        for (final item in ordered)
          if (chats.containsKey(item.peer) && !hidden(chats[item.peer]!, item.id)) item,
      ];
      final start = offset < recent.length ? offset : 0;
      final window = recent.skip(start).take(shown).toList();
      final chosen = window.where((f) => picked.containsKey(f.id));
      final blobs = <String>{};
      var sum = 0, selectedCount = 0;
      for (final entry in picked.entries) {
        final item = entry.value;
        final chat = chats[item.peer];
        if (chat == null || hidden(chat, entry.key)) continue;
        selectedCount++;
        if (item.blob == null || blobs.add(item.blob!)) sum += item.size;
      }
      final cachedNext = reusable && start + window.length < recent.length;
      final more = cachedNext || totals.fold<int>(0, (n, e) => n + e.value.matches) >
          (order == null ? 0 : skipped - order!.base) + start + window.length;
      void advance() {
        if (running || window.isEmpty) return;
        if (!sameSearch) {
          unawaited(scan());
        } else if (cachedNext && shown < 96) {
          unawaited(extend(recent));
        } else if (cachedNext) {
          unawaited(moveWindow(recent, start + shown));
        } else {
          pages.add((after: cursor(window.last), skipped: skipped + start + window.length));
          unawaited(scan(paging: true));
        }
      }
      final keepers = <String, String>{};
      final visibleIds = recent.where((item) => hashes.containsKey(item.id)).map((item) => item.id).toSet();
      if (compared && sameSearch) {
        for (final entry in owners.entries) {
          final chat = chats[entry.value];
          if (chat != null && visible(chat) && !hidden(chat, entry.key)) {
            visibleIds.add(entry.key);
          }
        }
      }
      final duplicates = <String>{};
      for (final id in visibleIds) {
        final hash = hashes[id];
        if (hash == null) continue;
        final keeper = keepers[hash];
        if (keeper != null) duplicates.add(hash);
        if (keeper == null || id.compareTo(keeper) < 0) keepers[hash] = id;
      }
      final copies = window.where((item) {
        final hash = hashes[item.id];
        return hash != null && duplicates.contains(hash) && keepers[hash] != item.id;
      }).toList();
      final types = <String?, String>{
        null: _tr('Toate', 'All'), 'image': _tr('Foto', 'Photos'),
        'video': 'Video', 'audio': 'Audio', 'file': _tr('Fișiere', 'Files'),
      };
      return NotificationListener<ScrollUpdateNotification>(
        onNotification: (event) {
          if (event.depth == 0 && (event.scrollDelta ?? 0) > 0 &&
              event.metrics.extentAfter < (reusable && shown < 96 ? 160 : 1) && more && sameSearch && !pendingScroll &&
              !selecting && event.metrics.axis == Axis.vertical) {
            pendingScroll = true;
            final ticket = generation;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              pendingScroll = false;
              if (!mounted || ticket != generation || !sameSearch || selecting) return;
              advance();
            });
          }
          return false;
        },
        child: SettingsStyle(child: RSheet(
        label: title,
        onDismiss: () => Navigator.pop(context),
        children: [
          RSheetTitle(title),
          RCard(children: [
            REntry(LucideIcons.send, t('outTitle'), trailing: RBadge('$queued'),
              onTap: queue, opens: true),
            if (active != null && chats.containsKey(active.peer) && active.outcome == null)
              REntry(LucideIcons.download, chats[active.peer]!.name,
                subtitle: RHint([
                  '${fileSizeLabel(active.done)} / ${fileSizeLabel(active.size)}',
                  if (active.recovering) t('streamRecovery'),
                  if (active.bytesPerSecond > 0) '${fileSizeLabel(active.bytesPerSecond)}/s',
                  if (active.remainingSeconds case final int seconds) transferTime(seconds),
                ].join(' · ')), onTap: () => open(active.peer)),
            for (final m in files)
              REntry(m.from == 'me' ? LucideIcons.send : LucideIcons.download,
                chats[m.chatId]!.name, onTap: () => open(m.chatId),
                subtitle: RHint([
                  'XFTP', fileSizeLabel(m.att?.size ?? 0),
                  if (core.xftp.progress(m) case final sample?) ...[
                    '${sample.percent}%',
                    if (sample.speed > 0) '${fileSizeLabel(sample.speed)}/s',
                    if (sample.seconds case final int seconds) transferTime(seconds),
                  ],
                  if (core.xftp.waitingForNetwork(m.id))
                    _tr('Așteaptă rețeaua', 'Waiting for network')
                  else if (m['xfReceiptPending'] == true) _tr('Confirmare', 'Receipt')
                  else if (core.xftp.progress(m) == null)
                    m.from == 'me' ? _tr('Se trimite', 'Sending') : _tr('Se descarcă', 'Downloading'),
                ].join(' · '))),
          ]),
          RSection(_tr('Galerie și spațiu', 'Gallery and storage')),
          RSheetText(_tr('Analiză locală la cerere. Dimensiunile sunt cele ale atașamentelor din istoric, fără traficul de rețea sau spațiul liber pe disc.',
              'On-demand local scan. Sizes describe attachments in history. Network overhead and free disk space are excluded.')),
          if (traffic case (final rx, final tx))
            RSheetText('${_tr("Trafic total al aplicației de la pornirea telefonului", "App traffic since device boot")} · ↓ ${fileSizeLabel(rx)} · ↑ ${fileSizeLabel(tx)}'),
          if (storage case (final used, final cache, final free))
            RSheetText('${_tr("Date aplicație", "App data")} ${fileSizeLabel(used)} · ${_tr("din care cache", "including cache")} ${fileSizeLabel(cache)} · ${_tr("Liber", "Free")} ${fileSizeLabel(free)}'),
          if (stale > 0)
            RBtn(text: confirmClean ? _tr('Confirmă ștergerea copiilor temporare', 'Confirm temporary copy removal')
                : '${_tr("Copii de redare inactive de peste 24 h", "Unused playback copies over 24 h")} · ${fileSizeLabel(stale)}',
              onTap: running ? null : clean),
          if (confirmClean)
            RBtn(text: t('cancel'), onTap: running ? null : () => setState(() => confirmClean = false)),
          RField(hint: _tr('Caută în numele fișierelor', 'Search file names'),
            controller: search, privateInput: true, enabled: !running,
            onSubmitted: (_) => scan()),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final e in types.entries)
              RBtn(sm: true, text: e.value,
                kind: kind == e.key ? RBtnKind.primary : RBtnKind.ghost,
                onTap: running ? null : () {
                  setState(() => kind = e.key);
                  if (scanned) unawaited(scan());
                }),
          ]),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final (label, activeFilter, change) in <(String, bool, void Function())>[
              (_tr('30 zile', '30 days'), month, () => month = !month),
              ('≥ 10 MiB', large, () => large = !large),
              (_tr('Finalizate', 'Completed'), phase == 'done', () => phase = phase == 'done' ? null : 'done'),
              (_tr('Eșuate', 'Failed'), phase == 'failed', () => phase = phase == 'failed' ? null : 'failed'),
              (t('missingFiles229'), phase == 'missing', () => phase = phase == 'missing' ? null : 'missing'),
              (_tr('Vechi întâi', 'Oldest first'), oldest, () { oldest = !oldest; largest = false; }),
              (_tr('Mari întâi', 'Largest first'), largest, () { largest = !largest; oldest = false; }),
              (_tr('În curs / neconfirmate', 'Pending / unconfirmed'), phase == 'other', () => phase = phase == 'other' ? null : 'other'),
            ])
              RBtn(sm: true, text: label, kind: activeFilter ? RBtnKind.primary : RBtnKind.ghost,
                onTap: running ? null : () => filter(change)),
          ]),
          if (phase == 'missing') RSheetText(t('missingFilesHint229')),
          if (selected != null)
            RBtn(text: _tr('Toate conversațiile', 'All conversations'),
              onTap: running ? null : () {
                selected = null;
                unawaited(scan());
              }),
          RBtn(text: running ? _tr('Oprește analiza', 'Stop scan') :
              scanned ? t('diagRefresh') : _tr('Analizează', 'Scan'),
              onTap: running ? _clear : scan),
          if (failed) RSheetText(t('historyFailed')),
          if (cleanupNote case final note?) RSheetText(note),
          if (scanned && !failed && recent.isEmpty)
            RSheetText(_tr('Niciun rezultat', 'No results')),
          if (scanned && !failed && totals.isNotEmpty) ...[
            RSection(_tr('Dimensiuni pe conversație', 'Sizes by conversation')),
            for (final e in totals)
              REntry(LucideIcons.folder, chats[e.key]!.name,
                subtitle: RHint([
                  fileSizeLabel(e.value.bytes),
                  '↑ ${fileSizeLabel(e.value.sent)}',
                  '↓ ${fileSizeLabel(e.value.received)}',
                  if (e.value.repeated > 0)
                    '${_tr("Referințe repetate", "Repeated references")} · ${e.value.repeated}',
                ].join(' · ')),
                onTap: running ? null : () {
                  selected = e.key;
                  unawaited(scan());
                }),
            if (phase != 'missing' && sameSearch && (recent.length > 1 || pages.isNotEmpty))
              RBtn(sm: true, text: _tr('Compară toate rezultatele', 'Compare all results'),
                onTap: () => compareFiles(recent)),
            if (comparing && candidates > 0)
              RSheetText('${_tr("În curs de verificare", "Checking")} · ${checked + unavailable}/$candidates · ${((checked + unavailable) * 100 ~/ candidates).clamp(0, 100)}%'),
            if (compared && sameSearch)
              RSheetText('${_tr("Verificate", "Checked")} · $checked · ${_tr("Indisponibile", "Unavailable")} · $unavailable'),
            if (compared && sameSearch && copies.isNotEmpty)
              RBtn(sm: true, text: _tr('Selectează copiile vizibile', 'Select visible copies'),
                onTap: () => setState(() {
                  selecting = true;
                  for (final item in copies) {
                    pick(item);
                  }
                })),
            if (compared && sameSearch && selecting && selectedCount > 96)
              RSheetText(_tr('Se verifică până la 96 de copii odată.',
                  'Up to 96 copies are checked at a time.')),
            if (compared && sameSearch && selecting && selectedCount > 0)
              RBtn(sm: true, text: _tr('Verifică spațiul recuperabil', 'Check reclaimable space'),
                  onTap: () => checkCopies(keepers)),
            if (review case final plan? when sameSearch && stillEligible(plan)) ...[
              if (plan.entries.isEmpty)
                RSheetText(_tr('Nu există copii locale independente eligibile.',
                    'No eligible independent local copies.'))
              else ...[
                RSheetText(_tr(
                    'Copii locale verificate · ${plan.entries.length} · ${plan.bytes} B de conținut. Spațiul eliberat pe disc poate diferi.',
                    'Verified local copies · ${plan.entries.length} · ${plan.bytes} B of content. Free disk space may differ.')),
                for (final pair in plan.entries)
                  RSheetText('${chats[pair.copy.peer]!.name} · ${reviewLabels[pair.copy.id]}\n'
                      '${_tr("Se păstrează în", "Kept in")} ${chats[pair.keep.peer]!.name}'),
                RSheetText(_tr(
                    'Se șterg definitiv numai copiile locale de mai sus. Mesajele și textele rămân, dar fișierele nu se vor mai deschide din aceste mesaje. Copiile externe și transferurile rămân intacte.',
                    'Only the local copies above will be permanently removed. Messages and captions remain, but those messages will no longer open their files. External copies and transfers are untouched.')),
                RBtn(text: _tr('Confirmă ștergerea copiilor locale', 'Confirm local copy removal'),
                    onTap: () => confirmCopies(plan)),
              ],
              RBtn(text: t('cancel'), onTap: () => setState(discardReview)),
            ],
            if (selecting && phase == 'missing' && core.mesh is MeshBridge) ...[
              RSheetText(t('backupLimit231')),
              RBtn(text: t('backupFind229'), onTap: sameSearch && selectedCount > 0 &&
                  selectedCount == picked.length ? () => recover(recoveryFiles) : null),
            ],
            if (selecting && chosen.isNotEmpty)
              RSheetText(chosen.map((item) => '${chats[item.peer]!.name} · ${item.name}').join('\n')),
            if (window.isNotEmpty)
              RBtn(sm: true, text: selecting
                  ? '${_tr("Gata", "Done")} · $selectedCount · ${fileSizeLabel(sum)}'
                  : _tr('Selectează mai multe', 'Select multiple'),
                onTap: () => setState(() { selecting = !selecting; picked.clear(); discardReview(); })),
            if (thumbs.isNotEmpty && state.settings['hidePreviews'] != true)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final item in window)
                  if (thumbs[item.id] case final image?)
                    Semantics(button: true, label: chats[item.peer]!.name,
                      child: GestureDetector(onTap: () => selectOrOpen(item),
                        child: ClipRRect(borderRadius: BorderRadius.circular(12),
                          child: RawImage(image: image, width: 82, height: 82, fit: BoxFit.cover)))),
              ]),
            SizedBox(key: resultsAnchor, height: 1),
            RSection('${_tr("Rezultate", "Matches")} · ${skipped + start + window.length}'),
            if (!completeIndex && pages.isEmpty && (order != null || recent.length >= cacheLimit))
              RSheetText(_tr('Compararea include toate paginile și poate dura.',
                  'Comparison covers all pages and may take some time.')),
            for (final item in window) ...[
              REntry(item.kind == 'image' ? LucideIcons.picture : LucideIcons.folder,
                item.name.isEmpty ? types[item.kind]! : item.name,
                trailing: selecting ? RBadge(picked.containsKey(item.id) ? '✓' : '○') : null,
                subtitle: RHint([
                  chats[item.peer]!.name, types[item.kind]!, fileSizeLabel(item.size),
                  if (item.ts > 0 && item.ts < 8640000000000000)
                    DateTime.fromMillisecondsSinceEpoch(item.ts).toString().split(' ').first,
                  if (duplicates.contains(hashes[item.id])) _tr('Conținut identic', 'Identical content'),
                ].join(' · ')),
                onTap: () => selectOrOpen(item)),
              if (item.transfer == 'missing' && !selecting && core.mesh is MeshBridge &&
                  item.blob != null && item.size <= AttachmentRecovery.maxBytes)
                RBtn(text: t('backupFind229'), sm: true, kind: RBtnKind.ghost,
                    onTap: sameSearch ? () => recover([
                      (peer: item.peer, id: item.id, blob: item.blob!, size: item.size),
                    ]) : null),
            ],
            if (pages.isNotEmpty || start > 0)
              RBtn(text: _tr('Pagina anterioară', 'Previous page'), onTap: running ? null : () {
                if (start > 0) {
                  if (reusable) {
                    unawaited(moveWindow(recent, start - 96));
                  } else {
                    unawaited(scan());
                  }
                  return;
                }
                pages.removeLast();
                unawaited(scan(paging: true, back: true));
              }),
            if (window.isNotEmpty && more)
              RBtn(text: cachedNext && shown < 96
                  ? _tr('Mai multe', 'Show more') : _tr('Pagina următoare', 'Next page'),
                  onTap: running ? null : advance),
          ],
          RBtn(text: t('close'), kind: RBtnKind.ghost, onTap: () => Navigator.pop(context)),
        ],
      )));
    },
  );
}
