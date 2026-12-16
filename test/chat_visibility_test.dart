import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/services/app_lock.dart';
import 'package:ripplo/services/local_notifications.dart';
import 'package:ripplo/ui/views/conversation_view.dart';

import 'services/fake_mesh.dart';
import 'services/sec_mesh.dart';
import 'support/pump_screen.dart';

void incoming(Chat chat) {
  final state = api.state;
  state.messages[chat.id] = state.list<Msg>([
    ...?state.msgs(chat.id),
    {
      'id': '${chat.id}-${chat.unread}',
      'from': chat.id,
      'chatId': chat.id,
      'ts': 1700000000000 + chat.unread,
      'status': 'received',
      'text': 'Salut',
    },
  ]);
  chat.unread++;
}

void main() {
  setUpAll(() {
    bridge.mesh = SecMesh();
  });
  setUp(() {
    api.core.dbOrNull = Db(MemoryRawStore(), Vault(Uint8List(32)));
    api.state.chats = [];
    api.state.settings.appLock = false;
    addTearDown(() => api.core.dbOrNull = null);
  });

  testWidgets(
    'inactive chat receives a notice and stays unread until resumed',
    (tester) async {
      final chat = api.core.ensureChat('a', 'direct', 'Ana');
      await pumpScreen(tester, const ChatView(id: 'a'), theme: Brightness.dark);
      final mesh = FakeMesh(isNative: false);
      final notices = Notifications(mesh: mesh)..setOpenChat('a');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      notices.notify((title: 'Ana', body: 'Salut', chatId: 'a'));
      incoming(chat);
      await tester.pumpAndSettle();
      expect(mesh.notified.single.chatId, 'a');
      expect(chat.unread, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      incoming(chat);
      await tester.pump();
      expect(chat.unread, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(chat.unread, 0);
    },
  );

  testWidgets('a covered route leaves incoming messages unread', (
    tester,
  ) async {
    final chat = api.core.ensureChat('b', 'direct', 'Bianca');
    await pumpScreen(tester, const ChatView(id: 'b'), theme: Brightness.dark);
    final nav = Navigator.of(tester.element(find.byType(ChatView)));
    nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox.expand()));
    await tester.pumpAndSettle();
    incoming(chat);
    await tester.pumpAndSettle();
    expect(chat.unread, 1);
    nav.pop();
    await tester.pumpAndSettle();
    expect(chat.unread, 0);
  });

  testWidgets('history loaded behind the lock waits for successful unlock', (
    tester,
  ) async {
    final chat = api.core.ensureChat('c', 'direct', 'Clara')..unread = 2;
    final mesh = SecMesh()..authResult = false;
    api.state.settings.appLock = true;
    final lock = AppLock(
      mesh: mesh,
      state: api.state,
      saveSettings: (_) async {},
    )..start();
    addTearDown(lock.dispose);
    await pumpScreen(
      tester,
      ChatView(id: 'c', lock: lock),
      theme: Brightness.dark,
    );
    expect(lock.locked, isTrue);
    expect(chat.unread, 2);
    mesh.authResult = true;
    await lock.unlock();
    await tester.pumpAndSettle();
    expect(chat.unread, 0);
  });
}
