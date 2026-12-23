import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/theme.dart';

void main() {
  testWidgets('Narrow sheets stack enlarged actions without reversing them', (
    tester,
  ) async {
    final theme = ThemeController(mode: 'dark');
    addTearDown(theme.dispose);
    final taps = <String>[];
    for (final scale in [1.0, 1.8]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.themeData,
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Center(
              child: SizedBox(
                width: 280,
                child: RSheetActions(
                  children: [
                    RBtn(
                      text: 'Anulează',
                      kind: RBtnKind.ghost,
                      onTap: () => taps.add('cancel'),
                    ),
                    RBtn(text: 'Confirmă', onTap: () => taps.add('ok')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final first = find.text('Anulează');
      final last = find.text('Confirmă');
      final a = tester.getCenter(first);
      final b = tester.getCenter(last);
      if (scale == 1) {
        expect(a.dx, lessThan(b.dx));
      } else {
        expect(a.dy, lessThan(b.dy));
        expect(a.dx, closeTo(b.dx, 1));
      }
      await tester.tap(first);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(taps, ['cancel', 'ok', 'cancel', 'ok']);
  });
  for (final mode in ['dark', 'light', 'amoled']) {
    testWidgets('Signature contextual actions $mode on a narrow panel', (
      tester,
    ) async {
      final theme = ThemeController(
        mode: mode,
        accent: mode == 'light' ? '#ffffff' : '#000000',
      );
      addTearDown(theme.dispose);
      var taps = 0;
      const label = 'Elimină membrul din conversație';
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.themeData,
          home: MediaQuery(
            data: const MediaQueryData(
              textScaler: TextScaler.linear(1.8),
              disableAnimations: true,
            ),
            child: Center(
              child: SizedBox(
                width: 210,
                child: RMenuAction(
                  icon: LucideIcons.bin,
                  label: label,
                  danger: true,
                  onTap: () => taps++,
                ),
              ),
            ),
          ),
        ),
      );
      final item = find.byType(RMenuAction);
      expect(tester.getSize(item).height, greaterThanOrEqualTo(48));
      expect(
        tester.widget<Text>(find.text(label)).style!.color,
        theme.colors.danger,
      );
      expect(
        tester
            .widget<AnimatedContainer>(
              find.descendant(
                of: item,
                matching: find.byType(AnimatedContainer),
              ),
            )
            .duration,
        Duration.zero,
      );
      await tester.tapAt(tester.getTopLeft(item) + const Offset(5, 5));
      await tester.pump();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
