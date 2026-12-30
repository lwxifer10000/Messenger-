import 'contact_internet.dart' show routeName;
import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../core/reactions.dart' show clearReaction, isPaletteEmoji;
import '../../translations.dart';
import '../shared_widgets.dart';
import 'animated_symbol.dart' show reactionIcon;
import 'location_sheet.dart' show ChatPoint;

class OutboxSheet extends StatefulWidget {
  const OutboxSheet({
    super.key,
    required this.state,
    required this.time,
    this.onPause,
    this.onRetry,
    this.openChat,
    this.waitingForTor,
  });

  final RipploState state;
  final bool Function()? waitingForTor;
  final String Function(int) time;
  final Future<void> Function(String, bool)? onPause;
  final Future<void> Function(String)? onRetry;
  final ValueChanged<String>? openChat;

  @override
  State<OutboxSheet> createState() => _OutboxSheetState();
}

class _OutboxSheetState extends State<OutboxSheet> {
  int limit = 10;
  bool failed = false;

  Future<void> act(Future<void> Function() action) async {
    if (failed) setState(() => failed = false);
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  String preview(Msg m) => switch (m.att?.kind) {
    'file' => m.att?['name'] as String? ?? t('documentLabel'),
    'voice' => t('voiceMessage'),
    'video' => t('videoMessage'),
    'image' => t('photoMessage'),
    _ when m['reaction'] != null && m.text == clearReaction => t(
      'reactionWithdrawn',
    ),
    _ when m.text?.startsWith('m32:') == true => t('meshPhoto'),
    _ when ChatPoint.parse(m.text) != null => t('location'),
    _ => m.text ?? '',
  };

  Widget item(BuildContext context, Msg m, Chat? chat) {
    final symbol = m.text;
    final reaction = m['reaction'] is int && isPaletteEmoji(symbol);
    final paused = m.retryPaused;
    final status = m.waiting && paused
        ? t('outPaused')
        : m.waiting && m.attachmentMissing
        ? t('mediaMissing')
        : m.awaitingRelay && m.privateSubmitted
        ? t('privateSubmission', {'path': routeName(m['privateSubmission'])!})
        : m.awaitingRelay && !m.relaySubmitted && widget.waitingForTor?.call() == true
        ? t('torPending')
        : m.awaitingRelay
        ? t(m.relaySubmitted ? 'mobileSubmitted' : 'mobilePending')
        : t('status_${m.status}');
    final reason = identical(widget.state, api.state) && !paused &&
            !m.attachmentMissing && !m.privateSubmitted &&
            m.undelivered?.contains(m.chatId) == true &&
            api.core.mobile.selected(m.chatId)
        ? t(api.core.mobile.pendingReason(m.chatId, m)) : null;
    return RCard(
      key: ValueKey(m.id),
      pad: true,
      children: [
        RListRow(
          onTap: widget.openChat == null || chat == null
              ? null
              : () {
                  Navigator.pop(context);
                  widget.openChat!(m.chatId);
                },
          children: [
            Avatar(
              name: chat?.name,
              photo: chat?.groupPhoto,
              group: chat?.type == 'group',
              size: 38,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RListName(chat?.name ?? t('chats')),
                  RListPrev(
                    children: [
                      if (widget.state.settings['hidePreviews'] == true)
                        Text(t('outTitle'))
                      else if (reaction) ...[
                        reactionIcon(symbol!, 24),
                        Text(t('outReaction')),
                      ] else
                        Text(preview(m)),
                    ],
                  ),
                ],
              ),
            ),
            RListMeta(children: [Text(widget.time(m.ts))]),
          ],
        ),
        Text(
          [
            status,
            if (reason != null && reason != status) reason,
            if (m.total > 1)
              t('outProgress', {'n': m.delivered, 'total': m.total}),
          ].join(' · '),
          style: rs(
            context,
            RipploText.sub,
            paused ? context.rc.text2 : context.rc.accent,
          ),
        ),
        if (m.waiting) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              IntrinsicWidth(
                child: RBtn(
                  sm: true,
                  icon: paused ? LucideIcons.play : LucideIcons.pause,
                  kind: RBtnKind.ghost,
                  text: t(paused ? 'outResume' : 'outPause'),
                  onTap: () => act(
                    () => (widget.onPause ?? api.core.setRetryPaused)(
                      m.id,
                      !paused,
                    ),
                  ),
                ),
              ),
              IntrinsicWidth(
                child: RBtn(
                  sm: true,
                  icon: LucideIcons.refreshCw,
                  text: t('retry'),
                  onTap: () => act(() => (widget.onRetry ?? api.retry)(m.id)),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.state, locale]),
    builder: (context, _) {
      final rows = widget.state.visibleOutbox.toList()
        ..sort((a, b) => a.ts.compareTo(b.ts));
      final chats = {for (final c in widget.state.chats) c.id: c};
      return RSheet(
        onDismiss: () => Navigator.pop(context),
        children: [
          RSheetTitle(t('outTitle')),
          RSheetText(t(rows.isEmpty ? 'outEmpty' : 'outInfo')),
          if (failed) RSheetText(t('outError')),
          for (final m in rows.take(limit)) item(context, m, chats[m.chatId]),
          if (rows.length > limit)
            RBtn(
              text: t('moreNodes'),
              kind: RBtnKind.ghost,
              onTap: () => setState(() => limit += 10),
            ),
          RBtn(
            text: t('close'),
            kind: RBtnKind.ghost,
            onTap: () => Navigator.pop(context),
          ),
        ],
      );
    },
  );
}
