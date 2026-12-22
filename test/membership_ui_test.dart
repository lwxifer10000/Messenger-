import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/group_moderation.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';
import 'core_msgs_test.dart' hide main;

void main() {
  setUpAll(setUpGoldens);
  testWidgets('membership removal requires confirmation and can be cancelled', (
    tester,
  ) async {
    locale.value = 'ro';
    nodes.clear();
    final a = (await tester.runAsync(() => user('Ana')))!;
    addTearDown(a.core.close);
    final g = a.core.ensureChat('teamXYZ', 'group', 'Team', ['bob', 'sam']);
    g['owner'] = a.id;
    await pumpScreen(
      tester,
      Builder(
        builder: (context) => Center(
          child: RBtn(
            text: 'Bob',
            onTap: () => groupDialog(context, a.core, g, 'bob', 'Bob'),
          ),
        ),
      ),
      theme: Brightness.dark,
    );
    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();
    for (final op in ['remove', 'ban', 'transfer']) {
      final button = find.text(t('log_$op'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text(t('confirm_$op', {'name': 'Bob'})), findsOneWidget);
      expect(g.members, contains('bob'));
      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
      expect(g.revision, 0);
    }
    final remove = find.text(t('log_remove'));
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    for (int i = 0; i < 20 && g.revision == 0; i++) {
      await tester.runAsync(() => pause(10));
      await tester.pumpAndSettle();
    }
    expect(find.text(t('modFailed')), findsNothing);
    expect(g.members, ['sam']);
    expect(g.revision, 1);
  });
}
