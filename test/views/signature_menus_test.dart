import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/chat_tools.dart';
import 'package:ripplo/core/reactions.dart' show validReaction;
import 'package:ripplo/ui/components/animated_symbol.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'chats_view_golden_test.dart' show chatsScreen;

void main() {
  setUpAll(setUpGoldens);
  testWidgets('new categories animate and select real reactions', (
    tester,
  ) async {
    final picked = <String>[];
    await pumpScreen(
      tester,
      EmojiSheet.reactions(picked.add, () {}),
      theme: Brightness.dark,
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: false);
    await tester.pumpAndSettle();
    for (final (label, symbol) in [
      ('emojiRude', '🖕'),
      ('emojiRomania', '🇷🇴'),
    ]) {
      final tab = find.bySemanticsLabel(t(label));
      await tester.ensureVisible(tab);
      await tester.pumpAndSettle();
      await tester.tap(tab);
      await tester.pump();
      final grid = find.byKey(ValueKey(emojiSets.indexWhere(
        (row) => row.first == symbol,
      )));
      final fade = find.descendant(of: grid, matching: find.byType(Opacity)).first;
      expect(tester.widget<Opacity>(fade).opacity, lessThan(1));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      expect(tester.widget<Opacity>(fade).opacity, 1);

      expect(find.text(t(label)), findsOneWidget);
      final icons = find.byType(EmojiMotion);
      expect(icons, findsNWidgets(24));
      expect(tester.widget<EmojiMotion>(icons.first).symbol, symbol);
      await tester.tap(icons.first);
      await tester.pumpAndSettle();
      expect(picked.last, symbol);
      expect(validReaction(symbol), isTrue);
    }
    expect(picked, hasLength(2));
  });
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
