import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../translations.dart';
import '../../services/chat_links.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';

class ShareSheet extends StatelessWidget {
  const ShareSheet({super.key, this.state, this.onOpenChat});

  final RipploState? state;
  final ValueChanged<String>? onOpenChat;

  RipploState get _state => state ?? api.state;

  void _close() => ui.share = null;

  Future<void> _pick(Chat c) async {
    final s = ui.share;
    if (s == null) return;
    try {
      if (s.kind == 'text') {
        final text = s.text ?? '';
        if (text.length > api.maxText) {
          toast(t('shareTooLong'));
          return;
        }
        await api.sendText(c.id, text);
      } else {
        final input = await File(s.path!).open();
        late final Uint8List data;
        try {
          final length = await input.length();
          if (length > api.maxFile) {
            toast(t('fileTooBig'));
            return;
          }
          data = await input.read(length);
          if (data.length != length || await input.length() != length) {
            throw const FormatException('file changed');
          }
        } finally {
          await input.close();
        }
        if (!identical(ui.share, s)) return;
        final bytes = data;
        await api.sendAttachment(c.id, (
          bytes: bytes,
          type: s.mime ?? '',
          duration: null,
        ), s.kind);
      }
      _close();
      onOpenChat?.call(c.id);
    } catch (e) {
      toast(
        e is RipploError && e.code == 'media_locked'
            ? t('err_media_locked')
            : e is RipploError
            ? e.code == 'privateMediaError'
                  ? t('privateMediaError')
                  : e.message
            : t('playFailed'),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, ui, locale]),
    builder: (context, _) {
      final s = ui.share;
      if (s == null) return const SizedBox.shrink();
      final chats = [
        for (final c in _state.chats.where((c) => !c.vaultHidden))
          if (c.type == 'group'
              ? c.canPost(_state.profile?.ripploId)
              : (_state.contact(c.id)?.request == null &&
                    _state.contact(c.id)?.conflict == false))
            c,
      ];
      // Classify locally. Receiving a link must not contact the video site.
      final video = s.kind == 'text'
          ? ChatLink.scan(
              s.text ?? '',
            ).where((m) => m.link.video).firstOrNull?.link
          : null;
      final preview = s.kind == 'text'
          ? (s.text ?? '').substring(
              0,
              (s.text ?? '').length < 120 ? (s.text ?? '').length : 120,
            )
          : t(
              s.kind == 'video'
                  ? 'videoMessage'
                  : s.kind == 'voice'
                  ? 'voiceMessage'
                  : 'photoMessage',
            );
      final mq = MediaQuery.of(context);
      return RSheet(
        onDismiss: _close,
        label: t('shareTo'),
        children: [
          if (video == null)
            RSheetTitle(t('shareTo'))
          else ...[
            RActionHeader(t('shareTo'), _close, t('close')),
            RCard(
              marginBottom: 8,
              children: [
                RRow(
                  children: [
                    const RIconFrame(LucideIcons.play),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RLabel(video.title),
                          Text(
                            video.uri.toString(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: rs(
                              context,
                              RipploText.sub,
                              context.rc.text2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
          if (s.kind == 'image' && s.path != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    File(s.path!),
                    height: 120,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          if (video == null || s.text?.trim() != video.uri.toString())
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                video == null ? preview : s.text ?? '',
                style: rs(
                  context,
                  RipploText.rowHint,
                  context.rc.text2,
                ).copyWith(height: 18.2 / 13),
              ),
            ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: mq.size.height * .5),
            child: SingleChildScrollView(
              child: RCard(
                marginBottom: 0,
                children: [
                  if (chats.isEmpty) REmpty(t('noContacts')),
                  for (final c in chats)
                    RListRow(
                      onTap: () => _pick(c),
                      children: [
                        Avatar(
                          name: c.name,
                          photo: c.type == 'group'
                              ? c.groupPhoto
                              : _state.contact(c.id)?.avatar,
                          group: c.type == 'group',
                          size: 40,
                        ),
                        Expanded(child: RListName(c.name)),
                      ],
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 28),
            child: RBtn(
              text: t('cancel'),
              kind: RBtnKind.ghost,
              block: true,
              onTap: _close,
            ),
          ),
        ],
      );
    },
  );
}
