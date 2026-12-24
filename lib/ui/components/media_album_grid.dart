import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../core/media_album.dart';
import '../../translations.dart';
import 'video_preview.dart';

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
        (m.from == 'me' && m.status != 'delivered') ||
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
                const ColoredBox(color: Color(0xff242832)),
                if (a.kind == 'video')
                  VideoPreview(a, compact: true)
                else if (image != null)
                  Image.memory(
                    image,
                    fit: BoxFit.cover,
                    cacheWidth: 420,
                    errorBuilder: (_, _, _) =>
                        Center(child: Text(t('mediaMissing'))),
                  )
                else
                  const Center(
                    child: Icon(Icons.image_outlined, color: Colors.white),
                  ),
                if (more)
                  ColoredBox(
                    color: const Color(0x88000000),
                    child: Center(
                      child: Text(
                        '+${count - 5}',
                        style: const TextStyle(
                          color: Colors.white,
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
      width: 300,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final n in rows) ...[
              if (pos != 0) const SizedBox(height: 2),
              AspectRatio(
                aspectRatio: n == 1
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
