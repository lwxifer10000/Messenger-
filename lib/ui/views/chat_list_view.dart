import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../crypto/contact_card_codec.dart' show cleanName;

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
  String _q = '';
  bool _archive = false;
  final _selection = <String>{};
  String? _folder;
  String? _focusedChat;
  bool get _live => widget.state == null || identical(_state, api.state);

  List<String> get _folders =>
      _state.chats
          .map((c) => c['folder'])
          .whereType<String>()
          .where((text) => text.isNotEmpty)
          .toSet()
          .toList()
        ..sort();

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
    if (mounted && !_folders.contains(_folder)) setState(() => _folder = null);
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
        if (mounted && !_folders.contains(_folder)) {
          setState(() => _folder = null);
        }
      },
    );
  }

  Future<void> _chooseFolder(List<Chat> chats) async {
    String draft = '';
    final name = await showGeneralDialog<String>(
      context: context,
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) => StatefulBuilder(
        builder: (ctx, edit) => RSheet(
          label: t('chatFolder'),
          onDismiss: () => Navigator.pop(ctx),
          children: [
            RActionHeader(
              t('chatFolder'),
              () => Navigator.pop(ctx),
              t('cancel'),
            ),
            if (_folders.isNotEmpty)
              RCard(
                children: [
                  for (final folder in _folders)
                    REntry(
                      LucideIcons.folder,
                      folder,
                      onTap: () => Navigator.pop(ctx, folder),
                    ),
                  if (chats.any((c) => c['folder'] != null))
                    REntry(
                      LucideIcons.x,
                      t('chatFolderRemove'),
                      onTap: () => Navigator.pop(ctx, ''),
                    ),
                ],
              ),
            RField(
              label: t('chatFolderName'),
              hint: t('chatFolderName'),
              maxLength: 40,
              onChanged: (v) => edit(() => draft = cleanName(v)),
            ),
            const SizedBox(height: 10),
            RBtn(
              text: t('add'),
              onTap: draft.isEmpty ? null : () => Navigator.pop(ctx, draft),
            ),
          ],
        ),
      ),
    );
    if (name != null) await _apply(chats, 'folder', name.isEmpty ? null : name);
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
      (LucideIcons.folder, 'chatFolder', 'folder'),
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
      transitionDuration: const Duration(milliseconds: 130),
      pageBuilder: (ctx, _, _) {
        final colors = ctx.rc;
        return SafeArea(
          child: LayoutBuilder(
            builder: (ctx, box) {
              final scale = MediaQuery.textScalerOf(ctx).scale(16) / 16;
              final expected =
                  options.length * 48.0 * scale.clamp(1.0, 2.0) + 12;
              final top = (position.dy + 24).clamp(
                0.0,
                math.max(0.0, box.maxHeight - expected - 10),
              );
              return Stack(
                children: [
                  Positioned(
                    left: 14,
                    top: top.toDouble(),
                    width: math.min(
                      box.maxWidth - 28,
                      222 * scale.clamp(1.0, 1.5),
                    ),
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      constraints: BoxConstraints(
                        maxHeight: box.maxHeight - top - 6,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(width: .6, color: colors.divider),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x3d000000),
                            blurRadius: 18,
                            offset: Offset(0, 6),
                          ),
                        ],
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (icon, label, key) in options)
                              Pressable(
                                label: t(label),
                                onTap: () => Navigator.pop(ctx, key),
                                builder: (_, pressed) => Container(
                                  color: pressed ? colors.surface2 : null,
                                  constraints: const BoxConstraints(
                                    minHeight: 48,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 17,
                                    vertical: 7,
                                  ),
                                  child: Row(
                                    children: [
                                      Lucide(
                                        icon,
                                        size: 22,
                                        color: key == 'delete'
                                            ? colors.danger
                                            : colors.text,
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Text(
                                          t(label),
                                          style: rs(
                                            ctx,
                                            RipploText.body,
                                            key == 'delete'
                                                ? colors.danger
                                                : colors.text,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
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
      case 'folder':
        await _chooseFolder([c]);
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
          icon: LucideIcons.folder,
          label: t('chatFolder'),
          onTap: () => _chooseFolder(chosen),
        ),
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

  Widget _filterBar() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final folder in [null, ..._folders])
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: RBtn(
              kind: _folder == folder ? RBtnKind.primary : RBtnKind.ghost,
              sm: true,
              text: folder ?? t('chatAll'),
              onTap: () => setState(() => _folder = folder),
            ),
          ),
      ],
    ),
  );

  RipploState get _state => widget.state ?? api.state;

  void _add() => (widget.onAddContact ?? () => ui.add = const AddRequest())();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale]),
    builder: (context, _) {
      final s = _state;
      final q = _q.toLowerCase();
      final folders = _folders;
      final folder = folders.contains(_folder) ? _folder : null;
      final list = [
        for (final pinned in [true, false])
          for (final c in s.chats)
            if ((c['pinned'] == true) == pinned &&
                (c['archived'] == true) == _archive &&
                (folder == null || c['folder'] == folder) &&
                c.name.toLowerCase().contains(q))
              c,
      ];
      final requests = [
        for (final id in s.contacts.keys)
          if (s.contact(id) case final c?
              when c.request == 'in' && c.name.toLowerCase().contains(q))
            c,
      ];
      final profile = s.profile;
      final queued = s.outbox.values.where((m) => m.waiting).length;
      final mq = MediaQuery.of(context);
      final centerH =
          mq.size.height -
          (mq.padding.top + kPageTop) -
          (mq.padding.bottom + kPageBottomReserve);
      final split = list.any((c) => c['pinned'] == true);
      return PopScope(
        canPop: _selection.isEmpty && !_archive && folder == null,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          setState(() {
            if (_selection.isNotEmpty) {
              _selection.clear();
            } else if (_archive) {
              _archive = false;
            } else {
              _folder = null;
            }
          });
        },
        child: RPage(
          children: [
            if (_selection.isNotEmpty)
              _selectionBar()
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
                  RHdrTitle(t('chats')),
                  RIconBtn(
                    icon: LucideIcons.qrCode,
                    label: t('addContact'),
                    onTap: _add,
                  ),
                  RIconBtn(
                    icon: LucideIcons.pencil,
                    label: t('newChat'),
                    onTap: widget.onNewChat ?? () => ui.newChat = 'chat',
                  ),
                ],
              ),
            if (_selection.isEmpty)
              RField(
                search: true,
                hint: t('search'),
                label: t('search'),
                onChanged: (v) => setState(() => _q = v),
              ),
            if (folders.isNotEmpty && _selection.isEmpty) _filterBar(),
            if (!_archive &&
                folder == null &&
                _selection.isEmpty &&
                q.isEmpty &&
                queued > 0)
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
                folder == null &&
                q.isEmpty &&
                widget.radioShortcut != null)
              widget.radioShortcut!,
            if (_selection.isEmpty &&
                (_archive || s.chats.any((c) => c['archived'] == true)))
              RBtn(
                text: t(_archive ? 'chats' : 'archivedChats'),
                kind: RBtnKind.ghost,
                onTap: () => setState(() {
                  _archive = !_archive;
                  _folder = null;
                }),
              ),
            if (requests.isNotEmpty &&
                !_archive &&
                folder == null &&
                _selection.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: RBlock(
                  children: [
                    RSection('${t('requests')} · ${requests.length}'),
                    const SizedBox(height: 1),
                    for (final c in requests)
                      RListRow(
                        children: [
                          Avatar(name: c.name, photo: c.avatar, shield: true),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                RListName(
                                  c['pinned'] == true ? '★ ${c.name}' : c.name,
                                ),
                                RListPrev(children: [Text(t('wantsToAdd'))]),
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
            if (s.chats.isEmpty && requests.isEmpty)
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
                            size: 72,
                            strokeWidth: 1,
                            color: context.rc.accent,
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
            for (final c in list.where((c) => c['pinned'] == true))
              _row(context, s, c),
            if (split && list.any((c) => c['pinned'] != true))
              RSection(t('chats')),
            for (final c in list.where((c) => c['pinned'] != true))
              _row(context, s, c),
          ],
        ),
      );
    },
  );

  Widget _row(BuildContext context, RipploState s, Chat c) {
    final contact = s.contact(c.id);
    final shield = c.type == 'direct' && contact?.verification == 'none';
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
                photo: contact?.avatar,
                group: c.type == 'group',
                shield: shield,
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RListName(c.name),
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
