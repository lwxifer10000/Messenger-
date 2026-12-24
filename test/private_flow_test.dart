import 'package:flutter_test/flutter_test.dart';
import 'support/retired/alternate_chat.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/lock_overlay.dart';
import 'support/retired/legacy_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'support/pump_screen.dart';
import 'support/fixtures.dart' show scene;
import 'views/chats_view_golden_test.dart' show chatsScreen;
import 'simplex_test.dart' show Mailbox, pair;
import 'core_msgs_test.dart' show waitFor;

class _Account extends Mailbox {
  final texts = <String>[];
  @override
  Future<int> send(int id, String text) async {
    if (!running) throw StateError('offline');
    texts.add(text);
    return texts.length;
  }
}

void main() {
  test(
    'alternate account has its own persistent password, stops on close and enforces policy',
    () async {
      final vault = PrivateVault(
        Db(MemoryRawStore(), Vault(List.filled(32, 4))),
      );
      final owner = (await vault.open(() async => true))!;
      await expectLater(owner.alternateAccount(), throwsStateError);
      await vault.configure(owner, '28374628');
      owner.lock();
      final book = (await vault.enter('28374628'))!;
      final secret = await book.alternateAccount();
      expect(secret.password.length, 64);
      expect(await book.alternateAccount(), secret);
      final engine = _Account();
      var online = false;
      final profile = AlternateChat(
        book,
        () => online,
        open: (_) async => engine,
      );
      await expectLater(profile.prepare(), throwsStateError);
      online = true;
      await profile.prepare();
      await profile.connect('Second');
      await profile.send(2, 'private');
      online = false;
      await expectLater(profile.send(2, 'blocked'), throwsStateError);
      expect(engine.texts, ['private']);
      book.lock();
      await profile.close();
      expect(engine.running, false);
      await expectLater(book.alternateAccount(), throwsStateError);
    },
  );
  test('legacy hidden chats stay private as messages arrive', () async {
    final one = Mailbox(), two = Mailbox();
    one.other = two;
    two.other = one;
    final (a, b) = await pair(one, two);
    final chat = a.core.chatOf(b.id)!;
    chat['vaultHidden'] = true;
    await a.core.persistChat(chat);
    final sent = await b.core.sendText(a.id, 'still private');
    await waitFor(() => sent.status == 'delivered');
    expect(a.state.hidesChat(b.id), true);
    expect((await a.core.db.get('chats', b.id) as Map)['vaultHidden'], true);
  });
  testWidgets('hidden thread is absent from chat list and search', (
    tester,
  ) async {
    final sample = scene('chats-list');
    final chat = sample.state.chats.first;
    chat.name = 'PrivateTest';
    chat.lastText = 'PrivatePreview';
    chat['vaultHidden'] = true;
    await pumpScreen(
      tester,
      chatsScreen(sample),
      theme: Brightness.dark,
      scene: sample,
    );
    expect(find.text('PrivateTest'), findsNothing);
    expect(find.text('PrivatePreview'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chats.search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'Private');
    await tester.pump();
    expect(find.text('PrivateTest'), findsNothing);
    chat.remove('vaultHidden');
    sample.state.touch();
    await tester.pump();
    await tester.pump();
    expect(find.text('PrivateTest'), findsOneWidget);
  });
  testWidgets('Lock screen only offers device authentication', (tester) async {
    var unlocked = false;
    await pumpScreen(
      tester,
      LockOverlay(onUnlock: () => unlocked = true),
      theme: Brightness.dark,
    );
    expect(find.text('PIN'), findsNothing);
    expect(unlocked, false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(unlocked, false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}
