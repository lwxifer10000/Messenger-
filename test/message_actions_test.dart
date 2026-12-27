import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/ui/ui_request_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart' show RSheet;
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

  Msg target(Scene sc) => sc.state
      .msgs(sc.id!)!
      .lastWhere((m) => m.text != null && !m.unsent && m.from != 'system');
  void react(Scene sc, Msg target, String from, int seq, String symbol) {
    sc.state
        .msgs(sc.id!)!
        .add(
          Msg(
            sc.state.map({
              'id': '$from-$seq',
              'chatId': sc.id,
              'from': from,
              'ts': sc.nowMs + seq,
              'text': symbol,
              'status': from == 'me' ? 'delivered' : 'received',
              'reaction': seq,
              're': {'mid': target.id},
            }),
          ),
        );
  }

  Future<Msg> openTextMenu(WidgetTester tester, Scene sc) async {
    final key = GlobalKey<ChatViewState>();
    await pumpScreen(
      tester,
      ChatView(key: key, id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    final chat = key.currentState!;
    final item = chat.msgs.lastWhere(
      (m) => m.from != 'system' && (m.text ?? '').isNotEmpty && m.att == null,
    );
    final row = find.byKey(chat.keys[item.id]!);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.longPress(row);
    await tester.pumpAndSettle();
    return item;
  }

  testWidgets('forward sheet excludes untrusted and read-only destinations', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    addTearDown(ui.reset);
    for (final name in ['Eligible', 'Pending', 'Conflict', 'Announcements']) {
      final group = name == 'Announcements';
      if (!group) {
        sc.state.contacts[name] = {
          'id': name,
          'name': name,
          if (name == 'Pending') 'request': 'incoming',
          if (name == 'Conflict') 'conflict': true,
        };
      }
      sc.state.chats.add(
        Chat(
          sc.state.map({
            'id': name,
            'name': name,
            'type': group ? 'group' : 'direct',
            if (group) ...{'owner': 'someoneElse', 'announcements': true},
          }),
        ),
      );
    }
    await openTextMenu(tester, sc);
    await tester.tap(find.text(t('msgForward')));
    await tester.pumpAndSettle();
    expect(find.text('Eligible'), findsOneWidget);
    for (final name in ['Pending', 'Conflict', 'Announcements']) {
      expect(find.text(name), findsNothing);
    }
    expect(ui.confirm, isNull);
    await tester.tap(find.text('Eligible'));
    await tester.pumpAndSettle();
    expect(ui.confirm!.text, contains('Eligible'));
    ui.closeTop();
    expect(ui.confirm, isNull);
  });

  testWidgets(
    'copy from chat delegates only message text and reports refusal',
    (tester) async {
      const channel = MethodChannel('ripplo/mesh', JSONMethodCodec());
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        throw PlatformException(code: 'clipboard_unavailable');
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        ui.reset();
      });
      final message = await openTextMenu(tester, scene('chat-messages'));
      await tester.tap(find.text(t('copyPoint')));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'copySensitive');
      expect(calls.single.arguments, {'text': message.text});
      expect(ui.toastText, t('msgActionError'));
      await tester.pump(UiState.toastDuration);
    },
  );

  testWidgets('a legacy reply cannot display an invented quote or location', (
    tester,
  ) async {
    final sc = scene('chat-group');
    final original = target(sc);
    original.text = 'geo:45.123,25.456';
    sc.state
        .msgs(sc.id!)!
        .add(
          Msg(
            sc.state.map({
              'id': 'legacy',
              'chatId': sc.id,
              'from': kBobId,
              'ts': sc.nowMs + 1,
              'text': 'reply body',
              'status': 'received',
              're': {
                'mid': original.id,
                'who': original.from == 'me'
                    ? sc.state.profile!.ripploId
                    : original.from,
                'text': 'untrusted quote',
              },
            }),
          ),
        );
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    final labels = find.semantics
        .byPredicate((_) => true)
        .evaluate()
        .map((node) => node.label)
        .join('\n');
    expect(labels, contains('reply body'));
    expect(labels, isNot(contains('untrusted quote')));
    expect(labels, isNot(contains('geo:45.123')));
    expect(
      RegExp(RegExp.escape(t('location'))).allMatches(labels).length,
      greaterThanOrEqualTo(2),
    );
  });

  for (final animate in [true, false]) {
    testWidgets(
      'reading position survives reactions above the viewport (animate=$animate)',
      (tester) async {
        final sc = scene('chat-group');
        final original = target(sc);
        final key = GlobalKey<ChatViewState>();
        final rows = sc.state.msgs(sc.id!)!;
        for (var i = 0; i < 42; i++) {
          rows.add(
            Msg(
              sc.state.map({
                ...original,
                'id': 'reading-$i',
                'text': 'Line $i',
              }),
            ),
          );
        }
        await pumpScreen(
          tester,
          ChatView(key: key, id: sc.id!, state: sc.state, live: false),
          theme: Brightness.dark,
          scene: sc,
        );
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: !animate);
        await tester.pumpAndSettle();
        final scroll = key.currentState!.scroll;
        final reading = find.byKey(key.currentState!.keys['reading-18']!);
        await Scrollable.ensureVisible(tester.element(reading), alignment: .35);
        await tester.pumpAndSettle();
        expect(scroll.position.extentAfter, greaterThan(150));
        expect(
          tester
              .getBottomLeft(find.byKey(key.currentState!.keys[original.id]!))
              .dy,
          lessThan(0),
        );
        final start = tester.getTopLeft(reading).dy;
        Future<void> check() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getTopLeft(reading).dy, closeTo(start, .5));
          await tester.pump(const Duration(milliseconds: 90));
          expect(tester.getTopLeft(reading).dy, closeTo(start, .5));
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(reading).dy, closeTo(start, .5));
        }

        react(sc, original, kBobId, 1, '😂');
        await check();
        react(sc, original, kBobId, 2, '✖️');
        await check();
        react(
          sc,
          rows.firstWhere((m) => m.id == 'reading-39'),
          kCarolId,
          1,
          '❤️',
        );
        await check();
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        react(sc, original, kBobId, 3, '🥳');
        await tester.pumpAndSettle();
        expect(scroll.position.extentAfter, lessThan(1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'a new group member joining the same emoji replays only the changed symbol',
    (tester) async {
      final sc = scene('chat-group');
      final original = target(sc);
      react(sc, original, kBobId, 1, '😂');
      react(sc, original, 'me', 1, '👍');
      await pumpScreen(
        tester,
        ChatView(id: sc.id!, state: sc.state, live: false),
        theme: Brightness.dark,
        scene: sc,
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      await tester.pumpAndSettle();
      final bar = find.byKey(ValueKey('reactions-${original.id}'));
      Finder motionOf(String symbol) => find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) => w is EmojiMotion && w.symbol == symbol,
        ),
      );
      final unchanged = tester.state(motionOf('👍'));
      final laugh = tester.state(motionOf('😂'));
      // Two changes arrive before the next frame, keeping the count at one.
      react(sc, original, kBobId, 2, '✖️');
      react(sc, original, kCarolId, 1, '😂');
      await tester.pumpAndSettle();
      expect(tester.state(motionOf('👍')), same(unchanged));
      expect(tester.state(motionOf('😂')), isNot(same(laugh)));
    },
  );

  testWidgets(
    'reaction preview hides raw locations and jumps to the original',
    (tester) async {
      final sc = scene('chat-messages');
      final original = target(sc);
      original.text = 'geo:45.123,25.456';
      final key = GlobalKey<ChatViewState>();
      react(sc, original, 'me', 1, '👍');
      await pumpScreen(
        tester,
        ChatView(key: key, id: sc.id!, state: sc.state, live: false),
        theme: Brightness.dark,
        scene: sc,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('reactions-${original.id}')));
      await tester.pumpAndSettle();
      final quote = find.byKey(const ValueKey('reaction-original'));
      expect(
        find.descendant(of: quote, matching: find.text(t('location'))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: quote, matching: find.textContaining('45.123')),
        findsNothing,
      );
      await tester.tap(quote);
      await tester.pump();
      expect(key.currentState!.flashId, original.id);
      expect(find.byType(RSheet), findsNothing);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('only a changed reaction replays and motion stops', (
    tester,
  ) async {
    final sc = scene('chat-group');
    final original = target(sc);
    react(sc, original, kBobId, 1, '😂');
    react(sc, original, 'me', 1, '❤️');
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    final bar = find.byKey(ValueKey('reactions-${original.id}'));
    Finder motionOf(String symbol) => find.descendant(
      of: bar,
      matching: find.byWidgetPredicate(
        (w) => w is EmojiMotion && w.symbol == symbol,
      ),
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: false);
    await tester.pumpAndSettle();
    final heart = tester.state(motionOf('❤️'));
    final laugh = tester.state(motionOf('😂'));
    react(sc, original, kCarolId, 3, '😂');
    // RipploState coalesces notifications into a microtask before the rebuild.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.descendant(of: bar, matching: find.text('2')), findsOneWidget);
    expect(tester.state(motionOf('❤️')), same(heart));
    final replay = tester.state(motionOf('😂'));
    expect(replay, isNot(same(laugh)));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpAndSettle();
    react(sc, original, kCarolId, 2, '👍');
    await tester.pumpAndSettle();
    expect(tester.state(motionOf('😂')), same(replay));
    expect(motionOf('👍'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pumpAndSettle();
    react(sc, original, kCarolId, 4, '❤️');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live group details filter by author choice and keep a draft', (
    tester,
  ) async {
    final sc = scene('chat-group');
    final original = target(sc);
    final key = GlobalKey<ChatViewState>();
    react(sc, original, kBobId, 1, '😂');
    react(sc, original, 'me', 1, '❤️');
    react(sc, original, kCarolId, 1, '❤️');
    await pumpScreen(
      tester,
      ChatView(key: key, id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    key.currentState!.text.text = 'draft';
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('reactions-${original.id}')));
    await tester.pumpAndSettle();
    Finder member(String id) => find.descendant(
      of: find.byType(RSheet),
      matching: find.byKey(ValueKey(id)),
    );
    expect(member('me'), findsOneWidget);
    expect(member(kBobId), findsOneWidget);
    expect(member(kCarolId), findsOneWidget);
    expect(find.text(t('reactionRemoveHint')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('filter-😂')));
    await tester.pumpAndSettle();
    expect(member('me'), findsNothing);
    expect(member(kBobId), findsOneWidget);
    expect(member(kCarolId), findsNothing);
    react(sc, original, kBobId, 3, '✖️');
    react(sc, original, kBobId, 2, '😂');
    await tester.pumpAndSettle();
    expect(member(kBobId), findsNothing);
    expect(member(kCarolId), findsOneWidget);
    expect(member('me'), findsOneWidget);
    expect(find.byKey(const ValueKey('filter-😂')), findsNothing);
    await tester.tap(find.text(t('reactionChange')));
    await tester.pumpAndSettle();
    expect(tester.widget<EmojiSheet>(find.byType(EmojiSheet)).selected, '❤️');
    expect(key.currentState!.text.text, 'draft');
    expect(tester.takeException(), isNull);
  });

  testWidgets('direct details support addition, removal and the empty state', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final original = target(sc);
    react(sc, original, kBobId, 1, '😎');
    final bar = find.byKey(ValueKey('reactions-${original.id}'));
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.light,
      scene: sc,
    );
    await tester.pumpAndSettle();
    await tester.tap(bar);
    await tester.pumpAndSettle();
    expect(find.text(t('reactionAdd')), findsOneWidget);
    react(sc, original, kBobId, 2, '✖️');
    await tester.pumpAndSettle();
    expect(find.text(t('reactionEmpty')), findsOneWidget);
    expect(bar, findsNothing);
    react(sc, original, 'me', 1, '😎');
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('reactionRemoveHint')));
    await tester.pumpAndSettle();
    expect(find.byType(RSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact reactions keep my choice visible in a narrow group', (
    tester,
  ) async {
    final sc = scene('chat-group');
    final original = target(sc);
    for (final (i, symbol) in ['👍', '😂', '🥳', '❤️', '😎', '🦄'].indexed) {
      react(sc, original, i == 5 ? 'me' : 'peer$i', 1, symbol);
    }
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    tester.view.physicalSize = const Size(640, 1420);
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    await tester.pumpAndSettle();
    final bar = find.byKey(ValueKey('reactions-${original.id}'));
    final icons = find.descendant(of: bar, matching: find.byType(EmojiMotion));
    expect(icons, findsNWidgets(4));
    expect(
      tester.widgetList<EmojiMotion>(icons).map((w) => w.symbol),
      contains('🦄'),
    );
    expect(find.descendant(of: bar, matching: find.text('+2')), findsOneWidget);
    await tester.tap(bar);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('filter-😎')), findsOneWidget);
    expect(find.byKey(const ValueKey('filter-❤️')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a reaction does not scroll past the message being read', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final original = target(sc);
    final key = GlobalKey<ChatViewState>();
    for (var i = 0; i < 32; i++) {
      sc.state
          .msgs(sc.id!)!
          .add(
            Msg(
              sc.state.map({
                ...original,
                'id': 'long-$i',
                'text': 'A message $i',
              }),
            ),
          );
    }
    await pumpScreen(
      tester,
      ChatView(key: key, id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.pumpAndSettle();
    final scroll = key.currentState!.scroll;
    expect(scroll.position.maxScrollExtent, greaterThan(200));
    scroll.jumpTo(80);
    await tester.pumpAndSettle();
    react(sc, original, kBobId, 1, '😂');
    await tester.pumpAndSettle();
    expect(scroll.offset, 80);
    react(sc, original, kBobId, 2, '✖️');
    await tester.pumpAndSettle();
    expect(scroll.offset, 80);
    expect(tester.takeException(), isNull);
  });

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
      await tap('8 h');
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
