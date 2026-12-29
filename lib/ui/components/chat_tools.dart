import 'dart:math' as math;
import 'group_picture.dart';
import 'package:material_ui/material_ui.dart';
import 'group_moderation.dart';
import 'animated_symbol.dart';
import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../core/messenger_core.dart' show Core;
import '../../translations.dart';
import '../shared_widgets.dart';

export '../../core/reactions.dart' show emojiSets;
import '../../core/reactions.dart';

// Also recognize single emoji typed with an Android keyboard. Keep digits,
// multiple emoji, and words in the regular text bubble.
const _flagOrKeycap = r'\p{Regional_Indicator}{2}|[0-9#*]\uFE0F?\u20E3';
const _emojiBase =
    r'(?:(?![\p{Regional_Indicator}\p{Emoji_Modifier}])\p{Emoji_Presentation}\uFE0F?|'
    r'\p{Extended_Pictographic}\uFE0F|\p{Emoji_Modifier_Base}(?=\p{Emoji_Modifier}))';
const _emojiSuffix =
    r'\p{Emoji_Modifier}?(?:\u200D\p{Extended_Pictographic}\uFE0F?\p{Emoji_Modifier}?)*';
final _keyboardEmoji = RegExp(
  '^(?:$_flagOrKeycap|$_emojiBase$_emojiSuffix)\$',
  unicode: true,
);

bool isChatEmoji(String? value) =>
    value != null &&
    value.length <= 32 &&
    (isPaletteEmoji(value) || _keyboardEmoji.hasMatch(value));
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
  const EmojiSheet(TextEditingController input, this.close, {super.key})
    : controller = input,
      onReaction = null,
      selected = null;
  const EmojiSheet.reactions(
    ValueChanged<String> pick,
    this.close, {
    this.selected,
    super.key,
  }) : controller = null,
       onReaction = pick;
  final TextEditingController? controller;
  final ValueChanged<String>? onReaction;
  final String? selected;
  final VoidCallback close;
  @override
  State<EmojiSheet> createState() => _EmojiSheetState();
}

const _emojiKeywords = <String, String>{
  '😀': 'smile zambet vesel',
  '😄': 'happy bucurie',
  '😂': 'laugh ras lacrimi',
  '🤣': 'rofl ras',
  '🥰': 'love iubire inimi',
  '😊': 'blush zambet',
  '😍': 'love ochi inima',
  '😘': 'kiss pup sarut',
  '😎': 'cool ochelari',
  '🤔': 'think gandesc',
  '🥳': 'party petrecere',
  '🤗': 'hug imbratisare',
  '😴': 'sleep somn',
  '😢': 'sad trist lacrima',
  '😭': 'cry plans lacrimi',
  '😡': 'angry furios nervos',
  '😱': 'scared frica',
  '😇': 'angel inger',
  '😅': 'sweat transpiratie',
  '🙃': 'upside invers',
  '😉': 'wink clipit',
  '🤩': 'star stele',
  '😋': 'yum pofta',
  '🥹': 'tears lacrimi',
  '❤️': 'heart inima iubire rosu',
  '💕': 'hearts inimi iubire',
  '💔': 'broken heart inima franta',
  '👍': 'like da bine sus',
  '👎': 'dislike jos nu',
  '👏': 'clap aplauze',
  '🙌': 'hands maini',
  '💪': 'strong forta muschi',
  '👌': 'ok bine',
  '🤝': 'handshake acord',
  '🙏': 'pray rugaciune multumesc',
  '👋': 'wave salut pa',
  '✌️': 'peace pace',
  '🤞': 'luck noroc degete',
  '🫶': 'love maini inima',
  '🎉': 'party petrecere',
  '🔥': 'fire foc',
  '✨': 'sparkles sclipici',
  '💯': 'hundred suta',
  '✅': 'check da corect',
  '❌': 'cross nu gresit',
  '⚠️': 'warning atentie',
  '💬': 'chat mesaj',
  '🎁': 'gift cadou',
  '🌍': 'earth glob pamant',
  '🌲': 'tree brad',
  '⛰️': 'mountain munte',
  '🥾': 'boot gheata',
  '🏕️': 'camp cort',
  '🧭': 'compass busola',
  '📡': 'signal antena',
  '📍': 'pin locatie',
  '🗺️': 'map harta',
  '🚲': 'bike bicicleta',
  '🚙': 'car masina',
  '🚂': 'train tren',
  '🌞': 'sun soare',
  '🌙': 'moon luna',
  '🌧️': 'rain ploaie',
  '❄️': 'snow zapada',
  '🐶': 'dog caine',
  '🐱': 'cat pisica',
  '🦊': 'fox vulpe',
  '🐻': 'bear urs',
  '🐼': 'panda urs',
  '🦉': 'owl bufnita',
  '🐺': 'wolf lup',
  '🐰': 'rabbit iepure',
  '😜': 'tongue limba',
  '🤪': 'crazy nebun',
  '😝': 'tongue limba',
  '😆': 'laugh ras',
  '😁': 'grin zambet',
  '😃': 'happy vesel',
  '😏': 'smirk zambet',
  '🤭': 'giggle ras',
  '🤫': 'quiet liniste',
  '🤓': 'nerd ochelari',
  '🧐': 'monocle monoclu',
  '😌': 'calm liniste',
  '🥺': 'please te rog',
  '😬': 'grimace grimasa',
  '😮': 'wow surpriza',
  '😲': 'shocked uimit',
  '😵': 'dizzy ametit',
  '🤯': 'mind blown soc',
  '😷': 'mask masca',
  '🤒': 'sick febra',
  '🤧': 'sneeze raceala',
  '😤': 'angry nervos',
  '😈': 'devil diavol',
  '👻': 'ghost fantoma',
  '🎵': 'music muzica nota',
  '🎶': 'music muzica note',
  '🎸': 'guitar chitara',
  '🎤': 'microphone microfon',
  '🎧': 'headphones casti',
  '🎹': 'piano pian',
  '🎺': 'trumpet trompeta',
  '🥁': 'drum toba',
  '🎂': 'cake tort aniversare',
  '🎈': 'balloon balon',
  '🎊': 'party confetti',
  '🎆': 'fireworks artificii',
  '🎇': 'sparkler artificii',
  '🏆': 'trophy trofeu',
  '⚽': 'football soccer fotbal',
  '🏀': 'basketball baschet',
  '🎯': 'target tinta',
  '🚀': 'rocket racheta',
  '🌟': 'star stea',
  '🌈': 'rainbow curcubeu',
  '💙': 'blue heart inima albastra',
  '💚': 'green heart inima verde',
  '💛': 'yellow heart inima galbena',
  '💜': 'purple heart inima mov',
  '🍉': 'watermelon pepene',
  '🍓': 'strawberry capsuna',
  '🍒': 'cherry cirese',
  '🍎': 'apple mar',
  '🍋': 'lemon lamaie',
  '🍍': 'pineapple ananas',
  '🍇': 'grapes struguri',
  '🍑': 'peach piersica',
  '🍕': 'pizza',
  '🍔': 'burger',
  '🍟': 'fries cartofi',
  '🍩': 'donut gogoasa',
  '🍫': 'chocolate ciocolata',
  '☕': 'coffee cafea',
  '🍺': 'beer bere',
  '🥂': 'cheers noroc vin',
  '🐵': 'monkey maimuta',
  '🐣': 'chick pui',
  '🐸': 'frog broasca',
  '🐝': 'bee albina',
  '🦋': 'butterfly fluture',
  '🦄': 'unicorn',
  '🐬': 'dolphin delfin',
  '🐳': 'whale balena',
  '🖕': 'finger deget',
  '🤬': 'angry injuraturi',
  '🥊': 'boxing box',
  '😒': 'bored plictisit',
  '🙄': 'eyes ochi',
  '😑': 'expressionless indiferent',
  '😐': 'neutral neutru',
  '🤨': 'eyebrow spranceana',
  '😠': 'mad nervos',
  '👿': 'devil drac',
  '💩': 'poop rahat',
  '🤡': 'clown clovn',
  '👺': 'goblin masca',
  '👹': 'monster monstru',
  '💀': 'skull craniu',
  '☠️': 'death moarte',
  '🤢': 'nausea greata',
  '🤮': 'vomit voma',
  '👊': 'punch pumn',
  '✊': 'fist pumn',
  '🤌': 'fingers degete',
  '🤦': 'facepalm palma',
  '💢': 'anger nervi',
  '🚫': 'stop interzis',
  '🇷🇴': 'flag steag romania tricolor',
  '🔵': 'blue albastru',
  '🟡': 'yellow galben',
  '🔴': 'red rosu',
  '🏰': 'castle castel',
  '🧛': 'vampire dracula',
  '🦇': 'bat liliac',
  '🐎': 'horse cal',
  '🐑': 'sheep oaie',
  '🐕': 'dog caine',
  '🦌': 'deer cerb',
  '🦅': 'eagle vultur',
  '🏔️': 'mountain munte',
  '🌻': 'sunflower floarea soarelui',
  '🌽': 'corn porumb',
  '🥨': 'pretzel covrig',
  '🥖': 'bread paine',
  '🧀': 'cheese branza',
  '🍖': 'meat carne',
  '🍲': 'soup ciorba',
  '🍐': 'pear para',
  '🎻': 'violin vioara',
  '🪗': 'accordion acordeon',
  '🏟️': 'stadium stadion',
};

String _foldEmoji(String value) => value.trim().toLowerCase()
    .replaceAll(RegExp('[ăâ]'), 'a')
    .replaceAll('î', 'i')
    .replaceAll(RegExp('[șş]'), 's')
    .replaceAll(RegExp('[țţ]'), 't');
// dart format off
const _categories = [
  ('emojiFaces', LucideData('Smile', [6,12,12,9.5,9.5,6,9,10,.4,.4,6,15,10,.4,.4,0,8,14,3,12,19,16,14])),
  ('emojiLove', LucideData('Heart', [0,12,21,1,4,13,2,-2,6,7,0,12,7,2,17,0,26,6,20,13,5])),
  ('emojiWorld', LucideData('World', [6,12,12,9.5,9.5,6,12,12,4,9.5,0,3,12,1,21,12])),
  ('emojiMoods', LucideData('Wink', [6,12,12,9.5,9.5,6,9,10,.4,.4,0,14,10,3,15.5,8,17,10,0,8,15,3,13,18,16,13])),
  ('emojiParty', LucideData('Music', [6,6,18,3,3,6,17,16,3,3,0,9,18,1,9,6,1,20,3,1,20,16])),
  ('emojiFood', LucideData('Apple', [0,12,8,2,1,-1,1,24,10,21,3,12,20,14,21,2,23,24,23,-1,12,8,0,12,7,3,12,3,16,2])),
  ('emojiRude', LucideData('Bolt', [0,14,2,1,4,14,1,11,14,1,10,22,1,20,10,1,13,10,5])),
  ('emojiRomania', LucideData('Flag', [0,5,21,1,5,4,3,9,1,13,4,3,17,7,21,4,1,21,14,3,17,17,13,14,3,9,11,5,14])),
  ('emojiRecent', LucideIcons.historyClock),
];
// dart format on

class _EmojiSheetState extends State<EmojiSheet> {
  int index = 0;
  final _search = TextEditingController();
  final _focus = FocusNode();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _select(int i) {
    _focus.unfocus();
    _search.clear();
    setState(() {
      index = i;
      _query = '';
    });
  }

  List<String> _results() {
    if (_query.isEmpty) return index == emojiSets.length ? _recent : emojiSets[index];
    final words = _query.split(RegExp(r'\s+'));
    return [
      for (final (i, row) in emojiSets.indexed)
        for (final symbol in row)
          if (words.every((word) =>
              symbol.contains(word) ||
              (_emojiKeywords[symbol] ?? '').contains(word) ||
              _foldEmoji(t(_categories[i].$1)).contains(word)))
            symbol,
    ];
  }

  void _pick(String symbol) {
    if (!isPaletteEmoji(symbol)) return;
    if (widget.controller case final input?) {
      final old = input.value;
      insertChatText(input, symbol);
      if (input.value == old) return;
    }
    _recent.remove(symbol);
    _recent.insert(0, symbol);
    if (_recent.length > 24) _recent.removeLast();
    if (widget.onReaction case final react?) {
      react(symbol);
    } else {
      widget.close();
    }
  }

  Widget _category(int i) {
    final c = context.rc;
    final (label, glyph) = _categories[i];
    final selected = i == index && _query.isEmpty;
    return Pressable(
      label: t(label),
      selected: selected,
      radius: 12,
      onTap: () => _select(i),
      builder: (_, pressed) => AnimatedScale(
        scale: pressed ? .9 : 1,
        duration: motion(context, kMotion),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Lucide(glyph, size: 21, strokeWidth: kIconStroke,
                color: selected ? c.actionText : c.text2),
            const SizedBox(height: 5),
            AnimatedContainer(
              duration: motion(context, kMotion),
              height: 3,
              width: selected ? 18 : 0,
              decoration: BoxDecoration(
                color: c.actionText,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final symbols = _results();
    final title = widget.onReaction == null ? 'Emoji' : t('msgReactions');
    return RSheet(
      label: title,
      onDismiss: widget.close,
      children: [
        RActionHeader(
          title,
          widget.close,
          t('close'),
          leading: RIconFrame(_categories.first.$2),
        ),
        RField(
          controller: _search,
          focusNode: _focus,
          search: true,
          compactSearch: true,
          hint: '${t('search')} emoji',
          textInputAction: TextInputAction.search,
          onChanged: (value) => setState(() => _query = _foldEmoji(value)),
          onCloseSearch: _query.isEmpty ? null : () => _select(index),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(builder: (_, bounds) {
          final width = math.max(44.0, bounds.maxWidth / _categories.length);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final i in [emojiSets.length, ...List.generate(emojiSets.length, (i) => i)])
                SizedBox(width: width, height: 48, child: _category(i)),
            ]),
          );
        }),
        const SizedBox(height: 6),
        Text(
          _query.isEmpty ? t(_categories[index].$1) : '${t('search')} · ${symbols.length}',
          style: rs(context, RipploText.sub, c.text2),
        ),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragEnd: (e) {
            final v = e.primaryVelocity ?? 0;
            if (v.abs() < 150) return;
            final next = index + (v < 0 ? 1 : -1);
            if (next >= 0 && next < _categories.length) {
              _select(next);
            }
          },
          child: AnimatedContainer(
            duration: motion(context, kMotion),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(16)),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 432
                    ? 8
                    : (box.maxWidth / 48).floor().clamp(1, 6);
                final cell = box.maxWidth / columns;
                return Container(
                  constraints: BoxConstraints(
                    minHeight: (24 / columns).ceil() * 52.0,
                  ),
                  child: symbols.isEmpty
                      ? Center(child: RSheetText(_query.isEmpty ? t('emptyRecent') : (locale.value == 'ro' ? 'Niciun emoji găsit' : 'No emoji found')))
                      : TweenAnimationBuilder<double>(
                          key: ValueKey(index),
                          tween: Tween(begin: 0, end: 1),
                          curve: kMotionCurve,
                          duration: motion(context, kMotion),
                          builder: (_, v, child) => Opacity(
                            opacity: v,
                            child: Transform.translate(
                              offset: Offset(0, 8 * (1 - v)),
                              child: child,
                            ),
                          ),
                          child: Wrap(
                            children: [
                              for (final (position, symbol) in symbols.indexed)
                                SizedBox(
                                  width: cell,
                                  height: 52,
                                  child: Pressable(
                                    radius: 22,
                                    selected: widget.onReaction == null
                                        ? null
                                        : widget.selected == symbol,
                                    onTap: () => _pick(symbol),
                                    builder: (_, pressed) => AnimatedScale(
                                      duration: motion(context, kMotion),
                                      curve: kMotionCurve,
                                      scale: pressed ? 1.16 : 1.09,
                                      child: Center(
                                        child: AnimatedContainer(
                                          duration: motion(context, kMotion),
                                          padding: const EdgeInsets.all(2),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            boxShadow: [
                                              if (pressed)
                                                BoxShadow(
                                                  color: c.action.withValues(
                                                    alpha: .38,
                                                  ),
                                                  blurRadius: 10,
                                                ),
                                            ],
                                            color: c.action.withValues(
                                              alpha: widget.selected == symbol
                                                  ? .23
                                                  : pressed
                                                  ? .12
                                                  : 0,
                                            ),
                                            border: Border.all(
                                              color: c.actionText.withValues(
                                                alpha: widget.selected == symbol
                                                    ? .64
                                                    : 0,
                                              ),
                                            ),
                                          ),
                                          child: EmojiMotion(
                                            symbol,
                                            picker: true,
                                            phase: position % columns +
                                                (position ~/ columns) % 4,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class AnimatedSymbol extends StatelessWidget {
  const AnimatedSymbol(this.symbol, {super.key});
  final String symbol;
  @override
  Widget build(BuildContext context) => EmojiMotion(symbol);
}

const groupMenuIcon = LucideData('Group menu', [
  6,
  12,
  5,
  .65,
  .65,
  6,
  12,
  12,
  .65,
  .65,
  6,
  12,
  19,
  .65,
  .65,
]);

// Resolve names locally. Disambiguate missing or duplicate contact names.
String groupMemberName(RipploState state, Chat group, String id) {
  final name = state.contact(id)?.name.trim() ?? '';
  final duplicate =
      group.members?.whereType<String>().any(
        (other) => other != id && state.contact(other)?.name.trim() == name,
      ) ??
      false;
  if (name.isNotEmpty && !duplicate) return name;
  final suffix = id.length > 6 ? id.substring(id.length - 6) : id;
  return "${name.isEmpty ? t('groupMember') : name} · $suffix";
}

// One pair per participant, in light/dark order. Do not select by name or
// hash modulo the palette length: those would allow color collisions.
const _authorColors = [
  (Color(0xFF0B68BA), Color(0xFF67B3F6)),
  (Color(0xFF167453), Color(0xFF90EACA)),
  (Color(0xFF995014), Color(0xFFE99958)),
  (Color(0xFFA507DF), Color(0xFFE197FC)),
  (Color(0xFFBE0B35), Color(0xFFF77A98)),
  (Color(0xFF746716), Color(0xFFEADE90)),
  (Color(0xFF0F7275), Color(0xFF58E4E9)),
  (Color(0xFF080CF7), Color(0xFF9799FC)),
  (Color(0xFF3C7107), Color(0xFFAFF667)),
  (Color(0xFFBC3824), Color(0xFFEA9C90)),
  (Color(0xFF99147F), Color(0xFFED73D4)),
  (Color(0xFF047715), Color(0xFF97FCA6)),
  (Color(0xFF096F98), Color(0xFF67CEF6)),
  (Color(0xFF895D1A), Color(0xFFEAC690)),
  (Color(0xFF3C1499), Color(0xFFAF93F1)),
  (Color(0xFFCB0669), Color(0xFFFC97C9)),
  (Color(0xFF5F6C06), Color(0xFFE3F667)),
  (Color(0xFF167464), Color(0xFF90EADB)),
  (Color(0xFF143C99), Color(0xFF7C9EEE)),
  (Color(0xFF177704), Color(0xFFA8FC97)),
];

Map<String, Color> groupAuthorColors(
  Iterable<String> participants,
  RipploColors c,
) {
  // The local user is not in chat.members. Include them before sorting so
  // all phones use the same slots regardless of roster order or nicknames.
  final sorted = participants.toSet().toList()..sort();
  return {
    for (final (i, id) in sorted.take(_authorColors.length).indexed)
      id: c.light ? _authorColors[i].$1 : _authorColors[i].$2,
  };
}

class GroupAuthor extends StatelessWidget {
  const GroupAuthor(this.name, this.color, {super.key, this.glow = false});
  final bool glow;
  final String name;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    Widget label(double radius) => Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: rs(context, RipploText.labelMedium, color).copyWith(
          fontWeight: FontWeight.w600,
          shadows: glow && color != null
              ? [
                  Shadow(
                    color: color!.withValues(alpha: .24),
                    blurRadius: radius,
                  ),
                ]
              : null,
        ),
      ),
    );
    if (!glow || MediaQuery.disableAnimationsOf(context)) return label(4);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 4),
      duration: kMotion,
      curve: Curves.easeOut,
      builder: (_, radius, child) => label(radius),
    );
  }
}

class ChatActions extends StatelessWidget {
  const ChatActions(
    this.chat,
    this.toggle, {
    super.key,
    this.search,
    this.shared,
  });
  final Chat chat;
  final ValueChanged<String> toggle;
  final VoidCallback? search, shared;

  @override
  Widget build(BuildContext context) => RCard(
    children: [
      if (search != null)
        REntry(LucideIcons.search, t('search'), opens: true, onTap: search),
      if (shared != null)
        REntry(
          LucideIcons.picture,
          t('sharedItems'),
          subtitle: RHint(t('sharedItemsHint')),
          opens: true,
          onTap: shared,
        ),
      for (final (key, icon, off, on) in const [
        ('pinned', LucideIcons.pushPin, 'pinChat', 'unpinChat'),
        ('archived', LucideIcons.archiveBox, 'archiveChat', 'restoreChat'),
      ])
        REntry(
          icon,
          t(chat[key] == true ? on : off),
          trailing: chat[key] == true
              ? Lucide(LucideIcons.check, size: 18, color: context.rc.ok)
              : null,
          onTap: () => toggle(key),
        ),
    ],
  );
}

class GroupOptions extends StatelessWidget {
  const GroupOptions(
    this.group,
    this.state,
    this.editor,
    this.close, {
    super.key,
    this.core,
    this.decorateTitle,
    required this.onSearch,
    required this.onShared,
    required this.onToggle,
    required this.onAlerts,
  });
  final Core? core;
  final Chat group;
  final Widget Function(Widget)? decorateTitle;
  final RipploState state;
  final TextEditingController editor;
  final VoidCallback close, onSearch, onShared;
  final ValueChanged<String> onToggle, onAlerts;

  @override
  Widget build(BuildContext context) {
    final members = group.members?.whereType<String>().toList() ?? [];
    final colors = groupAuthorColors([
      ?state.profile?.ripploId,
      ...members,
    ], context.rc);
    final owner = group['owner'];
    final pending = group.handoff;
    final other = pending?['phase'] == 'invited' ? owner : pending?['target'];
    final transferName = other is String
        ? core?.contactOf(other)?.name ?? group.name
        : group.name;
    final selfId = state.profile?.ripploId;
    final readOnly = !group.canPost(selfId);
    void mention(String target) {
      insertChatText(editor, '@$target ');
      close();
    }

    return RSheet(
      onDismiss: close,
      label: t('groupOptions'),
      children: [
        RActionHeader(
          group.name,
          close,
          t('close'),
          decorateTitle: decorateTitle,
          leading: group.groupPhoto == null
              ? Avatar(name: group.name, group: true, size: 40)
              : ProfilePicture(
                  name: group.name,
                  photo: group.groupPhoto,
                  size: 40,
                ),
        ),
        if (core != null &&
            selfId != null &&
            selfId == owner &&
            !group.frozen &&
            !group.excluded)
          REntry(
            LucideIcons.picture,
            t('groupPicture'),
            opens: true,
            onTap: () => chooseGroupPicture(context, core!, group, selfId),
          ),
        if (group['description'] case final String about when about.isNotEmpty)
          RSheetText(about),
        if (group['announcements'] == true) RSheetText(t('ownerPosts')),
        if (core != null && group.frozen && owner is String)
          REntry(
            LucideIcons.users,
            t(
              group.recoveringAuthority
                  ? 'recoverOwner'
                  : group.handoff?['phase'] == 'invited'
                  ? 'offerOwner'
                  : 'log_transfer',
            ),
            subtitle: RHint(
              group.handoff == null ? t('checkOwner') : transferName,
            ),
            opens: true,
            onTap: () => groupDialog(
              context,
              core!,
              group,
              owner,
              group.recoveringAuthority ? t('recoverOwner') : transferName,
              action: 'authority',
            ),
          ),
        if (core != null && !group.frozen && group.canInvite(selfId))
          REntry(
            LucideIcons.plus,
            t('log_add'),
            opens: true,
            onTap: () => groupDialog(
              context,
              core!,
              group,
              selfId!,
              t('log_add'),
              action: 'invite',
            ),
          ),
        if (core != null &&
            !group.frozen &&
            selfId == owner &&
            (group['bans'] as List? ?? []).isNotEmpty)
          REntry(
            LucideIcons.users,
            t('memberBans'),
            opens: true,
            onTap: () => groupDialog(
              context,
              core!,
              group,
              selfId!,
              t('memberBans'),
              action: 'bans',
            ),
          ),
        if (core != null && !group.frozen && selfId == owner)
          REntry(
            LucideIcons.users,
            t('modPosting'),
            subtitle: RHint(t('post_${group.posting}')),
            onTap: () => groupDialog(
              context,
              core!,
              group,
              selfId!,
              t('modPosting'),
              action: 'posting',
            ),
          ),
        if (core != null &&
            ['admin', 'moderator'].contains(group.role(selfId)) &&
            group['modLog'] != null)
          REntry(
            LucideIcons.historyClock,
            t('modLog'),
            onTap: () => groupDialog(
              context,
              core!,
              group,
              selfId!,
              t('modLog'),
              action: 'log',
            ),
          ),
        if (selfId == owner &&
            (group['pendingMod'] as List? ?? const []).isNotEmpty)
          RSheetText(
            t('memberSync', {
              'count': {
                for (final item in group['pendingMod'] as List)
                  ...item['to'] as List,
              }.length,
            }),
          ),
        if (group['modRefused'] == true) RSheetText(t('modFailed')),
        if (group['requestMod'] != null) RSheetText(t('modRequested')),
        ChatActions(group, onToggle, search: onSearch, shared: onShared),
        RSection(t('groupAlerts')),
        RSeg<String>(
          options: [
            ('all', t('alertsAll')),
            ('mentions', t('mentions')),
            ('off', t('alertsOff')),
          ],
          value: group['alerts'] as String? ?? 'all',
          onChanged: onAlerts,
        ),
        if (group.excluded)
          RSheetText(t('memberExited'))
        else ...[
          RSection(t('members', {'n': members.length + 1})),
          RCard(
            marginBottom: 0,
            children: [
              if (!readOnly)
                REntry(
                  LucideIcons.users,
                  t('mentionAll'),
                  onTap: () => mention('all'),
                ),
              for (final id in [state.profile?.ripploId, ...members])
                if (id != null)
                  Builder(
                    builder: (context) {
                      final self = id == state.profile?.ripploId;
                      final name = self
                          ? state.profile!.name
                          : groupMemberName(state, group, id);
                      final target = state.contact(id)?.name.trim() ?? '';
                      final canMention =
                          !self && !readOnly && target.isNotEmpty;
                      return RRow(
                        onTap: canMention ? () => mention(target) : null,
                        children: [
                          Avatar(
                            name: name,
                            photo: self
                                ? state.profile?.avatar
                                : state.contact(id)?.avatar,
                            size: 34,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                RListName(
                                  name,
                                  color:
                                      rankColor(
                                        group.role(id),
                                        context.rc.light,
                                      ) ??
                                      (group.revision == 0 ? colors[id] : null),
                                ),
                                if (!group.recoveringAuthority && owner != null)
                                  RHint(
                                    owner == id
                                        ? t('creator')
                                        : t('role_${group.role(id)}'),
                                  ),
                                if (group.mutedUntil(id) >
                                    DateTime.now().millisecondsSinceEpoch)
                                  RHint(restrictionTime(group.mutedUntil(id))),
                              ],
                            ),
                          ),
                          if (core != null &&
                              !group.frozen &&
                              group.canRemove(selfId, id))
                            RIconBtn(
                              label: t('modManage'),
                              icon: groupMenuIcon,
                              onTap: () =>
                                  groupDialog(context, core!, group, id, name),
                            ),
                          if (canMention)
                            Text(
                              '@',
                              style: rs(
                                context,
                                RipploText.body,
                                context.rc.text2,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
            ],
          ),
        ],
      ],
    );
  }
}
