import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:ripplo/ui/ui_request_state.dart';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/services/app_lock.dart';
import 'package:ripplo/services/local_notifications.dart';
import 'package:ripplo/ui/views/conversation_view.dart';

import 'support/fixtures.dart' show fixturePng;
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

class _TestRecorder implements AudioRecorder {
  int cancelled = 0;
  int disposed = 0;
  int stopped = 0;

  @override
  Future<void> cancel() async {
    cancelled++;
  }

  @override
  Future<void> dispose() async {
    disposed++;
  }

  @override
  Future<String?> stop() async {
    stopped++;
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

  testWidgets('album swipe reports visible pages only, not hidden tiles', (
    tester,
  ) async {
    const id = 'anaAlbum';
    final chat = api.core.ensureChat(id, 'direct', 'Ana')..unread = 7;
    api.state.contacts[id] = {'id': id, 'ik': 'test'};
    api.state.settings['readReceipts'] = true;
    addTearDown(() {
      api.state.contacts.remove(id);
      api.state.settings['readReceipts'] = false;
    });
    chat['unseenIds'] = [for (var i = 0; i < 7; i++) 'p$i'];
    final image = fixturePng(32, 32);
    for (var i = 0; i < 7; i++) {
      await api.core.db.putBin('blobs', 'pic$i', image);
      await api.core.db.putMsg({
        'chatId': id,
        'from': id,
        'status': 'received',
        'askRead': true,
        'id': '$id.p$i',
        'ts': 1700000000000 + i,
        'album': '${'f' * 32}:$i',
        'att': {
          'kind': 'image',
          'mime': 'image/png',
          'attId': 'pic$i',
          'size': image.length,
        },
      });
    }
    await pumpScreen(tester, const ChatView(id: id), theme: Brightness.dark);
    await tester.pumpAndSettle();
    expect(find.text('+2'), findsOneWidget);
    expect(chat['unseenIds'], containsAll(['p5', 'p6']));
    final screen = tester.state<ChatViewState>(find.byType(ChatView));
    final rows = api.state.msgs(id)!;
    screen.openMedia(rows[4], album: rows);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-350, 0));
    await tester.pumpAndSettle();
    expect(chat['pendingReads'], contains('p5'));
    expect(chat['unseenIds'], contains('p6'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('only messages in the viewport produce read receipts', (
    tester,
  ) async {
    const id = 'anaView';
    final chat = api.core.ensureChat(id, 'direct', 'Ana')..unread = 100;
    api.state.contacts[id] = {'id': id, 'ik': 'test'};
    api.state.settings['readReceipts'] = true;
    addTearDown(() {
      api.state.contacts.remove(id);
      api.state.settings['readReceipts'] = false;
    });
    chat['unseenIds'] = [for (var i = 0; i < 100; i++) 'p$i'];
    for (var i = 0; i < 100; i++) {
      await api.core.db.putMsg({
        'chatId': id,
        'from': id,
        'status': 'received',
        'askRead': true,
        'id': '$id.p$i',
        'ts': 1700000000000 + i,
        'text': 'message $i',
      });
    }
    await pumpScreen(tester, const ChatView(id: id), theme: Brightness.dark);
    await tester.pumpAndSettle();
    final screen = tester.state<ChatViewState>(find.byType(ChatView));
    expect(chat['pendingReads'], contains('p99'));
    expect(chat['pendingReads'], isNot(contains('p20')));
    expect(chat['unseenIds'], containsAll(['p0', 'p20']));
    screen.scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(chat['pendingReads'], contains('p20'));
    expect(chat['unseenIds'], contains('p0'));
    screen.jump('$id.p0');
    await tester.pumpAndSettle();
    expect(chat['pendingReads'], contains('p0'));
    expect(chat['unseenIds'], isNot(contains('p0')));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'paged chat jumps both ways and shows arrivals after a bulk read',
    (tester) async {
      const id = 'paged';
      api.core.ensureChat(id, 'direct', 'Ana');
      Map<String, Object?> row(int i) => {
        'chatId': id,
        'from': id,
        'status': 'received',
        'id': 'p$i',
        'ts': 1700000000000 + i,
        'text': 'message $i',
      };
      for (var i = 0; i < 170; i++) {
        await api.core.db.putMsg(row(i));
      }
      await pumpScreen(tester, const ChatView(id: id), theme: Brightness.dark);
      await tester.pumpAndSettle();
      final screen = tester.state<ChatViewState>(find.byType(ChatView));
      expect(screen.keys.length, HistoryCursor.size);
      expect(screen.keys, contains('p169'));
      screen.jump('p2');
      await tester.pumpAndSettle();
      expect(screen.keys, contains('p2'));
      expect(screen.keys.length, HistoryCursor.size);
      screen.jump('p169');
      await tester.pumpAndSettle();
      expect(screen.keys, contains('p169'));
      final reading = api.core.loadMessages(id);
      await tester.pumpAndSettle();
      final bulk = await reading;
      expect(bulk.length, 170);
      api.core.addMsg(row(170));
      await tester.pumpAndSettle();
      expect(screen.keys, contains('p170'));
      expect(screen.keys.length, lessThanOrEqualTo(HistoryCursor.size + 1));
      expect(screen.keys, isNot(contains('p2')));
      screen.jump('p2');
      await tester.pumpAndSettle();
      api.core.addMsg({...row(171), 'from': 'me', 'status': 'sent'});
      await tester.pumpAndSettle();
      expect(screen.keys, contains('p171'));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(api.state.msgs(id), isEmpty);
    },
  );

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

  testWidgets(
    'incoming messages behind a call wait for the chat to be visible',
    (tester) async {
      final chat = api.core.ensureChat('e', 'direct', 'Ela');
      await pumpScreen(tester, const ChatView(id: 'e'), theme: Brightness.dark);
      addTearDown(() => api.state.call = null);
      api.state.call = {'peer': 'e', 'dir': 'in', 'status': 'ringing'};
      incoming(chat);
      await tester.pumpAndSettle();
      expect(chat.unread, 1);
      api.state.call = {...api.state.call!, 'status': 'active'};
      await tester.pumpAndSettle();
      expect(chat.unread, 1);
      api.state.call = null;
      await tester.pumpAndSettle();
      expect(chat.unread, 0);
    },
  );

  for (final interruption in ['call', 'background']) {
    testWidgets('a $interruption interrupts voice recording only once', (
      tester,
    ) async {
      final chat = api.core.ensureChat('v', 'direct', 'Vera');
      await pumpScreen(tester, const ChatView(id: 'v'), theme: Brightness.dark);
      final state = tester.state<ChatViewState>(find.byType(ChatView));
      final mic = _TestRecorder();
      state.recorder = mic;
      state.rec = true;
      if (interruption == 'call') {
        api.state.call = {'peer': 'p', 'dir': 'in', 'status': 'ringing'};
      } else {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      }
      await tester.pump();
      // A late pointer-up after interruption must not queue a voice message.
      await state.stopRec(false);
      if (interruption == 'call') {
        api.state.call = null;
      } else {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pump();
      expect(state.rec, isFalse);
      expect(mic.cancelled, 1);
      expect(mic.disposed, 1);
      expect(mic.stopped, 0);
      expect(api.state.msgs(chat.id) ?? [], isEmpty);
      expect(ui.toastText, isNotEmpty);
      ui.reset();
    });
  }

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
