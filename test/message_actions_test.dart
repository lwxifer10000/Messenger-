import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/ui/views/chat_list_view.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  testWidgets('chat menu manages reminders, pins, mute, folders and archive', (
    tester,
  ) async {
    final sc = scene('chats-list');
    final chat = sc.state.chats.first;
    chat.unread = 0;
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
    await menu('chatFolder');
    await tester.enterText(find.byType(TextField).last, 'Călătorii');
    await tester.pump();
    await tap('add');
    expect(chat['folder'], 'Călătorii');
    await menu('chatArchive');
    expect(chat['archived'], true);
    await tap('archivedChats');
    await menu('restoreChat');
    expect(chat['archived'], isNull);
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
