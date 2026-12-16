import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

const emojiSets = [
  [
    '😀',
    '😄',
    '😂',
    '🤣',
    '🥰',
    '😊',
    '😍',
    '😘',
    '😎',
    '🤔',
    '🥳',
    '🤗',
    '😴',
    '😢',
    '😭',
    '😡',
    '😱',
    '😇',
    '😅',
    '🙃',
    '😉',
    '🤩',
    '😋',
    '🥹',
  ],
  [
    '❤️',
    '💕',
    '💔',
    '👍',
    '👎',
    '👏',
    '🙌',
    '💪',
    '👌',
    '🤝',
    '🙏',
    '👋',
    '✌️',
    '🤞',
    '🫶',
    '🎉',
    '🔥',
    '✨',
    '💯',
    '✅',
    '❌',
    '⚠️',
    '💬',
    '🎁',
  ],
  [
    '🌍',
    '🌲',
    '⛰️',
    '🥾',
    '🏕️',
    '🧭',
    '📡',
    '📍',
    '🗺️',
    '🚲',
    '🚙',
    '🚂',
    '🌞',
    '🌙',
    '🌧️',
    '❄️',
    '🐶',
    '🐱',
    '🦊',
    '🐻',
    '🐼',
    '🦉',
    '🐺',
    '🐰',
  ],
];
final _symbols = emojiSets.expand((list) => list).toSet();
bool isChatEmoji(String? value) => _symbols.contains(value);
final _recent = <String>[];

void insertChatText(TextEditingController controller, String value) {
  final selection = controller.selection;
  final start = selection.isValid ? selection.start : controller.text.length;
  final end = selection.isValid ? selection.end : start;
  final result = controller.text.replaceRange(start, end, value);
  if (result.length > api.maxText) return;
  controller.value = TextEditingValue(
    text: result,
    selection: TextSelection.collapsed(offset: start + value.length),
  );
}

class EmojiSheet extends StatefulWidget {
  const EmojiSheet(this.controller, this.close, {super.key});
  final TextEditingController controller;
  final VoidCallback close;
  @override
  State<EmojiSheet> createState() => _EmojiSheetState();
}

class _EmojiSheetState extends State<EmojiSheet> {
  int index = 0;
  @override
  Widget build(BuildContext context) => RSheet(
    label: 'Emoji',
    onDismiss: widget.close,
    children: [
      const RSheetTitle('Emoji'),
      RSeg<int>(
        options: const [(0, '😀'), (1, '❤️'), (2, '🌍'), (3, '🕓')],
        value: index,
        onChanged: (v) => setState(() => index = v),
      ),
      if (index == 3 && _recent.isEmpty) RSheetText(t('emptyRecent')),
      Wrap(
        alignment: WrapAlignment.center,
        children: [
          for (final symbol in index == 3 ? _recent : emojiSets[index])
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                insertChatText(widget.controller, symbol);
                _recent.remove(symbol);
                _recent.insert(0, symbol);
                if (_recent.length > 24) _recent.removeLast();
                widget.close();
              },
              child: SizedBox.square(
                dimension: 48,
                child: Center(
                  child: Text(
                    symbol,
                    style: rs(context, RipploText.body).copyWith(fontSize: 26),
                  ),
                ),
              ),
            ),
        ],
      ),
      RBtn(text: t('close'), kind: RBtnKind.ghost, onTap: widget.close),
    ],
  );
}

class AnimatedSymbol extends StatelessWidget {
  const AnimatedSymbol(this.symbol, {super.key});
  final String symbol;
  @override
  Widget build(BuildContext context) {
    final child = Text(
      symbol,
      style: rs(context, RipploText.body).copyWith(fontSize: 46),
    );
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.35, end: 1),
      duration: const Duration(milliseconds: 800),
      curve: Curves.elasticOut,
      builder: (_, v, w) => Transform.scale(scale: v, child: w),
      child: child,
    );
  }
}

class GroupOptions extends StatelessWidget {
  const GroupOptions(
    this.group,
    this.state,
    this.editor,
    this.close, {
    super.key,
  });
  final Chat group;
  final RipploState state;
  final TextEditingController editor;
  final VoidCallback close;
  @override
  Widget build(BuildContext context) {
    final members = group.members?.whereType<String>().toList() ?? [];
    final owner = group['owner'];
    final readOnly =
        group['announcements'] == true && owner != state.profile?.ripploId;
    return RSheet(
      onDismiss: close,
      label: t('groupOptions'),
      children: [
        RSheetTitle(group.name),
        if (group['description'] case final String about when about.isNotEmpty)
          RSheetText(about),
        if (group['announcements'] == true) RSheetText(t('ownerPosts')),
        RSection(t('groupAlerts')),
        RSeg<String>(
          options: [
            ('all', t('alertsAll')),
            ('mentions', t('mentions')),
            ('off', t('alertsOff')),
          ],
          value: group['alerts'] as String? ?? 'all',
          onChanged: (v) async {
            final previous = group['alerts'];
            group['alerts'] = v;
            try {
              await api.core.persistChat(group);
            } catch (_) {
              group['alerts'] = previous;
              toast(t('saveFailed'));
            }
          },
        ),
        RSection(t('members', {'n': members.length + 1})),
        if (!readOnly)
          RBtn(
            text: t('mentionAll'),
            kind: RBtnKind.ghost,
            onTap: () {
              insertChatText(editor, '@all ');
              close();
            },
          ),
        for (final id in [state.profile?.ripploId, ...members])
          if (id != null)
            Builder(
              builder: (context) {
                final self = id == state.profile?.ripploId;
                final name = self
                    ? state.profile!.name
                    : state.contact(id)?.name ?? id;
                return RListRow(
                  onTap: self || readOnly
                      ? null
                      : () {
                          insertChatText(editor, '@$name ');
                          close();
                        },
                  children: [
                    Avatar(
                      name: name,
                      photo: self
                          ? state.profile?.avatar
                          : state.contact(id)?.avatar,
                      size: 36,
                    ),
                    Expanded(child: RListName(name)),
                    if (owner == id)
                      Text(
                        t('creator'),
                        style: rs(context, RipploText.sub, context.rc.accent),
                      ),
                  ],
                );
              },
            ),
        RBtn(text: t('close'), onTap: close),
      ],
    );
  }
}

String? normalizePhone(String raw) {
  final phone = raw.replaceAll(RegExp(r'[ ().-]'), '');
  return RegExp(r'^\+?[0-9]{3,15}$').hasMatch(phone) ? phone : null;
}

class SimTools extends StatefulWidget {
  const SimTools(this.contact, this.draft, this.close, {super.key});
  final Contact contact;
  final String draft;
  final VoidCallback close;
  @override
  State<SimTools> createState() => _SimToolsState();
}

class _SimToolsState extends State<SimTools> {
  late final number = TextEditingController(
    text: widget.contact['simNumber'] as String? ?? '',
  );
  @override
  void dispose() {
    number.dispose();
    super.dispose();
  }

  Future<void> act(String action) async {
    final phone = normalizePhone(number.text);
    if (phone == null && (action != 'save' || number.text.trim().isNotEmpty)) {
      toast(t('invalidNumber'));
      return;
    }
    if (action == 'save') {
      final previous = widget.contact['simNumber'];
      widget.contact.put('simNumber', phone);
      try {
        await api.core.persistContact(widget.contact);
        if (mounted) widget.close();
      } catch (_) {
        widget.contact.put('simNumber', previous);
        toast(t('saveFailed'));
      }
      return;
    }
    final uri = Uri(
      scheme: action,
      path: phone,
      query: action == 'sms' && widget.draft.isNotEmpty
          ? 'body=${Uri.encodeComponent(widget.draft)}'
          : null,
    );
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    toast(t('noSimApp'));
  }

  @override
  Widget build(BuildContext context) => RSheet(
    label: t('simTools'),
    onDismiss: widget.close,
    children: [
      RSheetTitle(widget.contact.name),
      RSheetText(t('simHint')),
      RField(
        controller: number,
        hint: '+40…',
        label: t('simNumber'),
        maxLength: 24,
      ),
      RBtn(text: t('save'), onTap: () => act('save')),
      RBtn(text: t('simDial'), kind: RBtnKind.ghost, onTap: () => act('tel')),
      RBtn(
        text: t(widget.draft.isEmpty ? 'simSms' : 'simDraft'),
        kind: RBtnKind.ghost,
        onTap: () => act('sms'),
      ),
      RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: widget.close),
    ],
  );
}
