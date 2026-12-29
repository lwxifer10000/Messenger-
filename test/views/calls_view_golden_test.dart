import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/calls_view.dart';

import '../core_profile_test.dart' show nodes, user;
import '../support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  for (final theme in Brightness.values) {
    testWidgets('recent calls, Romanian, ${theme.name}', (tester) async {
      nodes.clear();
      final old = locale.value;
      locale.value = 'ro';
      addTearDown(() => locale.value = old);
      final u = await user('Ana');
      final names = ['Elena', 'Matei', 'Ioana', 'Radu Popescu', 'Sofia'];
      for (final (i, name) in names.indexed) {
        final peer = 'peer$i';
        u.state.contacts[peer] = {'id': peer, 'name': name, 'addedVia': 'link'};
        await u.core.db.putMsg({
          'id': 'call$i',
          'chatId': peer,
          'from': 'system',
          'ts': DateTime(
            2026,
            12,
            16,
            19,
            45,
          ).subtract(Duration(minutes: i * 77)).millisecondsSinceEpoch,
          'status': 'received',
          'text': '',
          'callRecord': {
            'dir': i % 3 == 0 ? 'out' : 'in',
            'reason': i == 1 ? 'missed' : 'ended',
            'ms': i == 1 ? 0 : (i + 2) * 83000,
            'video': i == 0 || i == 4,
          },
        });
      }
      await pumpScreen(
        tester,
        Stack(
          fit: StackFit.expand,
          children: [
            CallsView(state: u.state, core: u.core, openChat: (_) {}),
            RTabBar(
              current: '/calls',
              onSelect: (_) {},
              items: [
                RTabItem(
                  path: '/',
                  icon: LucideIcons.messageCircle,
                  label: t('chats'),
                ),
                RTabItem(
                  path: '/calls',
                  icon: LucideIcons.phone,
                  label: t('callsTab'),
                ),
                RTabItem(
                  path: '/people',
                  icon: LucideIcons.users,
                  label: t('contactsTab'),
                ),
                RTabItem(
                  path: '/settings',
                  icon: LucideIcons.settings,
                  label: t('settings'),
                ),
              ],
            ),
          ],
        ),
        theme: theme,
      );
      await tester.pumpAndSettle();
      expect(find.text('Elena'), findsOneWidget);
      expect(find.bySemanticsLabel('Private recordings'), findsNothing);
      expect(find.textContaining('Apel pierdut'), findsOneWidget);
      await expectGolden(tester, 'calls', 'recent', theme);
      await tester.tap(find.byKey(const ValueKey('calls.filters')));
      await tester.pumpAndSettle();
      await expectGolden(tester, 'calls', 'filters', theme);
      await tester.tap(find.text(t('callsAll')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(t('search')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'elena');
      await tester.pumpAndSettle();
      expect(find.text('Matei'), findsNothing);
      expect(find.text('Elena'), findsOneWidget);
      await tester.tap(find.byTooltip(t('back')));
      await tester.pumpAndSettle();
      expect(find.text('Matei'), findsOneWidget);
      tester.view.physicalSize = const Size(640, 1280);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final title = find.descendant(
        of: find.byType(RHdrTitle),
        matching: find.text(t('callsTab')),
      );
      expect(tester.getSize(title).height, lessThan(70));
      tester.view.physicalSize = const Size(1280, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final redial = find.bySemanticsLabel("${t('callsRedial')} Elena");
      expect(redial.hitTestable(), findsOneWidget);
      expect(find.bySemanticsLabel(t('newCall')).hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await u.core.close();
    });
  }
}
