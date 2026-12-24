import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/chat_list_view.dart';

import '../support/fixtures.dart';
import '../support/pump_screen.dart';

Widget chatsScreen(Scene s) => Stack(
  fit: StackFit.expand,
  children: [
    ChatsView(state: s.state),
    RTabBar(
      current: 'chats',
      onSelect: (_) {},
      items: [
        RTabItem(
          path: 'chats',
          icon: LucideIcons.messageCircle,
          label: t('chats'),
        ),
        RTabItem(path: 'calls', icon: LucideIcons.phone, label: t('callsTab')),
        RTabItem(
          path: 'people',
          icon: LucideIcons.users,
          label: t('contactsTab'),
        ),
        RTabItem(
          path: 'settings',
          icon: LucideIcons.settings,
          label: t('settings'),
        ),
      ],
    ),
  ],
);

void main() {
  setUpAll(setUpGoldens);
  testWidgets(
    'search takes over the header and back restores all conversations',
    (tester) async {
      final s = scene('chats-list');
      await pumpScreen(
        tester,
        chatsScreen(s),
        theme: Brightness.dark,
        scene: s,
      );
      expect(find.byType(EditableText), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chats.search')));
      await tester.pumpAndSettle();
      final input = find.byType(EditableText);
      expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
      await tester.enterText(input, 'no-match-000');
      await tester.pumpAndSettle();
      expect(find.text(s.state.chats.first.name), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(input, findsNothing);
      expect(find.text(s.state.chats.first.name), findsWidgets);
    },
  );
  testWidgets('four tabs AMOLED', (tester) async {
    final s = scene('chats-list');
    await pumpScreen(
      tester,
      chatsScreen(s),
      theme: Brightness.dark,
      amoled: true,
      scene: s,
    );
    await expectGolden(tester, 'chats', 'amoled', Brightness.dark);
  });
  for (final name in const [
    'chats-empty',
    'chats-list',
    'chats-list-accent',
    'chats-requests',
  ]) {
    for (final theme in Brightness.values) {
      testWidgets('$name ${theme.name}', (tester) async {
        final s = scene(name);
        await pumpScreen(tester, chatsScreen(s), theme: theme, scene: s);
        await expectGolden(tester, s.screen, s.variant, theme);
      });
    }
  }
}
