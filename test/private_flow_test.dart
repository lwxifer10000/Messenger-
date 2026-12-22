import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/lock_overlay.dart';
import 'package:ripplo/ui/components/private_vault_view.dart';
import 'package:ripplo/core/private_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'support/pump_screen.dart';
import 'simplex_test.dart' show Mailbox, pair;
import 'core_msgs_test.dart' show waitFor;

void main() {
  test(
    'paired cores save and acknowledge private text outside regular history',
    () async {
      final one = Mailbox(), two = Mailbox();
      one.other = two;
      two.other = one;
      final (a, b) = await pair(one, two);
      final left = a.core.privateRooms!, right = b.core.privateRooms!;
      final x = (await a.core.privateVault!.open(() async => true))!;
      final y = (await b.core.privateVault!.open(() async => true))!;
      final count = (await b.core.db.all('messages')).length;
      final id = await left.create(x, b.id, duration: 900000);
      await left.send(x, id, 'temporary private');
      await waitFor(() => right.revision > 0 && left.revision >= 3, 7000);
      expect(
        (await right.list(y)).single['messages'].single['text'],
        'temporary private',
      );
      expect((await left.list(x)).single['messages'].single['saved'], true);
      expect((await b.core.db.all('messages')).length, count);
    },
  );
  testWidgets('PIN entry keeps device unlock separate and exits on pause', (
    tester,
  ) async {
    var pin = false, unlocked = false;
    await pumpScreen(
      tester,
      LockOverlay(onPin: () => pin = true, onUnlock: () => unlocked = true),
      theme: Brightness.dark,
    );
    await tester.tap(find.text('PIN'));
    expect(pin, true);
    expect(unlocked, false);
    final vault = PrivateVault(Db(MemoryRawStore(), Vault(List.filled(32, 3))));
    await pumpScreen(
      tester,
      VaultPage(vault: vault, onExit: () => pin = false),
      theme: Brightness.dark,
    );
    expect(find.text('Secure Vault'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(pin, false);
    expect(unlocked, false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}
