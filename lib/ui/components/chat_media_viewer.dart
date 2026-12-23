import 'dart:io';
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
    required this.close,
  });

  final Msg message;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final att = message.att;
    if (message.unsent || att == null) return const SizedBox.shrink();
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
