import 'dart:ui' show SemanticsAction;
import 'package:ripplo/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/theme.dart';

void main() {
  testWidgets('sheet exposes only real actions and dismisses once', (
    tester,
  ) async {
    final theme = ThemeController(mode: 'dark');
    addTearDown(theme.dispose);
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: theme.themeData,
        home: RSheet(
          label: 'Options',
          onDismiss: () => taps.add('dismiss'),
          children: [RBtn(text: 'Confirm', onTap: () => taps.add('confirm'))],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.semantics.byAction(SemanticsAction.tap), findsNWidgets(2));
    await tester.tapAt(
      tester.getRect(find.byType(RBtn)).topCenter - const Offset(0, 6),
    );
    await tester.pumpAndSettle();
    expect(taps, isEmpty);
    tester.semantics.tap(find.semantics.byLabel('Confirm'));
    await tester.pumpAndSettle();
    tester.semantics.tap(find.semantics.byLabel(t('dismissSheet')));
    await tester.pumpAndSettle();
    expect(taps, ['confirm', 'dismiss']);
  });
  testWidgets('four tabs expose one label and dispatch once at compact width', (
    tester,
  ) async {
    final theme = ThemeController(mode: 'dark');
    addTearDown(theme.dispose);
    final taps = <String>[];
    const tabs = [
      RTabItem(
        path: '/',
        icon: LucideIcons.messageCircle,
        label: 'Conversații',
      ),
      RTabItem(path: '/calls', icon: LucideIcons.phone, label: 'Apeluri'),
      RTabItem(path: '/people', icon: LucideIcons.users, label: 'Contacte'),
      RTabItem(path: '/settings', icon: LucideIcons.settings, label: 'Setări'),
    ];
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final current in tabs) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.themeData,
          home: Stack(
            children: [
              RTabBar(items: tabs, current: current.path, onSelect: taps.add),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.bySemanticsLabel(current.label)).label,
        current.label,
      );
      for (final tab in tabs) {
        await tester.tap(find.bySemanticsLabel(tab.label));
        await tester.pumpAndSettle();
        expect(taps.removeLast(), tab.path);
        expect(taps, isEmpty);
      }
    }
  });

  testWidgets(
    'segmented choices announce once and dispatch the selected value',
    (tester) async {
      final theme = ThemeController(mode: 'light');
      addTearDown(theme.dispose);
      final taps = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.themeData,
          home: Center(
            child: RSeg<int>(
              options: const [(0, 'English'), (1, 'Română')],
              value: 0,
              onChanged: taps.add,
            ),
          ),
        ),
      );
      for (final name in ['English', 'Română']) {
        expect(tester.getSemantics(find.text(name)).label, name);
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }
      expect(taps, [0, 1]);
    },
  );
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
