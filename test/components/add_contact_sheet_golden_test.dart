import 'package:ripplo/ui/qr_code_encoder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/add_contact_sheet.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/views/contact_profile_view.dart';

import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import '../views/chats_view_golden_test.dart' show chatsScreen;
import '../views/contact_view_golden_test.dart' show loadMonoFont;

void main() {
  setUpAll(() async {
    await setUpGoldens();
    await loadMonoFont();
  });
  testWidgets('regression 137 background QR', (tester) async {
    final s = scene('addcontact-code');
    await pumpScreen(
      tester,
      AddContactSheet(state: s.state, inviteLink: () => fixtureMyLink),
      theme: Brightness.dark,
      scene: s,
    );
    String current() => tester.widget<QrView>(find.byType(QrView)).data;
    final before = current();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 1550));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    final changed = before != current();

    await tester.pump(const Duration(milliseconds: 750));
    expect(current(), isNot(before));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(changed, false);
  });

  testWidgets(
    'contact tabs unmount the scanner immediately and keep pasted text',
    (tester) async {
      final s = scene('addcontact-code');
      final previous = locale.value;
      locale.value = 'ro';
      addTearDown(() => locale.value = previous);
      const scanner = ValueKey('test.scanner');
      late VoidCallback denied;
      await pumpScreen(
        tester,
        AddContactSheet(
          state: s.state,
          inviteLink: () => fixtureMyLink,
          scanner: (onCode, onError) {
            denied = onError;
            return const SizedBox(key: scanner);
          },
        ),
        theme: Brightness.dark,
        scene: s,
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      await tester.pump();
      Future<void> tap(String key) async {
        await tester.tap(find.text(t(key)).first);
        await tester.pump();
      }

      await tap('scan');
      expect(find.byKey(scanner), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await tap('pasteLink');
      expect(find.byKey(scanner), findsNothing);
      denied();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.enterText(find.byType(TextField), 'example');
      await tap('myCode');
      await tester.pump(const Duration(milliseconds: 500));
      await tap('pasteLink');
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('example'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('unused invitations require explicit revocation', (tester) async {
    final s = scene('addcontact-code');
    int pending = 2;
    await pumpScreen(
      tester,
      Stack(
        fit: StackFit.expand,
        children: [
          chatsScreen(s),
          AddContactSheet(
            state: s.state,
            inviteLink: () => fixtureMyLink,
            pending: (
              count: () => pending,
              revoke: () async {
                pending = 0;
              },
            ),
          ),
        ],
      ),
      theme: Brightness.dark,
      scene: s,
    );
    Future<void> tap(String label) async {
      final control = find.descendant(
        of: find.byType(AddContactSheet),
        matching: find.text(t(label)),
      );
      await tester.ensureVisible(control);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(control);
      await tester.pump(const Duration(milliseconds: 350));
    }

    await tap('inviteManage');
    await tap('cancel');
    expect(pending, 2);
    await tap('inviteManage');
    await tap('inviteRevoke');
    expect(pending, 0);
    expect(find.text(t('inviteManage')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final name in const [
    'addcontact-code',
    'addcontact-scan',
    'addcontact-paste-empty',
    'addcontact-paste-filled',
    'addcontact-verify',
  ]) {
    for (final theme in Brightness.values) {
      testWidgets('$name ${theme.name}', (tester) async {
        final s = scene(name);
        final verify = name == 'addcontact-verify';
        await pumpScreen(
          tester,
          Stack(
            fit: StackFit.expand,
            children: [
              verify
                  ? ContactView(
                      id: s.id!,
                      state: s.state,
                      live: false,
                      safety: (id) async => fixtureSafety[id]!,
                    )
                  : chatsScreen(s),
              AddContactSheet(
                state: s.state,
                inviteLink: () => fixtureMyLink,
                scanner: (onCode, onError) => const SizedBox.shrink(),
              ),
            ],
          ),
          theme: theme,
          scene: s,
        );
        if (verify) {
          final pos = tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position;
          pos.jumpTo(pos.maxScrollExtent);
          await tester.pump();
        }
        final sheet = find.byType(AddContactSheet);
        Future<void> tapText(String text) =>
            tester.tap(find.descendant(of: sheet, matching: find.text(text)));
        final tab = s.extras['tab'];
        if (tab == 'scan') await tapText('Scan');
        if (tab == 'paste') await tapText('Paste link');
        await tester.pump();
        final text = s.extras['pasteText'];
        if (text != null) {
          await tester.enterText(
            find.descendant(of: sheet, matching: find.byType(TextField)),
            text as String,
          );
        }
        final lag = name == 'addcontact-code' && theme == Brightness.light
            ? 700
            : 100;
        await tester.pump(Duration(milliseconds: lag));
        await expectGolden(tester, s.screen, s.variant, theme);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
