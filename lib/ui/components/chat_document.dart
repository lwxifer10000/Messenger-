import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../core/direct_document.dart';
import '../../core/media_album.dart';
import '../../core/app_instances.dart' as api;
import '../../translations.dart';
import '../../services/file_guard.dart';
import 'privacy_prompt.dart';
import 'message_receipt.dart';
import '../../util/document_name.dart';
import '../../data/attachment_file_cache.dart' show deleteMedia;
import '../shared_widgets.dart';
import '../ui_request_state.dart' show toast;

const fileIcon = LucideData('Document', [
  0,
  14,
  2,
  1,
  6,
  2,
  3,
  4,
  2,
  4,
  4,
  1,
  4,
  20,
  3,
  4,
  22,
  6,
  22,
  1,
  18,
  22,
  3,
  20,
  22,
  20,
  20,
  1,
  20,
  8,
  5,
  0,
  14,
  2,
  1,
  14,
  8,
  1,
  20,
  8,
  0,
  8,
  12,
  1,
  16,
  12,
  0,
  8,
  16,
  1,
  13,
  16,
]);

String fileSizeLabel(int size) {
  if (size < 1024) return '$size B';
  if (size >= 1000000000) {
    final value = (size / 1000000000).toStringAsFixed(2);
    return "${locale.value == 'ro' ? value.replaceAll('.', ',') : value} GB";
  }
  final large = size >= 1048576;
  final value = (size / (large ? 1048576 : 1024)).toStringAsFixed(1);
  final number = locale.value == 'ro' ? value.replaceAll('.', ',') : value;
  return '$number ${large ? 'MiB' : 'KiB'}';
}

class ChatDocuments {
  static const channel = documentChannel;
  // The Android picker returns only cache paths for inline media and
  // one opaque source token for direct transfers, never the media bytes.
  static Future<void> pickGallery({
    required DirectDocuments documents,
    required String peer,
    required int slots,
    bool videos = false,
    bool camera = false,
    List<({int id, bool video})>? recent,
    required bool direct,
    required bool Function() stillHere,
    required void Function(String path, String mime) onInline,
    required void Function(String message) onError,
  }) async {
    if (slots <= 0) return;
    if (documents.busy) return onError('streamBusy');
    final stream = direct && documents.preferInternet(peer);
    final items = await channel.invokeListMethod<Object?>('pickGallery', {
      'large': direct,
      'videos': videos,
      if (camera) 'camera': true,
      if (recent != null && recent.length == 1) 'recent': recent.single.id,
      if (recent != null && recent.length > 1)
        'recents': [
          for (final it in recent) {'id': it.id, 'video': it.video},
        ],
      'stream': stream,
      'limit': slots,
    });
    final album = stream && (items?.length ?? 0) > 1 ? newAlbum() : null;
    var index = 0;
    for (final item in items ?? const []) {
      if (item is! Map) continue;
      final token = item['token'], path = item['path'], type = item['type'];
      final size = item['size'], error = item['error'];
      String? issue;
      if (error is String) {
        issue = error;
      } else if (size is! int ||
          size <= 0 ||
          type is! String ||
          !(type.startsWith('image/') || type.startsWith('video/'))) {
        issue = 'documentError';
      } else if (size > otherFileMax) {
        issue = 'galleryLimit';
      } else if (stillHere()) {
        if (token is String && direct && (stream || size > inlineFileMax)) {
          final frame = item['frame'], duration = item['durationMs'];
          if (documents.stage(
            peer,
            documentName(item['name']),
            size,
            token,
            photo: type.startsWith('image/'),
            album: album == null ? null : '$album:${index++}',
            preview: frame is Uint8List && frame.length <= 512 * 1024
                ? frame
                : null,
            durationMs: duration is int && duration > 0 ? duration : null,
          )) {
            continue;
          }
          issue = documents.busy ? 'streamBusy' : 'streamRoute';
        } else if (path is String && size <= inlineFileMax && !stream) {
          onInline(path, type);
          continue;
        } else {
          issue = 'documentError';
        }
      }
      if (token is String) await documents.discard(token);
      if (path is String) await deleteMedia(path);
      if (issue != null && stillHere()) onError(issue);
    }
  }

  static Future<({String name, Uint8List bytes})?> pick({
    bool stream = false,
    void Function(String, int, String)? onLarge,
  }) async {
    final raw = await channel.invokeMapMethod<String, Object?>('pick', {
      'large': onLarge != null,
      'stream': stream,
    });
    if (raw == null) return null;
    final size = raw['size'], token = raw['token'];
    if (onLarge != null &&
        size is int &&
        (size > api.maxFile || (stream && size > 0)) &&
        token is String) {
      onLarge(documentName(raw['name']), size, token);
      return null;
    }
    if (stream) throw const FormatException();
    final bytes = raw['bytes'];
    if (bytes is! Uint8List) throw const FormatException();
    if (bytes.length > api.maxFile) throw PlatformException(code: 'too_big');
    return (name: documentName(raw['name']), bytes: bytes);
  }

  static Future<Uint8List?> read(Att att) async {
    final bytes = att.bytes ?? await api.core.readMedia(att);
    if (bytes == null) return null;
    if (bytes.length != att.size || bytes.length > api.maxFile) {
      throw const FormatException();
    }
    return bytes;
  }

  static Future<bool> save(BuildContext context, Att att) async {
    final bytes = await read(att);
    if (bytes == null) throw const FormatException();
    if (!context.mounted) return false;
    return saveBytes(context, att['name'], bytes);
  }

  static Future<bool> allowStreamName(BuildContext context, String name) {
    final finding = inspectFileName(name);
    return finding == null ? Future.value(true) : _allow(context, finding);
  }

  static Future<bool> _allow(BuildContext context, FileFinding finding) async {
    if (finding.quarantine) {
      toast(t('guardQuarantine'));
      return false;
    }
    return confirmPrivacy(context, switch (finding) {
      FileFinding.executable => 'guardApp',
      FileFinding.active => 'guardActive',
      _ => 'guardIncomplete',
    });
  }

  static Future<bool> saveBytes(
    BuildContext context,
    Object? name,
    Uint8List bytes, {
    bool Function()? current,
  }) async {
    if (bytes.length > api.maxFile) throw const FormatException();
    if (!context.mounted || current?.call() == false) return false;
    final finding = inspectFile(
      name is String ? name : 'attachment.bin',
      bytes,
    );
    if (finding != null && !await _allow(context, finding)) return false;
    if (!context.mounted ||
        current?.call() == false ||
        ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    return await channel.invokeMethod<bool>('save', {
          'name': documentName(name),
          'bytes': bytes,
        }) ??
        false;
  }
}

class DocumentBubble extends StatelessWidget {
  const DocumentBubble(
    this.att,
    this.fg,
    this.save, {
    this.play,
    this.actionLabel,
    super.key,
  });
  final Att att;
  final Color fg;
  final VoidCallback? save;
  final VoidCallback? play;
  final String? actionLabel;

  @override
  Widget build(BuildContext context) {
    final action = actionLabel ?? t(play == null ? 'documentSave' : 'play');
    final main = Pressable(
      label: action,
      onTap: play ?? save,
      radius: 12,
      builder: (context, pressed) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: pressed ? fg.withValues(alpha: .08) : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Lucide(
              play == null ? fileIcon : LucideIcons.play,
              size: 27,
              color: fg,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    documentName(att['name']),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: rs(context, RipploText.rowLabel, fg),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${fileSizeLabel(att.size)} · $action',
                    style: rs(context, RipploText.sub, fg),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        width: 230,
        decoration: BoxDecoration(
          color: fg.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: play == null
            ? main
            : Row(
                children: [
                  Expanded(child: main),
                  Container(
                    width: 1,
                    height: 26,
                    color: fg.withValues(alpha: .2),
                  ),
                  RIconBtn(
                    icon: LucideIcons.download,
                    size: 20,
                    color: fg,
                    label: t('documentSave'),
                    onTap: save,
                  ),
                  const SizedBox(width: 3),
                ],
              ),
      ),
    );
  }
}

String transferTime(int seconds) {
  if (seconds < 60) return '$seconds s';
  final minutes = (seconds / 60).ceil();
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final remaining = minutes % 60;
  return remaining == 0 ? '$hours h' : '$hours h $remaining min';
}

class DirectFileBar extends StatelessWidget {
  const DirectFileBar(
    this.documents,
    this.id, {
    super.key,
    this.canAutoReceive,
    this.canReportRead,
  });
  final bool Function()? canAutoReceive, canReportRead;
  final DirectDocuments documents;
  final String id;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: documents,
    builder: (context, _) {
      final f = documents.current;
      if (f == null || f.peer != id) return const SizedBox.shrink();
      final c = context.rc;
      if (f.inHistory && f.outcome != null) return const SizedBox.shrink();
      if (f.incoming && f.askRead && f.outcome == 'documentSaved') {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted &&
              ModalRoute.isCurrentOf(context) != false &&
              canReportRead?.call() == true) {
            documents.visible(f);
          }
        });
      }
      final ready = !f.started && f.outcome == null;
      final showPhoto = ready && f.photo && f.incoming;
      // Do not open an unsolicited peer-to-peer link for a background chat.
      if (showPhoto && f.size <= inlineFileMax && canAutoReceive != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted &&
              ModalRoute.isCurrentOf(context) != false &&
              canAutoReceive!() &&
              identical(documents.current, f)) {
            documents.start(f);
          }
        });
      }
      Future<void> start({bool exportOriginal = false}) async {
        final finding = inspectFileName(f.name);
        if (f.incoming &&
            finding != null &&
            !await ChatDocuments._allow(context, finding)) {
          return;
        }
        if (!context.mounted ||
            !identical(documents.current, f) ||
            f.started ||
            f.outcome != null) {
          return;
        }
        documents.start(f, exportOriginal: exportOriginal);
      }

      final playable =
          f.video &&
          ((!f.incoming && ready) ||
              (f.incoming && f.outcome == 'documentSaved'));
      Future<void> play() async {
        try {
          if (await documents.channel.invokeMethod<bool>('playGallery', {
                'name': f.name,
                'close': t('close'),
                'offerId': f.id,
                if (!f.incoming) 'token': f.token,
              }) ==
              true) {
            return;
          }
        } catch (_) {}
        if (context.mounted) toast(t('videoFailed'));
      }

      final status = f.outcome != null
          ? t(f.outcome!)
          : f.started
          ? (f.done > 0
                ? '${(100 * f.done / f.size).floor()}%'
                : t(f.incoming ? 'documentConfirming' : 'documentPending'))
          : f.photo
          ? t(f.incoming ? 'photoOpenChat' : 'photoSendChat')
          : t(f.incoming ? 'streamIncoming' : 'streamPrompt');
      return Container(
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
        decoration: c.panel(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (f.photo)
                  Lucide(LucideIcons.picture, color: c.actionText, size: 23)
                else if (f.video)
                  Semantics(
                    button: playable,
                    label: playable ? t('play') : t('galleryVideo'),
                    child: GestureDetector(
                      onTap: playable ? play : null,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 58,
                          height: 58,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(
                                color: c.accent.withValues(alpha: .13),
                              ),
                              if (f.preview case final frame?)
                                Image.memory(
                                  frame,
                                  fit: BoxFit.cover,
                                  cacheWidth: 180,
                                  errorBuilder: (_, _, _) =>
                                      const SizedBox.shrink(),
                                ),
                              Center(
                                child: DecoratedBox(
                                  decoration: const BoxDecoration(
                                    color: Color(0x9E101827),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(7),
                                    child: Lucide(
                                      playable
                                          ? LucideIcons.play
                                          : LucideIcons.picture,
                                      size: 16,
                                      color: const Color(0xffffffff),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Lucide(fileIcon, color: c.actionText, size: 21),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        documents.remaining > 0
                            ? '${f.name}  +${documents.remaining}'
                            : f.name,
                        style: rs(context, RipploText.rowLabel),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        [
                          fileSizeLabel(f.size),
                          if (f.durationMs case final duration?)
                            transferTime((duration / 1000).ceil()),
                          if (f.internet) 'Internet',
                          status,
                        ].join(' · '),
                        style: TextStyle(color: c.text2, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (!f.incoming && f.outcome == 'status_delivered')
                  MessageReceipt(
                    state: f.readByPeer
                        ? ReceiptState.read
                        : ReceiptState.delivered,
                    sending: false,
                    color: c.text2,
                    label: f.readByPeer ? t('readByPeer') : status,
                  ),
                if (showPhoto) ...[
                  if (f.size > inlineFileMax)
                    RIconBtn(
                      icon: LucideIcons.download,
                      label: t('documentSave'),
                      onTap: () => start(exportOriginal: true),
                    ),
                  RIconBtn(
                    icon: LucideIcons.picture,
                    label: t('photoOpenChat'),
                    onTap: () => start(),
                  ),
                ] else if (ready && f.video)
                  Pressable(
                    label: t(f.incoming ? 'documentSave' : 'send'),
                    onTap: () => start(),
                    builder: (_, down) => Container(
                      width: kBtnMin,
                      height: kBtnMin,
                      decoration: BoxDecoration(
                        color: down
                            ? Color.lerp(c.action, c.onAction, .10)
                            : c.action,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Lucide(
                        f.incoming ? LucideIcons.download : LucideIcons.send,
                        color: c.onAction,
                        size: 20,
                      ),
                    ),
                  )
                else if (ready)
                  RIconBtn(
                    icon: f.incoming ? LucideIcons.download : LucideIcons.send,
                    label: t(f.incoming ? 'documentSave' : 'send'),
                    onTap: () => start(),
                  ),
                RIconBtn(
                  icon: LucideIcons.x,
                  label: t(f.outcome == null ? 'cancel' : 'close'),
                  onTap: () => documents.cancel(),
                ),
              ],
            ),
            if (showPhoto && f.size > inlineFileMax)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  t('photoLargeChat'),
                  style: TextStyle(fontSize: 13, color: c.text2),
                ),
              ),
            if (ready && f.config?.relayOnly == true)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Text(
                  t('streamTurn'),
                  style: TextStyle(fontSize: 13, color: c.warn),
                ),
              ),
            if (f.started &&
                f.outcome == null &&
                (f.recovering || f.remainingSeconds != null))
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 8),
                child: Text(
                  f.recovering
                      ? t('streamRecovery')
                      : [
                          '${fileSizeLabel(f.bytesPerSecond)}/s',
                          t('streamEta', {
                            'time': transferTime(f.remainingSeconds!),
                          }),
                        ].join(' · '),
                  style: TextStyle(
                    color: f.recovering ? c.warn : c.text2,
                    fontSize: 13,
                  ),
                ),
              ),
            if (f.started && f.outcome == null && f.done > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: ColoredBox(
                    color: c.surface2,
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: (f.done / f.size).clamp(0, 1),
                      child: Container(
                        height: 4,
                        color: f.recovering ? c.warn : c.accent,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
