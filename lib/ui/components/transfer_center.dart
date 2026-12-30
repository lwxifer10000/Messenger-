import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/direct_document.dart' show documentChannel;
import '../../core/messenger_core.dart' show Core;
import '../../data/app_database.dart';
import '../../data/attachment_file_cache.dart' show playbackEpoch;
import '../../translations.dart';
import '../shared_widgets.dart';
import 'chat_document.dart' show fileSizeLabel, transferTime;
import 'outbox_sheet.dart';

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
      ui.Codec? codec;
      try {
        final bytes = await core.db.getBin('blobs', item.blob!);
        if (!current()) return;
        if (bytes == null || bytes.length != item.size) continue;
        codec = await ui.instantiateImageCodec(bytes,
            targetWidth: 160, targetHeight: 160, allowUpscaling: false);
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
      }
    }
  }
  (int, int)? traffic;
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
      summaries.clear();
      running = scanned = failed = false;
      selected = null;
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

  Future<void> scan() async {
    if (!allowed || running) return;
    final db = core.db;
    final ticket = ++generation;
    releaseImages();
    final query = search.text.trim();
    bool current() => ticket == generation && allowed && identical(core.dbOrNull, db);
    setState(() {
      traffic = null;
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
      final chats = state.chats.toList();
      for (final chat in chats) {
        if (!current()) return;
        if (!visible(chat) || (selected != null && chat.id != selected)) continue;
        final data = await db.fileSummary(chat.id,
            current: () => current() && visible(chat),
            hidden: (id) => hidden(chat, id),
            query: query, kind: kind);
        if (!current()) return;
        if (data != null && data.count > 0 && visible(chat)) {
          summaries[chat.id] = data;
        }
      }
      if (current() && kind == 'image' && state.settings['hidePreviews'] != true) {
        final photos = [
          for (final s in summaries.values)
            for (final f in s.recent)
              if (f.blob != null && f.size <= 4 * 1024 * 1024) f,
        ]..sort((a, b) => b.ts.compareTo(a.ts));
        await preview(photos.take(9).toList(), current);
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
      final queued = state.outbox.values.where((m) =>
          !m.unsent && chats.containsKey(m.chatId)).length;
      final files = core.xftp.pending.where((m) => chats.containsKey(m.chatId) &&
          !hidden(chats[m.chatId]!, m.id)).toList();
      final totals = summaries.entries.where((e) => chats.containsKey(e.key)).toList()
        ..sort((a, b) => b.value.bytes.compareTo(a.value.bytes));
      final recent = [
        for (final e in totals)
          for (final item in e.value.recent)
            if (!hidden(chats[e.key]!, item.id)) item,
      ]..sort((a, b) => b.ts.compareTo(a.ts));
      final types = <String?, String>{
        null: _tr('Toate', 'All'), 'image': _tr('Foto', 'Photos'),
        'video': 'Video', 'audio': 'Audio', 'file': _tr('Fișiere', 'Files'),
      };
      return SettingsStyle(child: RSheet(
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
                  if (m['xfReceiptPending'] == true) _tr('Confirmare', 'Receipt'),
                ].join(' · '))),
          ]),
          RSection(_tr('Galerie și spațiu', 'Gallery and storage')),
          RSheetText(_tr('Analiză locală la cerere. Dimensiunile sunt cele ale atașamentelor din istoric, fără traficul de rețea sau spațiul liber pe disc.',
              'On-demand local scan. Sizes describe attachments in history. Network overhead and free disk space are excluded.')),
          if (traffic case (final rx, final tx))
            RSheetText('${_tr("Trafic total al aplicației de la pornirea telefonului", "App traffic since device boot")} · ↓ ${fileSizeLabel(rx)} · ↑ ${fileSizeLabel(tx)}'),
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
                onTap: () {
                  selected = e.key;
                  unawaited(scan());
                }),
            if (thumbs.isNotEmpty && state.settings['hidePreviews'] != true)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final item in recent.take(60))
                  if (thumbs[item.id] case final image?)
                    Semantics(button: true, label: chats[item.peer]!.name,
                      child: GestureDetector(onTap: () => open(item.peer),
                        child: ClipRRect(borderRadius: BorderRadius.circular(12),
                          child: RawImage(image: image, width: 82, height: 82, fit: BoxFit.cover)))),
              ]),
            RSection(_tr('Rezultate recente', 'Recent matches')),
            for (final item in recent.take(60))
              REntry(item.kind == 'image' ? LucideIcons.picture : LucideIcons.folder,
                item.name.isEmpty ? types[item.kind]! : item.name,
                subtitle: RHint('${chats[item.peer]!.name} · ${types[item.kind]} · ${fileSizeLabel(item.size)}'),
                onTap: () => open(item.peer)),
          ],
          RBtn(text: t('close'), kind: RBtnKind.ghost, onTap: () => Navigator.pop(context)),
        ],
      ));
    },
  );
}
