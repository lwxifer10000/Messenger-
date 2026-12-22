import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/ui/components/chat_tools.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  for (final lang in ['ro', 'en']) {
    testWidgets('visitor sees attributed edits and no composer ($lang)', (
      tester,
    ) async {
      locale.value = lang;
      final sc = scene('chat-group'), id = sc.id!;
      final state = sc.state;
      final g = state.chats.firstWhere((c) => c.id == id);
      final self = state.profile!.ripploId;
      g['owner'] = kBobId;
      g['roles'] = {self: 'visitor', kCarolId: 'moderator'};
      g['groupRevision'] = 3;
      state.messages[id] = state.list<Msg>([
        for (final i in [1, 2])
          {
            'id': '$kCarolId.$i',
            'chatId': id,
            'from': kCarolId,
            'text': 'Original $i',
            'ts': sc.nowMs + i,
            'status': 'received',
          },
      ]);
      g['groupChanges'] = {
        '$kCarolId.1': {
          'op': 'edit',
          'rank': 'admin',
          'actor': kBobId,
          'value': 'Corrected',
        },
        '$kCarolId.2': {'op': 'hide'},
      };
      await pumpScreen(
        tester,
        ChatView(id: id, state: state, live: false),
        theme: lang == 'ro' ? Brightness.dark : Brightness.light,
        scene: sc,
      );
      expect(find.text(t('modVisitor')), findsOneWidget);
      expect(find.textContaining('Administrator'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Corrected')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Original')), findsNothing);
      expect(state.msgs(id)!.first.text, 'Original 1');
      await tester.tap(find.text(g.name).first);
      await tester.pumpAndSettle();
      expect(find.byType(GroupOptions), findsOneWidget);
      expect(find.text(t('role_visitor')), findsOneWidget);
      expect(find.text(t('role_moderator')), findsOneWidget);
      expect(find.text(t('mentionAll')), findsNothing);
    });
  }
}
