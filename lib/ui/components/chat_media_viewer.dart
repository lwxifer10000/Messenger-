import 'dart:io';
import 'dart:typed_data';
import '../../core/app_instances.dart' as api;
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';
import 'chat_video.dart';

Widget missingPhotoThumbnail(
  BuildContext context,
  Object error,
  StackTrace? stack,
) => Center(
  child: Semantics(
    label: t('mediaMissing'),
    child: Lucide(LucideIcons.circleAlert, size: 22, color: context.rc.text2),
  ),
);

Widget _missingPhoto(BuildContext context, Object error, StackTrace? stack) =>
    Text(
      t('mediaMissing'),
      textAlign: TextAlign.center,
      style: rs(context, RipploText.body, const Color(0xFFFFFFFF)),
    );

/// Shared full-screen overlay for chat messages and the contact's media grid.
class ChatMediaViewer extends StatelessWidget {
  const ChatMediaViewer({
    super.key,
    required this.message,
    this.album,
    this.onViewed,
    required this.close,
  });

  final Msg message;
  final ValueChanged<Msg>? onViewed;
  final List<Msg>? album;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final att = message.att;
    if (message.unsent || att == null) return const SizedBox.shrink();
    if (album case final items? when items.length > 1) {
      return Positioned.fill(
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && !ui.hasSheet) close();
          },
          child: _AlbumPages(
            items: items,
            onViewed: onViewed,
            initial: items.indexOf(message),
            close: close,
          ),
        ),
      );
    }
    final videoMime = chatVideoMime(att);
    if (videoMime == null &&
        (att.kind != 'image' || (att.bytes == null && att.path == null))) {
      return const SizedBox.shrink();
    }
    final pad = MediaQuery.paddingOf(context);
    return Positioned.fill(
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !ui.hasSheet) close();
        },
        child: Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (videoMime != null)
                ChatVideoViewer(attachment: att, mime: videoMime)
              else
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: close,
                  child: Container(
                    color: const Color(0xEB000000),
                    padding: EdgeInsets.fromLTRB(
                      12,
                      pad.top + 56,
                      12,
                      pad.bottom + 12,
                    ),
                    alignment: Alignment.center,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: att.bytes == null
                          ? Image.file(
                              File(att.path!),
                              fit: BoxFit.contain,
                              errorBuilder: _missingPhoto,
                            )
                          : Image.memory(
                              att.bytes!,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              errorBuilder: _missingPhoto,
                            ),
                    ),
                  ),
                ),
              Positioned(
                top: pad.top + 8,
                right: pad.right + 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: videoMime != null ? const Color(0x99000000) : null,
                  ),
                  child: RIconBtn(
                    icon: LucideIcons.x,
                    size: 24,
                    stroke: 2,
                    color: const Color(0xFFFFFFFF),
                    label: t('close'),
                    onTap: close,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AlbumPages extends StatefulWidget {
  const _AlbumPages({
    required this.items,
    this.onViewed,
    required this.initial,
    required this.close,
  });
  final List<Msg> items;
  final ValueChanged<Msg>? onViewed;
  final int initial;
  final VoidCallback close;
  @override
  State<_AlbumPages> createState() => _AlbumPagesState();
}

class _AlbumPagesState extends State<_AlbumPages> {
  late int index = widget.initial;
  late final pages = PageController(initialPage: index, keepPage: false);
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: ColoredBox(
      color: const Color(0xff000000),
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: pages,
            itemCount: widget.items.length,
            onPageChanged: (next) {
              setState(() => index = next);
              widget.onViewed?.call(widget.items[next]);
            },
            itemBuilder: (context, i) {
              final m = widget.items[i];
              final a = m.att;
              if (m.unsent || m.attachmentMissing || a == null) {
                return Center(child: _missingPhoto(context, '', null));
              }
              final mime = chatVideoMime(a);
              // Adjacent pages can be built during a drag. Only the selected
              // page may own a player or request full bytes from the database.
              if (mime != null) {
                if (i != index) {
                  return const Center(
                    child: Lucide(
                      LucideIcons.play,
                      color: Color(0x99ffffff),
                      size: 40,
                    ),
                  );
                }
                return ChatVideoViewer(
                  key: ValueKey(m.id),
                  attachment: a,
                  mime: mime,
                );
              }
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.close,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 56),
                    child: Center(
                      child: a.bytes != null
                          ? Image.memory(
                              a.bytes!,
                              fit: BoxFit.contain,
                              errorBuilder: _missingPhoto,
                            )
                          : i == index
                          ? _AlbumPhoto(key: ValueKey(m.id), attachment: a)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              );
            },
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x99000000),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            '${index + 1} / ${widget.items.length}',
                            style: rs(
                              context,
                              RipploText.body,
                              const Color(0xffffffff),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    DecoratedBox(
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0x99000000),
                      ),
                      child: RIconBtn(
                        icon: LucideIcons.x,
                        size: 24,
                        stroke: 2,
                        color: const Color(0xffffffff),
                        label: t('close'),
                        onTap: widget.close,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _AlbumPhoto extends StatefulWidget {
  const _AlbumPhoto({super.key, required this.attachment});
  final Att attachment;
  @override
  State<_AlbumPhoto> createState() => _AlbumPhotoState();
}

class _AlbumPhotoState extends State<_AlbumPhoto> {
  late final read = api.core.readMedia(widget.attachment);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: read,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const CircularProgressIndicator();
      }
      final bytes = snapshot.data;
      if (bytes == null) return _missingPhoto(context, '', null);
      return Image.memory(
        bytes,
        fit: BoxFit.contain,
        errorBuilder: _missingPhoto,
      );
    },
  );
}
