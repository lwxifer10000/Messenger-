import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/core/reactions.dart';
import 'package:ripplo/ui/components/animated_symbol.dart';
import 'package:ripplo/ui/components/chat_tools.dart' show EmojiSheet;
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/ui/views/chat_list_view.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  testWidgets(
    'chat menu manages reminders, pins, mute and archive without folders',
    (tester) async {
      final sc = scene('chats-list');
      final chat = sc.state.chats.first;
      chat.unread = 0;
      chat['folder'] = 'Călătorii';
      chat['alerts'] = 'mentions';
      await pumpScreen(
        tester,
        ChatsView(state: sc.state),
        theme: Brightness.dark,
        scene: sc,
      );
      Future<void> tap(String key) async {
        final item = find.text(t(key)).last;
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> menu(String key) async {
        await tester.longPress(find.text(chat.name).first);
        await tester.pumpAndSettle();
        expect(find.text('Călătorii'), findsNothing);
        expect(find.text('Add to folder'), findsNothing);
        await tap(key);
      }

      await menu('chatUnread');
      expect(chat['manualUnread'], true);
      expect(chat.unread, 0);
      await menu('chatRead');
      expect(chat['manualUnread'], isNull);
      await menu('msgPin');
      expect(chat['pinned'], true);
      await menu('chatMute');
      expect(chat['alerts'], 'off');
      await menu('chatUnmute');
      expect(chat['alerts'], 'mentions');
      await menu('msgSelect');
      expect(find.text('Add to folder'), findsNothing);
      await tester.tap(find.bySemanticsLabel(t('cancel')).first);
      await tester.pumpAndSettle();
      await menu('chatArchive');
      expect(chat['archived'], true);
      await tap('archivedChats');
      await menu('restoreChat');
      expect(chat['archived'], isNull);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('quick and expanded reactions use only animated chat emoji', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final key = GlobalKey<ChatViewState>();
    await pumpScreen(
      tester,
      ChatView(key: key, id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    final state = key.currentState!;
    final m = state.msgs.lastWhere(
      (m) => m.from == 'me' && m.text != null && m.att == null,
    );
    final target = find.byKey(state.keys[m.id]!);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.longPress(target);
    await tester.pumpAndSettle();
    List<String> icons() => tester
        .widgetList<EmojiMotion>(find.byType(EmojiMotion))
        .where((e) => e.picker)
        .map((e) => e.symbol)
        .toList();
    expect(icons(), quickReactions);
    expect(
      quickReactions,
      everyElement(isIn(emojiSets.expand((list) => list))),
    );
    expect(validReaction('🛟'), isFalse);
    expect(validReaction(clearReaction), isTrue);
    expect(isPaletteEmoji(clearReaction), isFalse);
    await tester.tap(find.bySemanticsLabel(t('msgReactions')).first);
    await tester.pumpAndSettle();
    expect(find.byType(EmojiSheet), findsOneWidget);
    expect(icons(), emojiSets.first);
    await tester.tap(find.bySemanticsLabel(t('emojiLove')).first);
    await tester.pumpAndSettle();
    expect(icons(), emojiSets[1]);
    final draft = state.text.text;
    await tester.tap(find.byType(EmojiMotion).first);
    await tester.pumpAndSettle();
    expect(
      state.flashSeq,
      0,
      reason: 'Opening reactions must not also tap the quoted message',
    );
    expect(state.text.text, draft);
    expect(find.byType(EmojiSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a normal tap follows a quote, a long press opens only actions', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final key = GlobalKey<ChatViewState>();
    await pumpScreen(
      tester,
      ChatView(key: key, id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    final state = key.currentState!;
    final reply = state.msgs.lastWhere(
      (m) => m.re?['mid'] != null && m.re?['text'] != null && m.from == 'me',
    );
    final quote = find.byKey(state.keys[reply.id]!);
    await tester.ensureVisible(quote);
    await tester.pumpAndSettle();
    await tester.longPress(quote);
    await tester.pumpAndSettle();
    expect(state.flashSeq, 0);
    expect(find.text(t('msgReply')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(quote);
    await tester.pump();
    expect(state.flashId, reply.re?['mid']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group counts follow each author despite delayed reactions', (
    tester,
  ) async {
    final sc = scene('chat-group');
    final msgs = sc.state.msgs(sc.id!)!;
    final original = msgs.lastWhere(
      (m) => m.text != null && !m.unsent && m.from != 'system',
    );
    void react(String from, int seq, String symbol) {
      msgs.add(
        Msg(
          sc.state.map({
            'id': '$from-$seq',
            'from': from,
            'chatId': sc.id,
            'ts': sc.nowMs + seq,
            'status': 'received',
            'text': symbol,
            're': {'mid': original.id},
            'reaction': seq,
          }),
        ),
      );
    }

    react(kBobId, 1, '😂');
    react(kCarolId, 1, '😂');
    final key = GlobalKey<ChatViewState>();
    await pumpScreen(
      tester,
      ChatView(key: key, id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    final bubble = find.byKey(key.currentState!.keys[original.id]!);
    final faces = find.descendant(
      of: bubble,
      matching: find.byWidgetPredicate((w) => w is EmojiMotion && w.picker),
    );
    final two = find.descendant(of: bubble, matching: find.text('2'));
    expect(two, findsOneWidget);
    expect(faces, findsOneWidget);
    react(kBobId, 3, '✖️');
    react(kBobId, 2, '👍');
    await tester.pumpAndSettle();
    expect(two, findsNothing);
    expect(faces, findsOneWidget);
    expect(tester.widget<EmojiMotion>(faces).symbol, '😂');
    react(kCarolId, 2, '✖️');
    await tester.pumpAndSettle();
    expect(faces, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('queued reactions replace older ones without an extra bubble', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final msgs = sc.state.msgs(sc.id!)!;
    final original = msgs.lastWhere(
      (m) => m.text != null && m.from != 'system' && !m.unsent,
    );
    Msg react(int n, String symbol, String status) => Msg(
      sc.state.map({
        'id': 'reaction-$n',
        'from': 'me',
        'chatId': sc.id!,
        'ts': original.ts + 1000 + n,
        'text': symbol,
        're': {'mid': original.id},
        'status': status,
        'reaction': n,
      }),
    );
    msgs.add(react(2, '🦄', 'out_of_range'));
    msgs.add(react(1, '🥳', 'delivered'));
    final key = GlobalKey<ChatViewState>();
    await pumpScreen(
      tester,
      ChatView(key: key, id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    expect(key.currentState!.keys.containsKey('reaction-2'), isFalse);
    expect(
      find.byWidgetPredicate(
        (w) => w is EmojiMotion && w.symbol == '🦄' && w.picker,
      ),
      findsOneWidget,
    );
    expect(find.text('🦄'), findsOneWidget);
    expect(find.text('🥳'), findsNothing);
    msgs.add(react(3, '✖️', 'failed'));
    await tester.pumpAndSettle();
    expect(find.text('🦄'), findsNothing);
    expect(find.text('✖️'), findsNothing);
    expect(
      find.bySemanticsLabel('${t('status_failed')} · ${t('retry')}'),
      findsOneWidget,
    );
    msgs.last.status = 'delivered';
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel('${t('status_failed')} · ${t('retry')}'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
  for (final theme in Brightness.values) {
    testWidgets('menu on both sides, pin, select and reply in ${theme.name}', (
      tester,
    ) async {
      final sc = scene('chat-messages');
      final key = GlobalKey<ChatViewState>();
      await pumpScreen(
        tester,
        ChatView(key: key, id: sc.id!, state: sc.state, live: false),
        theme: theme,
        scene: sc,
      );
      await tester.pumpAndSettle();
      final state = key.currentState!;
      Future<void> open(bool mine) async {
        final m = state.msgs.lastWhere(
          (m) =>
              (m.from == 'me') == mine &&
              m.from != 'system' &&
              m.text != null &&
              m.att == null,
        );
        final target = find.byKey(state.keys[m.id]!);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.longPress(target);
        await tester.pumpAndSettle();
        for (final key in [
          'msgReply',
          'copyPoint',
          'msgForward',
          'msgSelect',
          'msgInfo',
          'delete',
        ]) {
          expect(find.text(t(key)), findsOneWidget);
        }
      }

      await open(true);
      await tester.tap(find.text(t('msgPin')));
      await tester.pumpAndSettle();
      expect(find.text(t('msgPinned')), findsOneWidget);
      await open(false);
      await tester.tap(find.text(t('msgSelect')));
      await tester.pumpAndSettle();
      expect(find.text(t('msgCount', {'n': 1})), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await open(false);
      await tester.tap(find.text(t('msgReply')));
      await tester.pumpAndSettle();
      expect(state.replyTo, isNotNull);
      expect(tester.takeException(), isNull);
    });
  }
}
