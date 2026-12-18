import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../translations.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';

class NewChatSheet extends StatefulWidget {
  const NewChatSheet({super.key, this.state, this.onOpenChat});

  final RipploState? state;
  final ValueChanged<String>? onOpenChat;

  @override
  State<NewChatSheet> createState() => _NewChatSheetState();
}

class _NewChatSheetState extends State<NewChatSheet> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  bool _announcements = false;
  bool _creating = false;
  final _picked = <String>[];

  RipploState get _state => widget.state ?? api.state;

  @override
  void initState() {
    super.initState();
    ui.addListener(_onUi);
  }

  void _onUi() {
    if (ui.newChat == null) {
      _description.clear();
      _announcements = false;
      _name.clear();
      setState(_picked.clear);
    }
  }

  @override
  void dispose() {
    ui.removeListener(_onUi);
    _description.dispose();
    _name.dispose();
    super.dispose();
  }

  void _close() {
    ui.newChat = null;
    _name.clear();
    setState(_picked.clear);
  }

  void _pick(Contact c) {
    if (ui.newChat != 'group') {
      _close();
      widget.onOpenChat?.call(c.id);
      return;
    }
    if (!_picked.contains(c.id) && _picked.length >= api.maxGroup - 1) {
      toast(t('groupFull'));
      return;
    }
    setState(
      () => _picked.contains(c.id) ? _picked.remove(c.id) : _picked.add(c.id),
    );
  }

  Future<void> _create() async {
    if (_creating) return;
    setState(() => _creating = true);
    try {
      final chat = await api.createGroup(
        _name.text.trim(),
        List.of(_picked),
        description: _description.text,
        announcements: _announcements,
      );
      if (!mounted || ui.newChat != 'group') return;
      _close();
      widget.onOpenChat?.call(chat.id);
    } catch (e) {
      toast(e is RipploError ? e.message : e.toString());
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, ui, locale, _name]),
    builder: (context, _) {
      if (ui.newChat == null) return const SizedBox.shrink();
      final group = ui.newChat == 'group';
      final contacts = [
        for (final id in _state.contacts.keys)
          if (_state.contact(id) case final c? when c.request == null) c,
      ]..sort((a, b) => a.name.compareTo(b.name));
      final c = context.rc;
      return RSheet(
        onDismiss: _close,
        label: group ? t('newGroup') : t('newChat'),
        children: [
          RActionHeader(
            group ? t('newGroup') : t('newChat'),
            _close,
            t('close'),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: RSeg<String>(
              options: [('chat', t('newChat')), ('group', t('newGroup'))],
              icons: const {
                'chat': LucideIcons.messageCircle,
                'group': LucideIcons.users,
              },
              value: group ? 'group' : 'chat',
              onChanged: (v) => ui.newChat = v,
            ),
          ),
          if (group)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: RField(
                controller: _name,
                maxLength: 40,
                hint: t('groupName'),
                label: t('groupName'),
              ),
            ),
          if (group) ...[
            RField(
              controller: _description,
              maxLength: 160,
              hint: t('groupAbout'),
              label: t('groupAbout'),
            ),
            const SizedBox(height: 12),
            RSeg<bool>(
              tonal: true,
              icons: const {
                false: LucideIcons.messageCircle,
                true: LucideIcons.bell,
              },
              options: [(false, t('discussion')), (true, t('broadcastOnly'))],
              value: _announcements,
              onChanged: (v) => setState(() => _announcements = v),
            ),
            if (_announcements) RSheetText(t('ownerPosts')),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
              child: Row(
                children: [
                  Expanded(child: RLabel(t('groupParticipants'))),
                  RChip(
                    '${_picked.length + 1} / ${api.maxGroup}',
                    icon: LucideIcons.users,
                  ),
                ],
              ),
            ),
          ],
          if (contacts.isEmpty) REmpty(t('noContacts')),
          if (contacts.isNotEmpty)
            RCard(
              marginBottom: 0,
              children: [
                for (final k in contacts)
                  Semantics(
                    selected: group ? _picked.contains(k.id) : null,
                    child: RRow(
                      onTap: () => _pick(k),
                      children: [
                        Avatar(
                          name: k.name,
                          photo: k.avatar,
                          size: 40,
                          shield: k.verification == 'none',
                        ),
                        Expanded(child: RListName(k.name)),
                        if (group)
                          AnimatedContainer(
                            duration: motion(context, kMotion),
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                width: 1.6,
                                color: _picked.contains(k.id)
                                    ? c.action
                                    : c.text2.withValues(alpha: .62),
                              ),
                              color: _picked.contains(k.id) ? c.action : null,
                            ),
                            child: _picked.contains(k.id)
                                ? Lucide(
                                    LucideIcons.check,
                                    size: 15,
                                    strokeWidth: 2.5,
                                    color: c.onAction,
                                  )
                                : null,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          if (group)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: RSheetActions(
                children: [
                  RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: _close),
                  RBtn(
                    icon: LucideIcons.plus,
                    text: t('create'),
                    onTap:
                        _creating ||
                            _name.text.trim().isEmpty ||
                            _picked.isEmpty
                        ? null
                        : _create,
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
