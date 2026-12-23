import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/private_vault.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/private_vault_view.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import '../core_msgs_test.dart' show FakeMesh;
import '../support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  testWidgets('vault submenus, duration selection and locking on close', (
    tester,
  ) async {
    bridge.mesh = FakeMesh();
    final old = locale.value;
    addTearDown(() => locale.value = old);
    final vault = PrivateVault(Db(MemoryRawStore(), Vault(List.filled(32, 7))));
    final session = (await vault.open(() async => true))!;
    var exits = 0;
    locale.value = 'ro';
    await pumpScreen(
      tester,
      VaultPage(vault: vault, session: session, onExit: () => exits++),
      theme: Brightness.dark,
    );
    tester.view.physicalSize = const Size(640, 1280);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final item = find.text(label);
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await tap('Gestionează conversațiile existente');
    await tap('Înapoi');
    await tap('Conversație privată nouă');
    await tap('15 min');
    expect(
      tester.widget<RBtn>(find.widgetWithText(RBtn, '15 min')).kind,
      RBtnKind.primary,
    );
    await tap('Înapoi');
    await tap(t('close'));
    expect(exits, 1);
    expect(session.valid, isFalse);
    expect(find.text('Secure Vault'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
