import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../core/app_instances.dart' as api;
import '../../translations.dart';
import '../../util/document_name.dart';
import '../shared_widgets.dart';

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
  final large = size >= 1048576;
  final value = (size / (large ? 1048576 : 1024)).toStringAsFixed(1);
  final number = locale.value == 'ro' ? value.replaceAll('.', ',') : value;
  return '$number ${large ? 'MiB' : 'KiB'}';
}

class ChatDocuments {
  static const channel = MethodChannel('messenger/documents');
  static Future<({String name, Uint8List bytes})?> pick() async {
    final raw = await channel.invokeMapMethod<String, Object?>('pick');
    if (raw == null) return null;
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

  static Future<bool> save(Att att) async {
    final bytes = await read(att);
    if (bytes == null) throw const FormatException();
    return saveBytes(att['name'], bytes);
  }

  static Future<bool> saveBytes(Object? name, Uint8List bytes) async {
    if (bytes.length > api.maxFile) throw const FormatException();
    return await channel.invokeMethod<bool>('save', {
          'name': documentName(name),
          'bytes': bytes,
        }) ??
        false;
  }
}

class DocumentBubble extends StatelessWidget {
  const DocumentBubble(this.att, this.fg, this.save, {this.play, super.key});
  final Att att;
  final Color fg;
  final VoidCallback save;
  final VoidCallback? play;

  @override
  Widget build(BuildContext context) {
    final action = t(play == null ? 'documentSave' : 'play');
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
