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

class _TransferCenterState extends State<TransferCenter> {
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
  bool oldest = false;
  String? phase;
  final picked = <String>{};
  final hashes = <String, String>{};
  final pages = <(int, String)>[];
  static const pageSize = 24;
  static const cacheLimit = 2048;
  int offset = 0, shown = pageSize, revision = -1;
  bool completeIndex = false;
  String? scannedQuery;
  int checked = 0, unavailable = 0;
  bool compared = false;

  bool get reusable => allowed && completeIndex && !running &&
      scannedQuery == search.text.trim() && revision == core.db.catalogRevision;

  Future<void> moveWindow(List<AttachmentInfo> recent, int next) async {
    if (!reusable || next < 0 || next >= recent.length) return;
    final ticket = ++generation;
    releaseImages();
    setState(() {
      offset = next;
      shown = pageSize;
      picked.clear();
      selecting = false;
    });
    if (kind == 'image' && state.settings['hidePreviews'] != true) {
      await preview(recent.skip(offset).take(pageSize)
          .where((f) => f.blob != null && f.size <= 4194304).toList(),
          () => ticket == generation && reusable);
    }
  }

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

  Future<void> compareFiles(List<AttachmentInfo> items) async {
    if (!reusable) return;
    final ticket = ++generation;
    final db = core.db;
    bool valid() => ticket == generation && allowed && identical(core.dbOrNull, db) &&
        revision == db.catalogRevision;
    final sizes = <int, int>{};
    for (final item in items) {
      sizes[item.size] = (sizes[item.size] ?? 0) + 1;
    }
    setState(() {
      running = true;
      checked = unavailable = 0;
      compared = false;
    });
    try {
      for (final item in items) {
        if (!valid()) return;
        final chat = core.chatOf(item.peer);
        if (sizes[item.size] == 1 || chat == null) continue;
        bool current() => valid() && visible(chat) && !hidden(chat, item.id);
        if (!current()) continue;
        String? hash = hashes[item.id];
        try {
          if (hash == null && item.blob != null && item.size <= 20971520) {
            final bytes = await db.getBin('blobs', item.blob!);
            if (current() && bytes != null && bytes.length == item.size) {
              hash = await compute(_digest, bytes);
            }
          }
          if (hash == null && current()) {
            hash = await core.xftp.localDigest(item.peer, item.id, item.size, current);
          }
        } catch (_) {
          // Missing or unauthenticated files are never marked as identical.
        }
        if (!current()) continue;
        if (hash != null) {
          hashes[item.id] = hash;
          checked++;
        } else {
          unavailable++;
        }
        if ((checked + unavailable) % 8 == 0) setState(() {});
      }
    } finally {
      if (mounted && ticket == generation) {
        final ok = valid();
        setState(() {
          running = false;
          compared = ok;
          if (!ok) hashes.clear();
        });
      }
    }
  }
  int order(AttachmentInfo a, AttachmentInfo b) =>
      compareFilePosition(a.ts, a.id, b.ts, b.id, oldestFirst: oldest);

  void selectOrOpen(AttachmentInfo item) {
    final chat = core.chatOf(item.peer);
    if (chat == null || !visible(chat) || hidden(chat, item.id)) return;
    if (selecting) {
      setState(() {
        if (!picked.add(item.id)) picked.remove(item.id);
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
      summaries.clear();
      running = scanned = failed = false;
      selected = kind = phase = null;
      month = large = oldest = false;
      pages.clear();
    });
  }

  @override
  void dispose() {
    generation++;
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

  void pickingReset() {
    confirmClean = selecting = false;
    picked.clear();
    hashes.clear();
    compared = completeIndex = false;
    offset = 0;
    shown = pageSize;
  }

  Future<void> scan({bool paging = false}) async {
    if (!allowed || running) return;
    final db = core.db;
    final ticket = ++generation;
    releaseImages();
    if (!paging) pages.clear();
    final query = search.text.trim();
    scannedQuery = query;
    revision = db.catalogRevision;
    final since = month ? DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch : 0;
    bool current() => ticket == generation && allowed && identical(core.dbOrNull, db);
    setState(() {
      traffic = null;
      storage = null;
      stale = 0;
      pickingReset();
      summaries.clear();
      running = true;
      scanned = failed = false;
    });
    try {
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
      final chats = state.chats.toList();
      var remaining = cacheLimit;
      var complete = !paging;
      for (final chat in chats) {
        if (!current()) return;
        if (!visible(chat) || (selected != null && chat.id != selected)) continue;
        final data = await db.fileSummary(chat.id,
            current: () => current() && visible(chat),
            hidden: (id) => hidden(chat, id),
            query: query, kind: kind, oldestFirst: oldest, transfer: phase,
            since: since, minBytes: large ? 10485760 : 0, limit: remaining < pageSize ? pageSize : remaining,
            after: pages.lastOrNull);
        if (!current()) return;
        if (data != null && data.count > 0 && visible(chat)) {
          summaries[chat.id] = data;
          remaining -= data.recent.length;
          if (data.matches > data.recent.length || remaining < 0) complete = false;
        }
      }
      if (!current()) return;
      completeIndex = complete && revision == db.catalogRevision;
      final listed = summaries.values.expand((s) => s.recent).toList()..sort(order);
      final window = listed.take(pageSize).toList();
      final sizes = <int, int>{};
      for (final item in window) {
        sizes[item.size] = (sizes[item.size] ?? 0) + 1;
      }
      for (final item in window) {
        if (!current()) return;
        if (sizes[item.size] == 1 || item.blob == null || item.size > 20971520) continue;
        final chat = core.chatOf(item.peer);
        if (chat == null || !visible(chat) || hidden(chat, item.id)) continue;
        try {
          final bytes = await db.getBin('blobs', item.blob!);
          if (!current()) return;
          if (bytes == null || bytes.length != item.size) continue;
          final hash = await compute(_digest, bytes);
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
        for (final e in totals)
          for (final item in e.value.recent)
            if (!hidden(chats[e.key]!, item.id)) item,
      ]..sort(order);
      final start = offset < recent.length ? offset : 0;
      final window = recent.skip(start).take(shown).toList();
      final chosen = window.where((f) => picked.contains(f.id));
      final sum = chosen.fold<int>(0, (n, f) => n + f.size);
      final more = totals.fold<int>(0, (n, e) => n + e.value.matches) > start + shown;
      final seen = <String>{};
      final duplicates = <String>{
        for (final f in recent)
          if (hashes[f.id] case final hash?)
            if (!seen.add(hash)) hash,
      };
      final types = <String?, String>{
        null: _tr('Toate', 'All'), 'image': _tr('Foto', 'Photos'),
        'video': 'Video', 'audio': 'Audio', 'file': _tr('Fișiere', 'Files'),
      };
      return NotificationListener<ScrollUpdateNotification>(
        onNotification: (event) {
          if (event.depth == 0 && (event.scrollDelta ?? 0) > 0 &&
              event.metrics.extentAfter < 160 && more && reusable && shown < 96) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && reusable && !selecting) unawaited(extend(recent));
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
              (_tr('Vechi întâi', 'Oldest first'), oldest, () => oldest = !oldest),
            ])
              RBtn(sm: true, text: label, kind: activeFilter ? RBtnKind.primary : RBtnKind.ghost,
                onTap: running ? null : () => filter(change)),
          ]),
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
            if (reusable && recent.length > 1)
              RBtn(sm: true, text: _tr('Compară toate rezultatele', 'Compare all results'),
                onTap: () => compareFiles(recent)),
            if (compared && reusable)
              RSheetText('${_tr("Verificate", "Checked")} · $checked · ${_tr("Indisponibile", "Unavailable")} · $unavailable'),
            if (window.isNotEmpty)
              RBtn(sm: true, text: selecting
                  ? '${_tr("Gata", "Done")} · ${chosen.length} · ${fileSizeLabel(sum)}'
                  : _tr('Selectează mai multe', 'Select multiple'),
                onTap: () => setState(() { selecting = !selecting; picked.clear(); })),
            if (thumbs.isNotEmpty && state.settings['hidePreviews'] != true)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final item in window)
                  if (thumbs[item.id] case final image?)
                    Semantics(button: true, label: chats[item.peer]!.name,
                      child: GestureDetector(onTap: () => selectOrOpen(item),
                        child: ClipRRect(borderRadius: BorderRadius.circular(12),
                          child: RawImage(image: image, width: 82, height: 82, fit: BoxFit.cover)))),
              ]),
            RSection('${_tr("Rezultate", "Matches")} · ${pages.isEmpty ? start + window.length : pages.length * pageSize + window.length}'),
            if (!completeIndex && pages.isEmpty && recent.length >= cacheLimit)
              RSheetText(_tr('Restrânge filtrele pentru a compara fișierele.',
                  'Narrow the filters to compare files.')),
            for (final item in window)
              REntry(item.kind == 'image' ? LucideIcons.picture : LucideIcons.folder,
                item.name.isEmpty ? types[item.kind]! : item.name,
                trailing: selecting ? RBadge(picked.contains(item.id) ? '✓' : '○') : null,
                subtitle: RHint([
                  chats[item.peer]!.name, types[item.kind]!, fileSizeLabel(item.size),
                  if (item.ts > 0 && item.ts < 8640000000000000)
                    DateTime.fromMillisecondsSinceEpoch(item.ts).toString().split(' ').first,
                  if (duplicates.contains(hashes[item.id])) _tr('Conținut identic', 'Identical content'),
                ].join(' · ')),
                onTap: () => selectOrOpen(item)),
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
                unawaited(scan(paging: true));
              }),
            if (window.isNotEmpty && more)
              RBtn(text: reusable && shown < 96
                  ? _tr('Mai multe', 'Show more') : _tr('Pagina următoare', 'Next page'), onTap: running ? null : () {
                if (reusable && shown < 96) {
                  unawaited(extend(recent));
                  return;
                }
                if (reusable) {
                  unawaited(moveWindow(recent, start + shown));
                  return;
                }
                pages.add((window.last.ts, window.last.id));
                unawaited(scan(paging: true));
              }),
          ],
          RBtn(text: t('close'), kind: RBtnKind.ghost, onTap: () => Navigator.pop(context)),
        ],
      )));
    },
  );
}
