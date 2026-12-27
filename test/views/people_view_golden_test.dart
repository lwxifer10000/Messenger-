import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/data/bluetooth_references.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/nearby_people_view.dart';

import '../support/fixtures.dart';
import '../support/pump_screen.dart';

Widget peopleScreen(Scene s, {BluetoothReferences? references}) => Stack(
  fit: StackFit.expand,
  children: [
    PeopleView(state: s.state, live: false, references: references),
    RTabBar(
      current: 'people',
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
  testWidgets('directory searches locally and opens tools without sub-tabs', (
    tester,
  ) async {
    final sc = scene('people-nearby');
    await pumpScreen(
      tester,
      peopleScreen(sc),
      theme: Brightness.dark,
      scene: sc,
    );
    expect(find.text(t('friendList')), findsNothing);
    expect(find.text(t('inMesh')), findsNothing);
    expect(find.text('Bob'), findsOneWidget);
    await tester.longPress(find.text('Bob'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to favorites'));
    await tester.pumpAndSettle();
    expect(sc.state.contact(kBobId)!['favorite'], true);
    await tester.tap(find.byKey(const ValueKey('people.search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'bob');
    await tester.pump();
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Carol'), findsNothing);
  });
  testWidgets('hidden contacts stay out of favorites, requests and search', (
    tester,
  ) async {
    final sc = scene('people-nearby');
    sc.state.contact(kBobId)!['favorite'] = true;
    sc.state.chats.firstWhere((c) => c.id == kBobId)['vaultHidden'] = true;
    await pumpScreen(
      tester,
      peopleScreen(sc),
      theme: Brightness.dark,
      scene: sc,
    );
    expect(find.text('Bob'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w is RIconBtn && w.icon == LucideIcons.plus,
      ),
      findsNothing,
    );
    expect(find.text(t('addContact')), findsOneWidget);
    expect(find.byKey(const ValueKey('people.add')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('people.add')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(t('requests')));
    await tester.pumpAndSettle();
    expect(find.text('Bob'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('people.back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('people.search')), findsOneWidget);
  });
  for (final name in const [
    'people-empty',
    'people-nearby',
    'people-request',
    'people-mesh',
  ]) {
    for (final theme in Brightness.values) {
      testWidgets('$name ${theme.name}', (tester) async {
        final s = scene(name);
        if (name == 'people-nearby') {
          s.state.contact(kBobId)!['favorite'] = true;
        }
        await pumpScreen(tester, peopleScreen(s), theme: theme, scene: s);
        if (name == 'people-mesh') {
          await tester.tap(find.byKey(const ValueKey('people.radar')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        }
        await expectGolden(tester, s.screen, s.variant, theme);
      });
    }
  }
}
