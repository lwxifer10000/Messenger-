import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../translations.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';

class NewChatSheet extends StatefulWidget {
  const NewChatSheet({super.key, this.state, this.onOpenChat, this.onSms});

  final RipploState? state;
  final ValueChanged<String>? onSms;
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
          RSheetTitle(group ? t('newGroup') : t('newChat')),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: RSeg<String>(
              options: [('chat', t('newChat')), ('group', t('newGroup'))],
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
            RSeg<bool>(
              options: [(false, t('discussion')), (true, t('broadcastOnly'))],
              value: _announcements,
              onChanged: (v) => setState(() => _announcements = v),
            ),
            if (_announcements) RSheetText(t('ownerPosts')),
            RSection(
              "${t('members', {'n': _picked.length + 1})} / ${api.maxGroup}",
            ),
          ],
          if (!group && widget.onSms != null)
            RListRow(
              onTap: () {
                _close();
                widget.onSms!('');
              },
              children: [
                const RIconFrame(LucideIcons.messageCircle),
                Expanded(child: RListName(t('smsNew'))),
                Lucide(LucideIcons.chevronRight, size: 18, color: c.text2),
              ],
            ),
          if (contacts.isEmpty) REmpty(t('noContacts')),
          for (final k in contacts)
            RListRow(
              onTap: () => _pick(k),
              children: [
                Avatar(
                  name: k.name,
                  photo: k.avatar,
                  size: 40,
                  shield: k.verification == 'none',
                ),
                Expanded(child: RListName(k.name)),
                if (!group &&
                    widget.onSms != null &&
                    k['simNumber'] is String &&
                    !k.conflict)
                  RBtn(
                    sm: true,
                    kind: RBtnKind.ghost,
                    text: 'SMS',
                    onTap: () {
                      _close();
                      widget.onSms!(k['simNumber'] as String);
                    },
                  ),
                if (_picked.contains(k.id))
                  Lucide(LucideIcons.check, size: 22, color: c.accent),
              ],
            ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: RSheetActions(
              children: [
                RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: _close),
                if (group)
                  RBtn(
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
