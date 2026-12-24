import 'package:ripplo/ui/ui_request_state.dart' show ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/ui/shared_widgets.dart';

import '../support/fixtures.dart';
import '../support/pump_screen.dart';

const List<String> kChatScenes = [
  'chat-empty',
  'chat-messages',
  'chat-messages-accent',
  'chat-typing',
  'chat-composer',
  'chat-reply',
  'chat-staged',
  'chat-staged-two',
  'chat-unverified',
  'chat-group',
];

const Map<String, double> scrollOffsets = {
  'chat-reply': 53.25,
  'chat-staged-two': 53.25,
};

Future<void> pumpChat(
  WidgetTester tester,
  String name,
  Brightness theme,
) async {
  final sc = scene(name);
  for (final id in sc.state.messages.keys) {
    for (final m in sc.state.msgs(id)!) {
      final aid = m.att?.attId;
      if (aid != null && sc.blobs.containsKey(aid)) {
        m.att!.bytes = sc.blobs[aid];
      }
    }
  }
  if (name == 'chat-typing') sc.state.typing[sc.id!] = [sc.id!];
  final replyText = sc.extras['replyText'] as String?;
  final staged = (sc.extras['staged'] as List?) ?? const [];
  final key = GlobalKey<ChatViewState>();
  await pumpScreen(
    tester,
    ChatView(
      key: key,
      id: sc.id!,
      state: sc.state,
      live: false,
      initialText: (sc.extras['text'] as String?) ?? '',
      typingFreeze: Duration.zero,
    ),
    theme: theme,
    scene: sc,
  );
  final ctx = tester.element(find.byType(ChatView));
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, ctx);
    }
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  if (replyText != null) {
    key.currentState!.replyToMessage(
      sc.state.msgs(sc.id!)!.firstWhere((m) => m.text == replyText),
    );
  }
  if (staged.isNotEmpty) {
    key.currentState!.stageMedia([
      for (final s in staged)
        StagedMedia(
          bytes: fixturePng((s as List)[0] as int, s[1] as int),
          kind: 'image',
          type: 'image/png',
        ),
    ]);
  }
  await tester.pump();
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, ctx);
    }
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  final offset = scrollOffsets[name];
  if (offset != null) {
    final scrollable = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(Scrollable),
    );
    tester.state<ScrollableState>(scrollable.first).position.jumpTo(offset);
    await tester.pump();
  }
}

void main() {
  setUpAll(setUpGoldens);
  for (final theme in Brightness.values) {
    testWidgets('delivery panel ${theme.name}', (tester) async {
      await pumpChat(tester, 'chat-messages', theme);
      final state = tester.state<ChatViewState>(find.byType(ChatView));
      final msg = state.st
          .msgs(state.widget.id)!
          .firstWhere((m) => m.text == 'Coffee at 10:30 then');
      msg['deliveryRoute'] = 'bluetooth';
      msg['status'] = 'delivered';
      msg['readByPeer'] = true;
      await tester.tapAt(
        tester.getBottomLeft(find.byKey(state.keys[msg.id]!)) +
            const Offset(26, -15),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Bluetooth'), findsOneWidget);
      expect(find.text('Unsend'), findsOneWidget);
      await expectGolden(tester, 'chat', 'delivery-panel', theme);
      await tester.tap(find.text('Unsend'));
      await tester.pumpAndSettle();
      expect(ui.confirm, isNotNull);
      ui.confirm = null;
    });
    testWidgets('inline search and actions ${theme.name}', (tester) async {
      await pumpChat(tester, 'chat-messages', theme);
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is RIconBtn && w.icon == LucideIcons.search,
        ),
      );
      await tester.pumpAndSettle();
      await expectGolden(tester, 'chat', 'inline-search', theme);
    });
  }
  testWidgets(
    'compact search filters messages and closes without losing the chat',
    (tester) async {
      await pumpChat(tester, 'chat-messages', Brightness.dark);
      final state = tester.state<ChatViewState>(find.byType(ChatView));
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is RIconBtn && w.icon == LucideIcons.search,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bob'), findsOneWidget);
      final input = find.descendant(
        of: find.byType(RSheet),
        matching: find.byType(TextField),
      );
      await tester.enterText(input, 'coffee');
      await tester.pumpAndSettle();
      final rows = find.descendant(
        of: find.byType(RSheet),
        matching: find.byType(RListRow),
      );
      expect(rows, findsNWidgets(2));
      for (final body in ['Coffee at 10:30 then', 'Yes, after 10. Coffee?']) {
        expect(
          find.descendant(of: rows, matching: find.text(body)),
          findsOneWidget,
        );
      }
      await tester.enterText(input, 'no_matching_message_123');
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(RSheet),
          matching: find.byWidgetPredicate(
            (w) => w is RIconBtn && w.icon == LucideIcons.x,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(state.tool, isNull);
      await tester.pumpAndSettle();
      expect(find.byType(ChatView), findsOneWidget);
    },
  );
  for (final name in kChatScenes) {
    for (final theme in [Brightness.dark, Brightness.light]) {
      testWidgets('$name ${theme.name}', (tester) async {
        await pumpChat(tester, name, theme);
        await expectGolden(tester, 'chat', scene(name).variant, theme);
      });
    }
  }
}
