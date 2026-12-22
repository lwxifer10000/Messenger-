import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/alternate_chat.dart';
import 'package:ripplo/core/private_vault.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'private_media_test.dart' show ServiceMailbox;

void main() {
  testWidgets(
    'service notification survives 61 simulated minutes and stops with service',
    (tester) async {
      final engine = ServiceMailbox();
      final guest = (await tester.runAsync(() async {
        final vault = PrivateVault(
          Db(MemoryRawStore(), Vault(List.filled(32, 5))),
        );
        final main = (await vault.open(() async => true))!;
        await vault.configure(main, '82736182');
        main.lock();
        return await vault.enter('82736182');
      }))!;
      final chat = AlternateChat(guest, () => true, open: (_) async => engine);
      await chat.prepare();
      await chat.connect('Guest');

      var running = true;
      final events = <String>[];
      Future<bool> service(String action) async {
        if (action == 'running') return running;
        events.add(action);
        return true;
      }

      chat.watchService(service);
      expect(chat.retain(await chat.contacts(), service), true);
      chat.book.lock();
      await tester.pump(const Duration(minutes: 61));
      AlternateChat.networkChanged('none', false);
      await tester.pump(const Duration(seconds: 1));
      AlternateChat.networkChanged('wifi', true);
      AlternateChat.networkChanged('cellular', true);
      await tester.pump(const Duration(seconds: 1));
      expect(engine.networks, ['none/false', 'cellular/true']);
      expect(engine.reconnects, 1);
      engine.last++;
      await tester.pump(const Duration(seconds: 16));
      expect(events, ['notify']);
      running = false;
      await tester.pump(const Duration(seconds: 16));
      expect(events, ['notify', 'clear']);
      expect(engine.running, false);
      await chat.close();
    },
  );
}
