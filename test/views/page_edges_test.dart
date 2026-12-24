import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/scene_background.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/ui/views/calls_view.dart';
import '../core_profile_test.dart' show nodes, user;
import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'settings_view_golden_test.dart' show settingsScreen;

void main() {
  setUpAll(setUpGoldens);
  for (final calls in [true, false]) {
    testWidgets('peaks wallpaper has no edge overlay calls=$calls', (
      tester,
    ) async {
      nodes.clear();
      final u = await user('Ana');
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final s = scene('settings-top');
      final page = calls
          ? CallsView(state: u.state, core: u.core, openChat: (_) {})
          : settingsScreen(s, Brightness.dark, controller);
      await pumpScreen(
        tester,
        page,
        theme: Brightness.dark,
        wrap: (body) => Theme(
          data: buildTheme(
            RipploColors.resolve(light: false, art: BackdropArt.peaks),
          ),
          child: body,
        ),
      );
      expect(find.byType(SceneBackground), findsOneWidget);
      expect(tester.widget<RPage>(find.byType(RPage)).keepClearOfBars, isTrue);
      expect(
        find.descendant(
          of: find.byType(RPage),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Positioned &&
                w.left == 0 &&
                w.right == 0 &&
                w.child is IgnorePointer &&
                (w.height == 18 || w.height == 24),
          ),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await u.core.close();
    });
  }
}
