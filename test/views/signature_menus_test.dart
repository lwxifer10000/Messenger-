import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/chat_tools.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'chats_view_golden_test.dart' show chatsScreen;

void main() {
  setUpAll(setUpGoldens);
  testWidgets('chat menu announces each action once', (tester) async {
    final sc = scene('chats-list');
    await pumpScreen(
      tester,
      chatsScreen(sc),
      theme: Brightness.light,
      scene: sc,
    );
    await tester.longPress(find.text('Bob'));
    await tester.pumpAndSettle();
    for (final item in tester.widgetList<RMenuAction>(
      find.byType(RMenuAction),
    )) {
      expect(tester.getSemantics(find.text(item.label)).label, item.label);
    }
  });
  for (final theme in Brightness.values) {
    testWidgets('Conversation menu ${theme.name}', (tester) async {
      final sc = scene('chats-list');
      await pumpScreen(tester, chatsScreen(sc), theme: theme, scene: sc);
      await tester.longPress(find.text('Bob'));
      await tester.pumpAndSettle();
      expect(find.byType(RMenuAction), findsWidgets);
      await expectGolden(tester, 'signature', 'threads', theme);
    });
    testWidgets('Message menu ${theme.name}', (tester) async {
      final sc = scene('chat-messages');
      final key = GlobalKey<ChatViewState>();
      await pumpScreen(
        tester,
        ChatView(key: key, id: sc.id!, state: sc.state, live: false),
        theme: theme,
        scene: sc,
      );
      await tester.pumpAndSettle();
      final chat = key.currentState!;
      final item = chat.msgs.lastWhere(
        (m) => m.from == 'me' && m.text != null && m.att == null,
      );
      final target = find.byKey(chat.keys[item.id]!);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.longPress(target);
      await tester.pumpAndSettle();
      expect(find.byType(RMenuAction), findsWidgets);
      await expectGolden(tester, 'signature', 'message', theme);
    });
    testWidgets('Reaction picker ${theme.name}', (tester) async {
      final sc = scene('chat-empty');
      await pumpScreen(
        tester,
        EmojiSheet.reactions((_) {}, () {}),
        theme: theme,
        scene: sc,
      );
      await tester.pumpAndSettle();
      await expectGolden(tester, 'signature', 'emoji', theme);
    });
  }
}
