import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/design_tokens.dart';
import 'package:ripplo/ui/components/recovery_window.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/ui/views/onboarding_view.dart';

class _Bridge implements bridge.Mesh, bridge.RecoveryPrivacy {
  final secure = <bool>[];
  final ready = Completer<void>();
  @override
  Future<void> secureRecovery(bool on) async {
    secure.add(on);
    if (on) await ready.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<_Bridge> open(WidgetTester tester) async {
    final device = _Bridge();
    bridge.mesh = device;
    final colors = RipploColors.resolve(
      light: false,
      accent: hexColor('#4f9cf9'),
      gradient: null,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(colors),
        home: const Material(child: OnboardingView(native: true)),
      ),
    );
    await tester.tap(find.text(t('restoreFromBackup')));
    await tester.pump();
    expect(device.secure, [true]);
    expect(find.text(t('recoveryCode')), findsNothing);
    return device;
  }

  testWidgets('one screen cannot release another recovery window', (
    tester,
  ) async {
    final device = _Bridge()..ready.complete();
    final first = RecoveryWindow(), second = RecoveryWindow();
    await first.protect(device);
    first.release();
    await second.protect(device);
    await tester.pump();
    expect(device.secure, [true, true]);
    second.release();
    second.release();
    await tester.pump();
    expect(device.secure, [true, true, false]);
  });

  testWidgets('onboarding protects the recovery code until cancel', (
    tester,
  ) async {
    final device = await open(tester);
    device.ready.complete();
    await tester.pumpAndSettle();
    final input = find.byWidgetPredicate(
      (w) => w is TextField && w.obscureText,
    );
    expect(input, findsOneWidget);
    await tester.enterText(input, '12345');
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tester.ensureVisible(find.text(t('cancel')));
    await tester.tap(find.text(t('cancel')));
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(device.secure, [true, false]);
  });

  testWidgets('onboarding fails closed on secure window failure', (
    tester,
  ) async {
    final device = await open(tester);
    device.ready.completeError(StateError('unavailable'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text(t('recoveryWindowFailed')), findsOneWidget);
    expect(find.text(t('restoreFromBackup')), findsOneWidget);
    expect(device.secure, [true, false]);
  });

  testWidgets('late protection response cannot reopen a disposed screen', (
    tester,
  ) async {
    final device = await open(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    device.ready.complete();
    await tester.pumpAndSettle();
    expect(device.secure, [true, false]);
    expect(tester.takeException(), isNull);
  });
}
