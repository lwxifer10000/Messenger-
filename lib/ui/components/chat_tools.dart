import 'package:material_ui/material_ui.dart';
import 'animated_symbol.dart';
import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

export 'sim_tools.dart' show normalizePhone, SimTools;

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
  [
    '😜',
    '🤪',
    '😝',
    '😆',
    '😁',
    '😃',
    '😏',
    '🤭',
    '🤫',
    '🤓',
    '🧐',
    '😌',
    '🥺',
    '😬',
    '😮',
    '😲',
    '😵',
    '🤯',
    '😷',
    '🤒',
    '🤧',
    '😤',
    '😈',
    '👻',
  ],
  [
    '🎵',
    '🎶',
    '🎸',
    '🎤',
    '🎧',
    '🎹',
    '🎺',
    '🥁',
    '🎂',
    '🎈',
    '🎊',
    '🎆',
    '🎇',
    '🏆',
    '⚽',
    '🏀',
    '🎯',
    '🚀',
    '🌟',
    '🌈',
    '💙',
    '💚',
    '💛',
    '💜',
  ],
  [
    '🍉',
    '🍓',
    '🍒',
    '🍎',
    '🍋',
    '🍍',
    '🍇',
    '🍑',
    '🍕',
    '🍔',
    '🍟',
    '🍩',
    '🍫',
    '☕',
    '🍺',
    '🥂',
    '🐵',
    '🐣',
    '🐸',
    '🐝',
    '🦋',
    '🦄',
    '🐬',
    '🐳',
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
        options: const [
          (0, '😀'),
          (1, '❤️'),
          (2, '🌍'),
          (3, '😜'),
          (4, '🎵'),
          (5, '🍉'),
          (6, '🕓'),
        ],
        value: index,
        onChanged: (v) => setState(() => index = v),
      ),
      if (index == emojiSets.length && _recent.isEmpty)
        RSheetText(t('emptyRecent')),
      Wrap(
        alignment: WrapAlignment.center,
        children: [
          for (final symbol
              in index == emojiSets.length ? _recent : emojiSets[index])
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
                child: Center(child: EmojiMotion(symbol, picker: true)),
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
  Widget build(BuildContext context) => EmojiMotion(symbol);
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
