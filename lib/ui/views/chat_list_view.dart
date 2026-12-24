import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../translations.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';
import '../components/outbox_sheet.dart';
import '../../util/js_compat.dart' as js;

String formatChatTime(int ts) {
  if (ts == 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final n = DateTime.fromMillisecondsSinceEpoch(js.now());
  final ro = locale.value == 'ro';
  String two(int v) => v.toString().padLeft(2, '0');
  if (d.year == n.year && d.month == n.month && d.day == n.day) {
    if (ro) return '${two(d.hour)}:${two(d.minute)}';
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${two(h)}:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
  }
  const en = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  const rom = [
    'ian.',
    'feb.',
    'mar.',
    'apr.',
    'mai',
    'iun.',
    'iul.',
    'aug.',
    'sept.',
    'oct.',
    'nov.',
    'dec.',
  ];
  return ro ? '${d.day} ${rom[d.month - 1]}' : '${en[d.month - 1]} ${d.day}';
}

class ChatsView extends StatefulWidget {
  const ChatsView({
    super.key,
    this.state,
    this.radioShortcut,
    this.onOpenSettings,
    this.onOpenChat,
    this.onAddContact,
    this.onNewChat,
  });

  final RipploState? state;
  final Widget? radioShortcut;
  final VoidCallback? onOpenSettings;
  final ValueChanged<String>? onOpenChat;
  final VoidCallback? onAddContact;
  final VoidCallback? onNewChat;

  @override
  State<ChatsView> createState() => _ChatsViewState();
}

class _ChatsViewState extends State<ChatsView> {
  final _search = TextEditingController();
  bool _archive = false;
  bool _searching = false;
  void _closeSearch() {
    _search.clear();
    _searching = false;
  }

  final _selection = <String>{};
  String? _focusedChat;
  bool get _live => widget.state == null || identical(_state, api.state);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _select(Chat c) => setState(() {
    if (!_selection.remove(c.id)) _selection.add(c.id);
  });

  Future<void> _apply(List<Chat> chats, String key, Object? value) async {
    if (!mounted) return;
    setState(_selection.clear);
    final state = _state;
    try {
      for (final c in chats) {
        if (!mounted || !identical(state, _state) || !state.chats.contains(c)) {
          continue;
        }
        if (key == 'manualUnread' && value == null && _live && c.unread > 0) {
          api.core.markRead(c.id);
        }
        if (key == 'alerts' && value == 'off') c.put('beforeMute', c['alerts']);
        c.put(
          key,
          key == 'alerts' && value == null ? c.remove('beforeMute') : value,
        );
        if (key == 'manualUnread' && value == null && !_live) c.unread = 0;
        if (_live) await api.core.persistChat(c);
      }
    } catch (_) {
      toast(t('msgActionError'));
    }
  }

  void _delete(List<Chat> chats) {
    final state = _state;
    ui.confirm = ConfirmRequest(
      title: t('delete'),
      text: t('chatDeleteLocal', {'n': chats.length}),
      ok: t('delete'),
      danger: true,
      onOk: () async {
        if (!mounted || !identical(state, _state)) return;
        setState(_selection.clear);
        try {
          for (final c in chats) {
            if (!mounted ||
                !identical(state, _state) ||
                !state.chats.contains(c)) {
              continue;
            }
            if (_live) {
              await api.deleteChat(c.id);
            } else {
              state.chats.remove(c);
            }
          }
        } catch (_) {
          toast(t('msgActionError'));
        }
      },
    );
  }

  Future<void> _menu(Chat c, Offset position) async {
    if (_selection.isNotEmpty) {
      _select(c);
      return;
    }
    FocusScope.of(context).unfocus();
    HapticFeedback.mediumImpact();
    final pinned = c['pinned'] == true,
        muted = c['alerts'] == 'off',
        unread = c.unread > 0 || c['manualUnread'] == true,
        archived = c['archived'] == true;
    final options = [
      (LucideIcons.messageCircle, unread ? 'chatRead' : 'chatUnread', 'read'),
      (LucideIcons.pushPin, pinned ? 'msgUnpin' : 'msgPin', 'pin'),
      (LucideIcons.quietMoon, muted ? 'chatUnmute' : 'chatMute', 'mute'),
      (LucideIcons.selected, 'msgSelect', 'select'),
      (
        LucideIcons.archiveBox,
        archived ? 'restoreChat' : 'chatArchive',
        'archive',
      ),
      (LucideIcons.bin, 'delete', 'delete'),
    ];
    setState(() => _focusedChat = c.id);
    final choice = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: t('close'),
      barrierColor: const Color(0x38000000),
      transitionDuration: motion(context, const Duration(milliseconds: 130)),
      pageBuilder: (ctx, _, _) {
        final colors = ctx.rc;
        return SafeArea(
          child: LayoutBuilder(
            builder: (ctx, box) {
              final scale = MediaQuery.textScalerOf(ctx).scale(16) / 16;
              final expected =
                  options.length * kBtnMin * scale.clamp(1.0, 2.0) + 12;
              final top = (position.dy + 24).clamp(
                0.0,
                math.max(0.0, box.maxHeight - expected - 10),
              );
              return Stack(
                children: [
                  Positioned(
                    left: kPagePadX,
                    top: top.toDouble(),
                    width: math.min(
                      box.maxWidth - 2 * kPagePadX,
                      222 * scale.clamp(1.0, 1.5),
                    ),
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      constraints: BoxConstraints(
                        maxHeight: box.maxHeight - top - 6,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: colors.panel(floating: true),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (icon, label, key) in options)
                              RMenuAction(
                                icon: icon,
                                label: t(label),
                                danger: key == 'delete',
                                onTap: () => Navigator.pop(ctx, key),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
    if (!mounted) return;
    setState(() => _focusedChat = null);
    if (!_state.chats.contains(c)) return;
    switch (choice) {
      case 'read':
        await _apply([c], 'manualUnread', unread ? null : true);
      case 'pin':
        await _apply([c], 'pinned', pinned ? null : true);
      case 'mute':
        await _apply([c], 'alerts', muted ? null : 'off');
      case 'select':
        _select(c);
      case 'archive':
        await _apply([c], 'archived', archived ? null : true);
      case 'delete':
        _delete([c]);
    }
  }

  Widget _selectionBar() {
    final chosen = _state.chats
        .where((c) => _selection.contains(c.id))
        .toList();
    return RHdr(
      children: [
        RIconBtn(
          icon: LucideIcons.x,
          label: t('cancel'),
          onTap: () => setState(_selection.clear),
        ),
        Expanded(child: RLabel('${chosen.length}')),
        RIconBtn(
          icon: LucideIcons.archiveBox,
          label: t(_archive ? 'restoreChat' : 'chatArchive'),
          onTap: () => _apply(chosen, 'archived', _archive ? null : true),
        ),
        RIconBtn(
          icon: LucideIcons.bin,
          label: t('delete'),
          onTap: () => _delete(chosen),
        ),
      ],
    );
  }

  RipploState get _state => widget.state ?? api.state;

  void _add() => (widget.onAddContact ?? () => ui.add = const AddRequest())();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale]),
    builder: (context, _) {
      final s = _state;
      final q = _search.text.toLowerCase();
      final list = [
        for (final pinned in [true, false])
          for (final c in s.chats)
            if (!c.vaultHidden &&
                (c['pinned'] == true) == pinned &&
                (c['archived'] == true) == _archive &&
                c.name.toLowerCase().contains(q))
              c,
      ];
      final requests = [
        for (final id in s.contacts.keys)
          if (s.contact(id) case final c?
              when !s.hidesChat(id) &&
                  c.request == 'in' &&
                  c.name.toLowerCase().contains(q))
            c,
      ];
      final profile = s.profile;
      final queued = s.outbox.values
          .where((m) => m.waiting && !s.hidesChat(m.chatId))
          .length;
      final mq = MediaQuery.of(context);
      final centerH =
          mq.size.height -
          (mq.padding.top + kPageTop) -
          (mq.padding.bottom + kPageBottomReserve);
      final showNew = !_archive && _selection.isEmpty && !_searching;
      final split = list.any((c) => c['pinned'] == true);
      return PopScope(
        canPop: _selection.isEmpty && !_archive && !_searching,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          setState(() {
            if (_selection.isNotEmpty) {
              _selection.clear();
            } else if (_searching) {
              _closeSearch();
            } else if (_archive) {
              _archive = false;
            }
          });
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            RPage(
              // Mount session listeners only for rows in or near the viewport.
              lazy: true,
              children: [
                if (_selection.isNotEmpty)
                  _selectionBar()
                else if (_searching)
                  RHdr(
                    children: [
                      RIconBtn(
                        label: t('back'),
                        icon: LucideIcons.chevronLeft,
                        onTap: () => setState(_closeSearch),
                      ),
                      HeaderSearch(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                      ),
                    ],
                  )
                else
                  RHdr(
                    children: [
                      RIconBtn(
                        label: t('profile'),
                        onTap: widget.onOpenSettings,
                        child: Avatar(
                          name: profile?.name,
                          photo: profile?.avatar,
                          size: 36,
                        ),
                      ),
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              t('chats'),
                              style: rs(context, RipploText.h1).copyWith(
                                fontWeight: FontWeight.w600,
                                letterSpacing: -.6,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: t('search'),
                        child: RIconBtn(
                          key: const ValueKey('chats.search'),
                          label: t('search'),
                          icon: LucideIcons.search,
                          onTap: () => setState(() => _searching = true),
                        ),
                      ),
                      RIconBtn(
                        icon: LucideIcons.qrCode,
                        label: t('addContact'),
                        onTap: _add,
                      ),
                    ],
                  ),
                if (!_archive && _selection.isEmpty && q.isEmpty && queued > 0)
                  RListRow(
                    onTap: () => showGeneralDialog<void>(
                      context: context,
                      transitionDuration: Duration.zero,
                      pageBuilder: (ctx, _, _) => OutboxSheet(
                        state: s,
                        time: formatChatTime,
                        openChat: widget.onOpenChat,
                      ),
                    ),
                    children: [
                      const RIconFrame(LucideIcons.send),
                      Expanded(child: RListName(t('outTitle'))),
                      RBadge('$queued'),
                    ],
                  ),
                if (!_archive &&
                    _selection.isEmpty &&
                    q.isEmpty &&
                    widget.radioShortcut != null)
                  widget.radioShortcut!,
                if (_selection.isEmpty &&
                    (_archive ||
                        s.chats.any(
                          (c) => !c.vaultHidden && c['archived'] == true,
                        )))
                  RBtn(
                    text: t(_archive ? 'chats' : 'archivedChats'),
                    kind: RBtnKind.ghost,
                    onTap: () => setState(() {
                      _archive = !_archive;
                    }),
                  ),
                if (requests.isNotEmpty && !_archive && _selection.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: RBlock(
                      children: [
                        RSection('${t('requests')} · ${requests.length}'),
                        const SizedBox(height: 1),
                        for (final c in requests)
                          RListRow(
                            children: [
                              Avatar(name: c.name, photo: c.avatar),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    RListName(
                                      c['pinned'] == true
                                          ? '★ ${c.name}'
                                          : c.name,
                                    ),
                                    RListPrev(
                                      children: [Text(t('wantsToAdd'))],
                                    ),
                                  ],
                                ),
                              ),
                              RBtn(
                                text: t('decline'),
                                kind: RBtnKind.ghost,
                                sm: true,
                                onTap: () => api.declineRequest(c.id),
                              ),
                              RBtn(
                                text: t('accept'),
                                sm: true,
                                onTap: () => api.acceptRequest(c.id),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                if (!s.chats.any((c) => !c.vaultHidden) && requests.isEmpty)
                  SizedBox(
                    height: centerH,
                    child: DefaultTextStyle(
                      style: rs(context, RipploText.body),
                      textAlign: TextAlign.center,
                      child: Padding(
                        padding: const EdgeInsets.all(kCenterPad),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: gapped(
                            [
                              Lucide(
                                LucideIcons.waves,
                                size: 56,
                                strokeWidth: 1.5,
                                color: context.rc.actionText,
                              ),
                              RCenterText(t('emptyChats')),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  RBtn(text: t('addContact'), onTap: _add),
                                ],
                              ),
                            ],
                            kCenterGap,
                            vertical: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (split) RSection(t('chatsPinned')),
                ..._rows(context, s, list.where((c) => c['pinned'] == true)),
                if (split && list.any((c) => c['pinned'] != true))
                  RSection(t('chats')),
                ..._rows(context, s, list.where((c) => c['pinned'] != true)),
                if (showNew) const SizedBox(height: 72),
              ],
            ),
            if (showNew)
              Positioned(
                right: kPagePadX,
                bottom: mq.padding.bottom + RTabBar.clearance(context) + 8,
                child: RIconBtn(
                  label: t('newChat'),
                  onTap: widget.onNewChat ?? () => ui.newChat = 'chat',
                  child: Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: context.rc.action,
                    ),
                    child: Lucide(
                      LucideIcons.pencil,
                      size: 23,
                      color: context.rc.onAction,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  Iterable<Widget> _rows(
    BuildContext context,
    RipploState s,
    Iterable<Chat> chats,
  ) sync* {
    var first = true;
    for (final chat in chats) {
      if (!first) {
        yield Divider(
          indent: 48 + kListRowGap,
          color: context.rc.divider,
          height: .5,
          thickness: .5,
        );
      }
      first = false;
      yield _row(context, s, chat);
    }
  }

  Widget _row(BuildContext context, RipploState s, Chat c) {
    final contact = s.contact(c.id);
    final kind = c.lastKind;
    final prev = c['draft'] is String
        ? [Text('${t("draftLabel")} · ${c["draft"]}')]
        : kind == 'file'
        ? [Text(t('documentLabel'))]
        : kind == 'voice'
        ? [Lucide(LucideIcons.mic, size: 14), Text(t('voiceMessage'))]
        : kind != null
        ? [Text(t(kind == 'video' ? 'videoMessage' : 'photoMessage'))]
        : c.lastText.isEmpty
        ? null
        : [Text(c.lastText)];
    final selected = _selection.contains(c.id);
    return GestureDetector(
      key: ValueKey(c.id),
      onLongPressStart: (e) => _menu(c, e.globalPosition),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _focusedChat == c.id
              ? context.rc.surface
              : selected
              ? context.rc.action.withValues(alpha: .14)
              : null,
          borderRadius: BorderRadius.circular(kRadiusListRow),
        ),
        child: RListRow(
          onTap: () {
            if (_selection.isNotEmpty) {
              _select(c);
              return;
            }
            if (c['manualUnread'] == true) {
              js.fire(_apply([c], 'manualUnread', null));
            }
            widget.onOpenChat?.call(c.id);
          },
          children: [
            if (selected)
              Lucide(LucideIcons.selected, color: context.rc.actionText)
            else
              Avatar(
                name: c.name,
                photo: c.type == 'group' ? c.groupPhoto : contact?.avatar,
                group: c.type == 'group',
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RListName(c.name),
                  const SizedBox(height: 2),
                  if (prev != null) RListPrev(children: prev),
                ],
              ),
            ),
            RListMeta(
              children: [
                Text(formatChatTime(c.lastTs)),
                if (c.unread > 0)
                  RBadge('${c.unread}')
                else if (c['manualUnread'] == true)
                  Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: context.rc.action,
                    ),
                  )
                else if (c['alerts'] == 'off')
                  Lucide(
                    LucideIcons.quietMoon,
                    size: 16,
                    color: context.rc.text2,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
