import 'dart:typed_data';
import '../../core/app_instances.dart' as api;
import '../shared_widgets.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../core/media_album.dart';
import '../../translations.dart';
import 'video_preview.dart';
import 'message_receipt.dart';

/// Group only adjacent authenticated attachments. Old clients and standalone
/// photos have no batch tag and keep their original bubbles.
List<Msg> albumAt(List<Msg> list, int start) {
  final first = list[start];
  final prefix = albumTag(first['album'])?.substring(0, 32);
  if (prefix == null) return const [];
  final batch = <String, Msg>{};
  for (final m in list.skip(start).take(10)) {
    final tag = albumTag(m['album']);
    if (tag == null ||
        !tag.startsWith(prefix) ||
        batch.containsKey(tag) ||
        m.chatId != first.chatId ||
        m.from != first.from ||
        m.unsent ||
        m.attachmentMissing ||
        (m.from == 'me' &&
            !const {'sending', 'encrypting', 'delivered'}.contains(m.status)) ||
        !const {'image', 'video'}.contains(m.att?.kind)) {
      break;
    }
    batch[tag] = m;
  }
  if (batch.length < 2) return const [];
  final sorted = (batch.keys.toList()..sort()).map((k) => batch[k]!).toList();
  if (sorted.skip(1).any((m) => m.re != null) ||
      sorted.take(sorted.length - 1).any((m) => m.text?.isNotEmpty == true)) {
    return const [];
  }
  return sorted;
}

/// The album cannot claim more than its least advanced attachment.
Msg albumReceipt(List<Msg> album) => album.reduce(
  (a, b) => ReceiptState.forMessage(a).index < ReceiptState.forMessage(b).index
      ? a
      : b,
);

class MediaAlbumGrid extends StatelessWidget {
  const MediaAlbumGrid({
    super.key,
    required this.items,
    required this.open,
    required this.actions,
    required this.expanded,
    required this.expand,
    required this.tileKey,
  });
  final List<Msg> items;
  final ValueChanged<Msg> open, actions;
  final Key? Function(Msg) tileKey;
  final bool expanded;
  final VoidCallback expand;
  @override
  Widget build(BuildContext context) {
    final count = items.length;
    final c = context.rc;
    final outgoing = items.first.from == 'me';
    final background = outgoing ? c.action : c.surface2;
    final foreground = outgoing ? c.onAction : c.text;
    final tileColor = Color.lerp(background, c.bg, 0.28)!;
    final rows = count == 2
        ? [2]
        : count == 3
        ? [1, 2]
        : count == 4
        ? [2, 2]
        : !expanded || count == 5
        ? [2, 3]
        : switch (count) {
            6 => [3, 3],
            7 => [2, 2, 3],
            8 => [2, 3, 3],
            9 => [3, 3, 3],
            _ => [2, 2, 3, 3],
          };
    int pos = 0;
    Widget tile(int i) {
      final m = items[i], a = m.att!;
      final more = i == 4 && !expanded && count > 5;
      final image = a.bytes;
      return Expanded(
        child: GestureDetector(
          key: tileKey(m),
          behavior: HitTestBehavior.opaque,
          onTap: more ? expand : () => open(m),
          onLongPress: () => actions(m),
          onSecondaryTap: () => actions(m),
          child: Semantics(
            button: true,
            label:
                '${t(a.kind == "video" ? "videoMessage" : "photoMessage")} ${i + 1}/$count',
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: tileColor),
                if (a.kind == 'video')
                  VideoPreview(a, compact: true)
                else if (image != null)
                  _albumImage(image, foreground)
                else if (a.attId != null)
                  _StoredThumb(
                    key: ValueKey((m.chatId, m.id, a.attId)),
                    attachment: a,
                    foreground: foreground,
                  )
                else
                  Center(child: Lucide(LucideIcons.picture, color: foreground)),
                if (more)
                  ColoredBox(
                    color: background.withValues(alpha: .76),
                    child: Center(
                      child: Text(
                        '+${count - 5}',
                        style: TextStyle(
                          color: foreground,
                          fontSize: 23,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: 240,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final n in rows) ...[
              if (pos != 0) const SizedBox(height: 2),
              AspectRatio(
                aspectRatio: count == 2
                    ? 1.25
                    : n == 1
                    ? 1.8
                    : n == 2
                    ? 2
                    : 3,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = 0; j < n; j++) ...[
                      if (j != 0) const SizedBox(width: 2),
                      tile(pos++),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Widget _albumImage(Uint8List bytes, Color foreground) => Image(
  image: ResizeImage(
    MemoryImage(bytes),
    width: 480,
    height: 480,
    policy: ResizeImagePolicy.fit,
  ),
  fit: BoxFit.cover,
  errorBuilder: (_, _, _) =>
      Center(child: Lucide(LucideIcons.circleAlert, color: foreground)),
);

class _StoredThumb extends StatefulWidget {
  const _StoredThumb({
    required super.key,
    required this.attachment,
    required this.foreground,
  });
  final Att attachment;
  final Color foreground;
  @override
  State<_StoredThumb> createState() => _StoredThumbState();
}

class _StoredThumbState extends State<_StoredThumb> {
  late final read = api.core.readMedia(widget.attachment);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: read,
    builder: (context, result) {
      final bytes = result.data;
      if (bytes == null) {
        return Center(
          child: Lucide(
            result.connectionState == ConnectionState.done
                ? LucideIcons.circleAlert
                : LucideIcons.picture,
            color: widget.foreground,
          ),
        );
      }
      return _albumImage(bytes, widget.foreground);
    },
  );
}
