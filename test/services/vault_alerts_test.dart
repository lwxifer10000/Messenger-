import 'package:flutter/services.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/services/local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import '../support/fixtures.dart';
import 'fake_mesh.dart';

void main() {
  test(
    'hiding a chat while Android checks permission cannot post a stale notice',
    () async {
      final mesh = FakeMesh()..permissions = {'notifications': 'granted'};
      final hidden = <String>{};
      final alerts = Notifications(
        mesh: mesh,
        visible: () => false,
        allowChat: (id) => !hidden.contains(id),
      );
      for (final id in ['private', 'normal']) {
        alerts.notify((title: 'Name', body: 'Message', chatId: id));
      }
      hidden.add('private');
      await Future<void>.delayed(Duration.zero);
      expect(mesh.notified.map((n) => n.chatId), ['normal']);
      alerts.notify((title: 'Hidden', body: 'File', chatId: 'private'));
      await Future<void>.delayed(Duration.zero);
      expect(mesh.calls, ['check', 'notify']);
    },
  );

  testWidgets(
    'only the selected conversation is dismissed over the Android bridge',
    (tester) async {
      const channel = MethodChannel('ripplo/mesh', JSONMethodCodec());
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await MeshBridge().dismissConversation('private');
      expect(calls.single.method, 'dismissConversation');
      expect(calls.single.arguments, {'chatId': 'private'});
    },
  );

  test(
    'hidden chats suppress transfer notifications without disabling transfers',
    () {
      final s = scene('chat-messages');
      final notices = <Notice>[];
      final core = Core(
        mesh: FakeMesh(),
        state: s.state,
        notifier: notices.add,
      );
      final chat = core.chatOf(s.id!)!;
      chat.remove('alerts');
      void offer() {
        core.documents.alert(chat.id);
        core.documents.alertPhoto!(chat.id);
      }

      offer();
      expect(notices, hasLength(2));
      notices.clear();
      chat['vaultHidden'] = true;
      offer();
      expect(notices, isEmpty);
      chat.remove('vaultHidden');
      offer();
      expect(notices, hasLength(2));
    },
  );
}
