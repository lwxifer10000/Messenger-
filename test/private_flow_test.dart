import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/alternate_chat.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/lock_overlay.dart';
import 'package:ripplo/ui/components/private_vault_view.dart';
import 'package:ripplo/core/private_vault.dart';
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
  test('hidden chat keeps history and rejects stale session changes', () async {
    final one = Mailbox(), two = Mailbox();
    one.other = two;
    two.other = one;
    final (a, b) = await pair(one, two);
    final s = (await a.core.privateVault!.open(() async => true))!;
    final chat = a.core.chatOf(b.id)!;
    await a.core.vaultVisibility(s, chat, true);
    expect(a.state.hidesChat(b.id), true);
    expect((await a.core.db.get('chats', b.id) as Map)['vaultHidden'], true);
    final sent = await b.core.sendText(a.id, 'still private');
    await waitFor(() => sent.status == 'delivered');
    expect(a.state.hidesChat(b.id), true);
    s.lock();
    await expectLater(a.core.vaultVisibility(s, chat, false), throwsStateError);
    final reopened = (await a.core.privateVault!.open(() async => true))!;
    await a.core.vaultVisibility(reopened, chat, false);
    expect(a.state.hidesChat(b.id), false);
    expect(chat.lastText, 'still private');
  });
  test(
    'paired cores receive and acknowledge a group burner without a regular preview',
    () async {
      final one = Mailbox(), two = Mailbox();
      one.other = two;
      two.other = one;
      final (a, b) = await pair(one, two);
      final group = await a.core.createGroup('Room', [b.id]);
      await waitFor(() => b.core.chatOf(group.id) != null);
      final x = (await a.core.privateVault!.open(() async => true))!;
      final y = (await b.core.privateVault!.open(() async => true))!;
      final left = a.core.privateRooms!, right = b.core.privateRooms!;
      final id = await left.create(
        x,
        group.id,
        duration: 900000,
        revision: group.revision,
      );
      await left.send(x, id, 'hidden text');
      await waitFor(() => right.revision > 0 && left.revision >= 3, 5000);
      final saved = (await right.list(y)).single;
      expect(saved['messages'].single['author'], a.id);
      expect(saved['messages'].single['text'], 'hidden text');
      expect(b.core.chatOf(group.id)!.lastText, isNot('hidden text'));
      expect((await left.list(x)).single['messages'].single['saved'], true);
    },
  );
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
    await tester.enterText(find.byType(EditableText).first, 'Private');
    await tester.pump();
    expect(find.text('PrivateTest'), findsNothing);
    chat.remove('vaultHidden');
    sample.state.touch();
    await tester.pump();
    await tester.pump();
    expect(find.text('PrivateTest'), findsOneWidget);
  });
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
